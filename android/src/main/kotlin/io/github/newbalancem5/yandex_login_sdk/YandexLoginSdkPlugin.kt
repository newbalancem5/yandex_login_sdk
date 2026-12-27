package io.github.newbalancem5.yandex_login_sdk

import androidx.activity.result.ActivityResultLauncher
import androidx.fragment.app.FragmentActivity
import com.yandex.authsdk.YandexAuthException
import com.yandex.authsdk.YandexAuthLoginOptions
import com.yandex.authsdk.YandexAuthOptions
import com.yandex.authsdk.YandexAuthResult
import com.yandex.authsdk.YandexAuthSdk
import com.yandex.authsdk.internal.strategy.LoginType
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.MethodChannel.MethodCallHandler
import io.flutter.plugin.common.MethodChannel.Result

class YandexLoginSdkPlugin :
    FlutterPlugin,
    ActivityAware,
    MethodCallHandler {

    private lateinit var channel: MethodChannel
    private var activity: FragmentActivity? = null
    private var setupError: String? = "NO_ACTIVITY"
    private var options: YandexAuthOptions? = null
    private var sdk: YandexAuthSdk? = null
    private var launcher: ActivityResultLauncher<YandexAuthLoginOptions>? = null
    private var pendingResult: Result? = null
    private var loggingEnabled = false

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel = MethodChannel(binding.binaryMessenger, CHANNEL)
        channel.setMethodCallHandler(this)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel.setMethodCallHandler(null)
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        val act = binding.activity as? FragmentActivity
        if (act == null) {
            failSetup("NOT_FRAGMENT_ACTIVITY")
            return
        }
        activity = act
        recreateSdk(act)
    }

    private fun failSetup(code: String) {
        setupError = code
        // A retained sign-in must also complete if reattachment fails.
        pendingResult?.error("CONFIGURATION_ERROR", code, null)
        pendingResult = null
    }

    /**
     * (Re)creates the SDK and the result launcher for [act]. REGISTRY_KEY is
     * stable across Activity recreations, so a result produced while the
     * Activity was being recreated (e.g. rotation during sign-in) is
     * redelivered here by the restored registry.
     */
    private fun recreateSdk(act: FragmentActivity) {
        launcher?.unregister()
        launcher = null
        val authOptions = try {
            // Reads the merged manifest. A missing client ID throws here.
            YandexAuthOptions(act, loggingEnabled)
        } catch (_: RuntimeException) {
            options = null
            failSetup("INVALID_MANIFEST")
            return
        }
        options = authOptions
        setupError = null
        sdk = YandexAuthSdk.create(authOptions)
        launcher = act.activityResultRegistry.register(
            REGISTRY_KEY,
            sdk!!.contract,
        ) { result -> deliverResult(result) }
    }

    override fun onDetachedFromActivity() {
        disposeActivity()
        pendingResult?.error("DETACHED", "Activity detached during sign-in", null)
        pendingResult = null
    }

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) =
        onAttachedToActivity(binding)

    override fun onDetachedFromActivityForConfigChanges() {
        // Keep pendingResult: the auth result survives the config change and
        // is redelivered through the re-registered launcher.
        disposeActivity()
    }

    private fun disposeActivity() {
        launcher?.unregister()
        launcher = null
        sdk = null
        options = null
        setupError = "NO_ACTIVITY"
        activity = null
    }

    override fun onMethodCall(call: MethodCall, result: Result) {
        when (call.method) {
            "checkConfiguration" -> result.success(configurationReport(
                call.argument<String>("clientId").orEmpty(),
                options?.clientId, options?.oauthHost, setupError,
            ))
            "signIn" -> handleSignIn(call, result)
            "signOut" -> handleSignOut(result)
            else -> result.notImplemented()
        }
    }

    internal fun configurationReport(
        clientId: String, manifestId: String?, host: String?, setupError: String?,
    ): Map<String, Any> {
        val errors = mutableListOf<String>()
        val warnings = mutableListOf<String>()
        if (setupError != null) {
            errors.add(setupError)
        } else {
            if (manifestId.isNullOrBlank() || manifestId == "REPLACE_WITH_YOUR_CLIENT_ID") {
                errors.add("INVALID_MANIFEST_CLIENT_ID")
            } else if (manifestId != clientId) {
                // A runtime override is allowed, but intent filters use the manifest ID.
                warnings.add("CLIENT_ID_MISMATCH")
            }
            if (host.isNullOrBlank()) errors.add("MISSING_OAUTH_HOST")
        }
        return mapOf(
            "platform" to "android", "sdkVersion" to BuildConfig.YANDEX_SDK_VERSION,
            "errors" to errors, "warnings" to warnings,
        )
    }

    /**
     * Clears local sign-in state.
     *
     * The Yandex `authsdk` (3.x) is stateless and exposes no logout/revoke, so
     * there is no native SDK session to clear. This resolves successfully as a
     * documented no-op; the app should drop its own copy of the token. It does
     * not revoke the token on Yandex's servers nor clear the Yandex-app /
     * Chrome-tab cookie session.
     */
    private fun handleSignOut(result: Result) {
        nativeLog("debug", "signOut(): no-op on Android (stateless authsdk)")
        result.success(null)
    }

    private fun handleSignIn(call: MethodCall, result: Result) {
        if (pendingResult != null) {
            result.error("BUSY", "Another sign-in is in progress", null)
            return
        }
        if (setupError == "NO_ACTIVITY") {
            result.error("NO_ACTIVITY", "Plugin is not attached to a FragmentActivity", null)
            return
        }
        val nativeLogging = call.argument<Boolean>("nativeLogging") ?: false
        if (nativeLogging != loggingEnabled) {
            loggingEnabled = nativeLogging
            activity?.let { recreateSdk(it) }
        }
        if (launcher == null) {
            result.error("CONFIGURATION_ERROR", setupError, null)
            return
        }
        // authsdk 3.2+ lets the login options override the manifest clientId
        // at runtime; blank/null falls back to the manifest value.
        val clientId = call.argument<String>("clientId")
        val loginType = when (call.argument<String>("strategy")) {
            "webOnly" -> LoginType.CHROME_TAB
            else -> LoginType.NATIVE
        }
        pendingResult = result
        nativeLog("debug", "launching sign-in (loginType=$loginType)")
        try {
            launcher!!.launch(YandexAuthLoginOptions(loginType, clientId))
        } catch (e: Throwable) {
            pendingResult = null
            nativeLog("error", "launcher.launch failed: ${e.message}")
            result.error("SDK_ERROR", e.message ?: "launcher.launch failed", null)
        }
    }

    private fun deliverResult(authResult: YandexAuthResult) {
        val pending = pendingResult ?: return
        pendingResult = null
        when (authResult) {
            is YandexAuthResult.Success -> {
                nativeLog("debug", "sign-in succeeded (expiresIn=${authResult.token.expiresIn})")
                pending.success(
                    mapOf(
                        "token" to authResult.token.value,
                        "expiresIn" to authResult.token.expiresIn,
                    )
                )
            }
            is YandexAuthResult.Failure -> {
                nativeLog("error", "sign-in failed: ${authResult.exception.message}")
                pending.error(
                    "SDK_ERROR",
                    authResult.exception.message ?: "Yandex auth failed",
                    (authResult.exception as? YandexAuthException)?.errors?.joinToString(),
                )
            }
            YandexAuthResult.Cancelled -> {
                nativeLog("info", "sign-in cancelled by user")
                pending.error("CANCELLED", "User cancelled", null)
            }
        }
    }

    /**
     * Mirrors a native diagnostic event into the Dart-side `YandexLoginSdk.onLog`
     * hook. Gated by the `nativeLogging` flag the Dart layer sends with each
     * signIn (true only while a log handler is installed).
     */
    private fun nativeLog(level: String, message: String) {
        if (!loggingEnabled) return
        channel.invokeMethod("log", mapOf("level" to level, "message" to message))
    }

    private companion object {
        const val CHANNEL = "yandex_login_sdk"
        const val REGISTRY_KEY = "yandex_login_sdk:auth"
    }
}
