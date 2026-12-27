import AuthenticationServices
import Flutter
import UIKit
import YandexLoginSDK

// Before 3.3, the activated client's Keychain entry is shared across client IDs.
// The SDK owns the credentials. Persist only the public ID across app launches.
enum LegacyLoginCache {
    private static let ownerKey = "io.github.newbalancem5.yandex_login_sdk.legacyClientId"

    static func prepare(
        for clientId: String,
        sdkVersion: String,
        defaults: UserDefaults = .standard,
        logout: () throws -> Void
    ) throws {
        guard sdkVersion.compare("3.3.0", options: .numeric) == .orderedAscending,
              defaults.string(forKey: ownerKey) != clientId else { return }

        // An unmarked cache may predate this plugin version or survive reinstall.
        try logout()
        defaults.set(clientId, forKey: ownerKey)
    }
}

/// Flutter plugin wrapping the official Yandex `YandexLoginSDK` (iOS).
public class YandexLoginSdkPlugin: NSObject, FlutterPlugin {

    // The SDK singleton broadcasts results to every registered Flutter engine.
    private static weak var signingIn: YandexLoginSdkPlugin?
    // Shared across engines like LoginSDK's cache. A late HTTP 401 must never
    // clear a newer login, even when both sign-ins use the same client ID.
    private static var recoverable: (id: String, clientId: String)?
    private var pendingResult: FlutterResult?
    private var redirect: (clientID: String, state: String)?
    private var channel: FlutterMethodChannel?
    private var loggingEnabled = false

    public static func register(with registrar: FlutterPluginRegistrar) {
        let channel = FlutterMethodChannel(
            name: "yandex_login_sdk",
            binaryMessenger: registrar.messenger()
        )
        let instance = YandexLoginSdkPlugin()
        instance.channel = channel
        registrar.addMethodCallDelegate(instance, channel: channel)
        // Older Flutter headers don't declare the scene protocol or registrar
        // method. Declare conformance only when the engine provides both.
        let addSceneDelegate = NSSelectorFromString("addSceneDelegate:")
        if let sceneProtocol = NSProtocolFromString("FlutterSceneLifeCycleDelegate"),
           (registrar as AnyObject).responds(to: addSceneDelegate) {
            class_addProtocol(YandexLoginSdkPlugin.self, sceneProtocol)
            _ = (registrar as AnyObject).perform(addSceneDelegate, with: instance)
        }
        registrar.addApplicationDelegate(instance)
        YandexLoginSDK.shared.add(observer: instance)
    }

    /// Mirrors a native diagnostic event into the Dart-side
    /// `YandexLoginSdk.onLog` hook. Gated by the `nativeLogging` flag the Dart
    /// layer sends with each signIn (true only while a log handler is
    /// installed).
    private func nativeLog(_ level: String, _ message: String) {
        guard loggingEnabled else { return }
        channel?.invokeMethod("log", arguments: ["level": level, "message": message])
    }

    /// Manual forwarding for custom scene delegates that bypass Flutter.
    @discardableResult
    public static func handle(openURL url: URL) -> Bool {
        guard let owner = signingIn, let redirect = owner.redirect,
              url.scheme == "yx" + redirect.clientID, (url.host ?? "").isEmpty,
              url.path == "/auth/finish" else { return false }
        return owner.handleRedirect(url.query) {
            try YandexLoginSDK.shared.handleOpenURL(url)
        }
    }

    /// Forwards a Universal Link callback to the underlying Yandex SDK.
    @discardableResult
    public static func handle(continue userActivity: NSUserActivity) -> Bool {
        guard let owner = signingIn, let redirect = owner.redirect,
              userActivity.activityType == NSUserActivityTypeBrowsingWeb,
              let url = userActivity.webpageURL, url.scheme == "https",
              url.path == "/auth/finish" else { return false }
        let test = Bundle.main.object(forInfoDictionaryKey: "YandexLoginSDKUseTestEnvironment") as? Bool ?? false
        let domain = test ? "oauth-test.ru" : "oauth.ru"
        guard url.host == "yx\(redirect.clientID).\(domain)" else { return false }
        return owner.handleRedirect(url.fragment) {
            try YandexLoginSDK.shared.handleUserActivity(userActivity)
        }
    }

