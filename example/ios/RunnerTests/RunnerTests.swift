import AuthenticationServices
import Flutter
import UIKit
import XCTest
import YandexLoginSDK

@testable import yandex_login_sdk

// Exercise the plugin and the real SDK without a user account.
//
// Run with `xcodebuild test -workspace Runner.xcworkspace -scheme Runner
// -destination 'platform=iOS Simulator,name=<device>'` from `example/ios/`
// after a `flutter build ios --simulator --debug`.

private final class LoginResponses: URLProtocol {
  override class func canInit(with request: URLRequest) -> Bool { true }

  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

  override func startLoading() {
    let url = request.url!
    let data: String
    switch url.absoluteString {
    case "https://oauth.yandex.ru/token": data = #"{"access_token":"test-token"}"#
    case "https://login.yandex.ru/info": data = "test-jwt"
    default:
      client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
      return
    }
    let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    client?.urlProtocol(self, didLoad: Data(data.utf8))
    client?.urlProtocolDidFinishLoading(self)
  }

  override func stopLoading() {}
}

class RunnerTests: XCTestCase {

  // Let the real SDK activate, create PKCE state and process redirects.
  @MainActor
  func testRedirectFailureReleasesLoginAndIgnoresStaleCallbacks() throws {
    let client = String(repeating: "0", count: 32)
    let scheme = "yx" + client
    let types = Bundle.main.object(forInfoDictionaryKey: "CFBundleURLTypes") as? [[String: Any]]
    try XCTSkipUnless(types?.contains {
      ($0["CFBundleURLSchemes"] as? [String])?.contains(scheme) == true
    } == true, "The example has been configured with a custom client ID")
    let start = try XCTUnwrap(class_getInstanceMethod(
      ASWebAuthenticationSession.self, #selector(ASWebAuthenticationSession.start)))
    let stub: @convention(block) (ASWebAuthenticationSession) -> Bool = { _ in true }
    let replacement = imp_implementationWithBlock(stub)
    let original = method_setImplementation(start, replacement)
    defer {
      method_setImplementation(start, original)
      imp_removeBlock(replacement)
    }

    let plugin = YandexLoginSdkPlugin()
    let sdk = YandexLoginSDK.shared
    try sdk.logout()
    sdk.add(observer: plugin)
    defer {
      sdk.remove(observer: plugin)
      try? sdk.logout()
    }
    var results: [String] = []
    let login = FlutterMethodCall(methodName: "signIn", arguments: [
      "clientId": client, "strategy": "webOnly"
    ])
    let record: FlutterResult = { results.append(self.errorCode($0) ?? "unexpected") }
    plugin.handle(login, result: record)
    XCTAssertTrue(results.isEmpty)
    let first = try XCTUnwrap(sdk.getLatestState())
    XCTAssertEqual(errorCode(call(YandexLoginSdkPlugin(), "signIn", login.arguments)), "BUSY")
    let denied = try XCTUnwrap(URL(string:
      "\(scheme):///auth/finish?error=access_denied&state=\(first)"))
    XCTAssertFalse(YandexLoginSdkPlugin.handle(openURL:
      URL(string: "\(scheme):///auth/finish?error=access_denied&state=other")!))
    for query in ["error=access_denied", "state=other&state=\(first)&error=access_denied"] {
      XCTAssertFalse(YandexLoginSdkPlugin.handle(openURL:
        URL(string: "\(scheme):///auth/finish?\(query)")!))
    }
    XCTAssertTrue(results.isEmpty)
    XCTAssertTrue(YandexLoginSdkPlugin.handle(openURL: denied))
    XCTAssertEqual(results, ["CANCELLED"])

    plugin.handle(login, result: record)
    let second = try XCTUnwrap(sdk.getLatestState())
    XCTAssertNotEqual(first, second)
    XCTAssertFalse(YandexLoginSdkPlugin.handle(openURL: denied))
    XCTAssertEqual(results, ["CANCELLED"])
    let failed = try XCTUnwrap(URL(string:
      "\(scheme):///auth/finish?error=server_error&state=\(second)"))
    XCTAssertTrue(plugin.application(UIApplication.shared, open: failed))
    XCTAssertEqual(results, ["CANCELLED", "SDK_ERROR"])
    XCTAssertFalse(YandexLoginSdkPlugin.handle(openURL: failed))

    // Route a Universal Link through the example's actual FlutterSceneDelegate.
    plugin.handle(login, result: record)
    let third = try XCTUnwrap(sdk.getLatestState())
    let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first)
    let activity = NSUserActivity(activityType: NSUserActivityTypeBrowsingWeb)
    let path = "/auth/finish?platform=ios#state=\(third)&error=access_denied"
    activity.webpageURL = URL(string: "https://example.org" + path)
    XCTAssertFalse(YandexLoginSdkPlugin.handle(continue: activity))
    activity.webpageURL = URL(string: "https://\(scheme).oauth.ru" + path)
    scene.delegate?.scene?(scene, continue: activity)
    XCTAssertEqual(results, ["CANCELLED", "SDK_ERROR", "CANCELLED"])

    // Let LoginSDK perform both HTTP requests using local responses.
    // LoginSDK creates a private session using URLSessionConfiguration.default.
    let configuration = try XCTUnwrap(class_getClassMethod(
      URLSessionConfiguration.self, #selector(getter: URLSessionConfiguration.default)))
    let offline: @convention(block) (AnyObject) -> URLSessionConfiguration = { _ in
      let config = URLSessionConfiguration.ephemeral
      config.protocolClasses = [LoginResponses.self]
      return config
    }
    let networkStub = imp_implementationWithBlock(offline)
    let defaultConfig = method_setImplementation(configuration, networkStub)
    defer {
      method_setImplementation(configuration, defaultConfig)
      imp_removeBlock(networkStub)
    }
    let completed = expectation(description: "LoginSDK exchanged the code exactly once")
    let expected = ["token": "test-token", "jwt": "test-jwt"]
    var received: Any?
    plugin.handle(login) { value in
      received = value
      completed.fulfill()
    }
    let state = try XCTUnwrap(sdk.getLatestState())
    let success = try XCTUnwrap(URL(string:
      "\(scheme):///auth/finish?platform=ios&code=test-code&state=\(state)"))
    XCTAssertTrue(YandexLoginSdkPlugin.handle(openURL: success))
    XCTAssertFalse(YandexLoginSdkPlugin.handle(openURL: success))
    wait(for: [completed], timeout: 5)
    if let error = received as? FlutterError {
      return XCTFail("LoginSDK returned \(error.code): \(error.message ?? "")")
    }
    XCTAssertEqual(received as? [String: String], expected)
    // A cached result completes synchronously without another redirect.
    XCTAssertEqual(call(plugin, "signIn", login.arguments) as? [String: String], expected)
    XCTAssertFalse(YandexLoginSdkPlugin.handle(openURL: success))
  }

  func testLegacyCacheClearsUnknownOwnerAndClientSwitchesOnly() throws {
    let suite = UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    var clears = 0
    func prepare(_ client: String) throws {
      try LegacyLoginCache.prepare(
        for: client, sdkVersion: "3.1.1", defaults: UserDefaults(suiteName: suite)!
      ) { clears += 1 }
    }

    try prepare("a")
    XCTAssertEqual(clears, 1)
    try prepare("a")
    XCTAssertEqual(clears, 1)
    try prepare("b")
    try prepare("b")
    try prepare("a")
    XCTAssertEqual(clears, 3)
  }

  func testLegacyCacheRetriesAfterFailedLogout() throws {
    let suite = UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    // LoginSDK 3.2.0 reports version 3.0.2.
    XCTAssertThrowsError(try LegacyLoginCache.prepare(
      for: "a", sdkVersion: "3.0.2", defaults: defaults
    ) { throw URLError(.unknown) })
    var retried = false
    try LegacyLoginCache.prepare(for: "a", sdkVersion: "3.0.2", defaults: defaults) {
      retried = true
    }
    XCTAssertTrue(retried)
  }

  func testPerClientSDKKeepsItsOwnCache() throws {
    for version in ["3.3.0", "3.10.0"] {
      for client in ["a", "b"] {
        try LegacyLoginCache.prepare(for: client, sdkVersion: version) {
          XCTFail("SDK \(version) already isolates client caches")
        }
      }
    }
  }

  private func call(
    _ plugin: YandexLoginSdkPlugin,
    _ method: String,
    _ arguments: Any? = nil
  ) -> Any? {
    let done = expectation(description: "result block must be called")
    var received: Any?
    plugin.handle(FlutterMethodCall(methodName: method, arguments: arguments)) { result in
      received = result
      done.fulfill()
    }
    waitForExpectations(timeout: 1)
    return received
  }

  private func errorCode(_ result: Any?) -> String? {
    (result as? FlutterError)?.code
  }

  func testUnknownMethodReportsNotImplemented() {
    let result = call(YandexLoginSdkPlugin(), "getPlatformVersion")

    XCTAssertTrue(result as AnyObject === FlutterMethodNotImplemented)
  }

  func testSignOutResolvesWithNil() {
    let result = call(YandexLoginSdkPlugin(), "signOut")

    XCTAssertNil(result)
  }

  func testSignInWithoutArgumentsIsBadArgs() {
    XCTAssertEqual(errorCode(call(YandexLoginSdkPlugin(), "signIn")), "BAD_ARGS")
  }

  func testSignInWithoutClientIdIsBadArgs() {
    let result = call(YandexLoginSdkPlugin(), "signIn", ["strategy": "auto"])

    XCTAssertEqual(errorCode(result), "BAD_ARGS")
  }

  func testSignInWithEmptyClientIdIsBadArgs() {
    let result = call(YandexLoginSdkPlugin(), "signIn", ["clientId": ""])

    XCTAssertEqual(errorCode(result), "BAD_ARGS")
  }

  // Goes through the real YandexLoginSDK: activation fails because the host
  // Info.plist has no `yx<clientId>` URL scheme for this id.
  func testSignInWithUnregisteredClientIdFailsAndDoesNotStayBusy() {
    let plugin = YandexLoginSdkPlugin()
    let args = ["clientId": "unregistered_test_client"]

    XCTAssertEqual(errorCode(call(plugin, "signIn", args)), "SDK_ERROR")
    XCTAssertEqual(errorCode(call(plugin, "signIn", args)), "SDK_ERROR")
  }
}