    // LoginSDK 3.1/3.2 retains previous states and throws on OAuth errors
    // before notifying observers. Only the current request can finish here.
    private func handleRedirect(_ parameters: String?, forward: () throws -> Void) -> Bool {
        guard let parameters, let redirect else { return false }
        let components = URLComponents(string: "?" + parameters)
        let states = components?.queryItems?.filter { $0.name == "state" } ?? []
        guard states.count == 1, states[0].value == redirect.state else { return false }

        // A successful forward starts asynchronous token exchange. Ignore
        // duplicate callbacks until the SDK observer delivers its result.
        self.redirect = nil
        do {
            try forward()
        } catch {
            let cancelled = Self.isCancellation(error)
            takePendingResult()?(FlutterError(
                code: cancelled ? "CANCELLED" : "SDK_ERROR",
                message: cancelled ? "Sign-in cancelled" : "Invalid Yandex sign-in response",
                details: nil
            ))
        }
        return true
    }

    private func takePendingResult() -> FlutterResult? {
        guard let pending = pendingResult else { return nil }
        Self.signingIn = nil
        pendingResult = nil
        redirect = nil
        return pending
    }

    public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        switch call.method {
        case "checkConfiguration":
            let args = call.arguments as? [String: Any]
            result([
                "platform": "ios",
                "sdkVersion": YandexLoginSDK.version,
                "errors": Self.configurationErrors(
                    clientId: args?["clientId"] as? String ?? "",
                    webOnly: (args?["strategy"] as? String) == "webOnly"
                )
            ] as [String: Any])
        case "signIn":
            handleSignIn(call, result: result)
        case "signOut":
            handleSignOut(result)
        default:
            result(FlutterMethodNotImplemented)
        }
    }

    static func configurationErrors(
        clientId: String, webOnly: Bool, info: [String: Any] = Bundle.main.infoDictionary ?? [:]
    ) -> [String] {
        var errors: [String] = []
        let types = info["CFBundleURLTypes"] as? [[String: Any]] ?? []
        if !types.contains(where: {
            ($0["CFBundleURLSchemes"] as? [String])?.contains("yx" + clientId) == true
        }) {
            errors.append("MISSING_URL_SCHEME")
        }
        let schemes = info["LSApplicationQueriesSchemes"] as? [String] ?? []
        if !webOnly && !schemes.contains("primaryyandexloginsdk") {
            errors.append("MISSING_PRIMARY_QUERY_SCHEME")
        }
        if !webOnly && !schemes.contains("secondaryyandexloginsdk") {
            errors.append("MISSING_SECONDARY_QUERY_SCHEME")
        }
        return errors
    }

    /// Clears the SDK's locally-cached login state.
    ///
    /// `YandexLoginSDK.logout()` removes the stored token/JWT, the PKCE
    /// verifier and CSRF states from the Keychain. It is local-only: it does
    /// not revoke the token on Yandex's servers. Clearing the cache forces the
    /// next `authorize` to present interactive UI instead of returning the
    /// cached result.
    private func handleSignOut(_ result: @escaping FlutterResult) {
        do {
            Self.recoverable = nil
            try YandexLoginSDK.shared.logout()
            result(nil)
        } catch {
            result(FlutterError(code: "SDK_ERROR", message: error.localizedDescription, details: nil))
        }
    }

    private func handleSignIn(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        guard Self.signingIn == nil else {
            result(FlutterError(code: "BUSY", message: "Another sign-in is in progress", details: nil))
            return
        }
        guard
            let args = call.arguments as? [String: Any],
            let clientId = args["clientId"] as? String,
            !clientId.isEmpty
        else {
            result(FlutterError(code: "BAD_ARGS", message: "clientId is required", details: nil))
            return
        }
        let retryId = args["retryId"] as? String
        if let retryId,
           Self.recoverable?.id != retryId || Self.recoverable?.clientId != clientId {
            result(FlutterError(code: "UNAUTHORIZED", message: "Login is no longer current", details: nil))
            return
        }
        let webOnly = (args["strategy"] as? String) == "webOnly"
        let strategy: YandexLoginSDK.AuthorizationStrategy = webOnly ? .webOnly : .default
        loggingEnabled = (args["nativeLogging"] as? Bool) ?? false
        do {
            let sdk = YandexLoginSDK.shared
            Self.recoverable = nil
            try sdk.activate(with: clientId, authorizationStrategy: strategy)
            guard let rootVC = Self.topViewController() else {
                result(FlutterError(code: "NO_VC", message: "Root view controller not found", details: nil))
                return
            }
            try LegacyLoginCache.prepare(for: clientId, sdkVersion: YandexLoginSDK.version) {
                try sdk.logout()
            }
            if retryId != nil { try sdk.logout() }
            Self.signingIn = self
            pendingResult = { value in
                guard var success = value as? [String: String] else {
                    result(value)
                    return
                }
                let id = UUID().uuidString
                Self.recoverable = (id, clientId)
                success["recoveryId"] = id
                result(success)
            }
            nativeLog("debug", "starting authorization (strategy=\(strategy))")
            try sdk.authorize(
                with: rootVC,
                customValues: nil,
                authorizationStrategy: strategy
            )
            // A cached login may already have completed synchronously.
            if pendingResult != nil, let state = sdk.getLatestState() {
                redirect = (clientId, state)
            }
        } catch {
            _ = takePendingResult()
            nativeLog("error", "authorize failed to start: \(error.localizedDescription)")
            let errors = Self.configurationErrors(clientId: clientId, webOnly: webOnly)
            result(FlutterError(code: "SDK_ERROR", message: error.localizedDescription,
                                details: errors.isEmpty ? nil : ["configurationErrors": errors]))
        }
    }

    private static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes
        let windowScene = scenes.first(where: { $0.activationState == .foregroundActive }) as? UIWindowScene
            ?? scenes.first as? UIWindowScene
        let window = windowScene?.windows.first(where: { $0.isKeyWindow }) ?? windowScene?.windows.first
        var vc = window?.rootViewController
        while let presented = vc?.presentedViewController { vc = presented }
        return vc
    }

    /// `localizedDescription` is translated by the system, so cancellation is
    /// detected by error domain + code first; the English substring check is
    /// only a last resort for the SDK's own (non-localized) messages, such as
    /// `userClosedWebViewController`.
    private static func isCancellation(_ error: Error) -> Bool {
        if let asError = error as? ASWebAuthenticationSessionError,
           asError.code == .canceledLogin {
            return true
        }
        let nsError = error as NSError
        switch (nsError.domain, nsError.code) {
        case (ASWebAuthenticationSessionErrorDomain, ASWebAuthenticationSessionError.canceledLogin.rawValue),
             // SFAuthenticationErrorDomain / canceledLogin — the symbol is
             // deprecated, the literal avoids a build warning.
             ("com.apple.SafariServices.Authentication", 1),
             (NSCocoaErrorDomain, NSUserCancelledError):
            return true
        default:
            break
        }
        if let sdkError = error as? YandexLoginSDKError,
           (sdkError.message.contains("closed the view controller") ||
            sdkError.message == "Got an error in response URL parameters.\n- error: access_denied") {
            return true
        }
        let desc = nsError.localizedDescription.lowercased()
        return desc.contains("cancel") || desc.contains("close")
    }

    // MARK: - UIApplicationDelegate (registered via addApplicationDelegate)

    public func application(
        _ application: UIApplication,
        open url: URL,
        options: [UIApplication.OpenURLOptionsKey: Any] = [:]
    ) -> Bool {
        return Self.handle(openURL: url)
    }

    public func application(
        _ application: UIApplication,
        continue userActivity: NSUserActivity,
        restorationHandler: @escaping ([Any]) -> Void
    ) -> Bool {
        return Self.handle(continue: userActivity)
    }

    // MARK: - FlutterSceneLifeCycleDelegate selectors (when available)

    @objc(scene:openURLContexts:)
    public func scene(_ scene: UIScene, openURLContexts contexts: Set<UIOpenURLContext>) -> Bool {
        contexts.contains { Self.handle(openURL: $0.url) }
    }

    @objc(scene:continueUserActivity:)
    public func scene(_ scene: UIScene, continue activity: NSUserActivity) -> Bool {
        Self.handle(continue: activity)
    }
}

extension YandexLoginSdkPlugin: YandexLoginSDKObserver {
    public func didFinishLogin(with result: Result<LoginResult, Error>) {
        guard let pending = takePendingResult() else { return }
        switch result {
        case .success(let loginResult):
            nativeLog("debug", "sign-in succeeded")
            pending([
                "token": loginResult.token,
                "jwt": loginResult.jwt,
            ])
        case .failure(let error):
            let cancelled = Self.isCancellation(error)
            nativeLog(
                cancelled ? "info" : "error",
                cancelled ? "sign-in cancelled by user" : "sign-in failed: \(error.localizedDescription)"
            )
            pending(FlutterError(
                code: cancelled ? "CANCELLED" : "SDK_ERROR",
                message: error.localizedDescription,
                details: nil
            ))
        }
    }
}
