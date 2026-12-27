package io.github.newbalancem5.yandex_login_sdk

import android.app.Activity
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.mockito.Mockito
import kotlin.test.Test
import kotlin.test.assertEquals

/*
 * Unit tests for the method-call dispatch of the Kotlin plugin layer. The
 * happy path of signIn needs a real FragmentActivity + the Yandex SDK and is
 * covered manually via the example app; these tests pin down the branches
 * that are reachable without an Activity.
 *
 * Run with `./gradlew yandex_login_sdk:testDebugUnitTest` from
 * `example/android/` (also executed in CI).
 */
internal class YandexLoginSdkPluginTest {
    @Test
    fun invalidActivityDoesNotCrashRegistration() {
        val plugin = YandexLoginSdkPlugin()
        val binding = Mockito.mock(ActivityPluginBinding::class.java)
        val activity = Mockito.mock(Activity::class.java)
        Mockito.`when`(binding.activity).thenReturn(activity)
        plugin.onAttachedToActivity(binding)
        val result = Mockito.mock(MethodChannel.Result::class.java)
        plugin.onMethodCall(MethodCall("checkConfiguration", mapOf("clientId" to "client")), result)
        Mockito.verify(result).success(mapOf(
            "platform" to "android", "sdkVersion" to BuildConfig.YANDEX_SDK_VERSION,
            "errors" to listOf("NOT_FRAGMENT_ACTIVITY"), "warnings" to emptyList<String>(),
        ))
        plugin.onMethodCall(MethodCall("signIn", mapOf("clientId" to "client")), result)
        Mockito.verify(result).error("CONFIGURATION_ERROR", "NOT_FRAGMENT_ACTIVITY", null)
    }

    @Test
    fun configurationReportsManifestErrorsAndAllowsRuntimeOverrides() {
        val plugin = YandexLoginSdkPlugin()
        val valid = plugin.configurationReport("client", "client", "oauth.yandex.ru", null)
        assertEquals(emptyList<String>(), valid["errors"])
        assertEquals(emptyList<String>(), valid["warnings"])
        val missing = plugin.configurationReport("client", "", null, null)
        assertEquals(listOf("INVALID_MANIFEST_CLIENT_ID", "MISSING_OAUTH_HOST"), missing["errors"])
        val override = plugin.configurationReport("client", "other", "oauth.yandex.ru", null)
        assertEquals(listOf("CLIENT_ID_MISMATCH"), override["warnings"])
        assertEquals(emptyList<String>(), override["errors"])
    }

    @Test
    fun signOut_resolvesSuccessfullyAsNoOp() {
        val plugin = YandexLoginSdkPlugin()
        val mockResult = Mockito.mock(MethodChannel.Result::class.java)

        plugin.onMethodCall(MethodCall("signOut", null), mockResult)

        Mockito.verify(mockResult).success(null)
        Mockito.verifyNoMoreInteractions(mockResult)
    }

    @Test
    fun signIn_withoutActivity_errorsWithNoActivity() {
        val plugin = YandexLoginSdkPlugin()
        val mockResult = Mockito.mock(MethodChannel.Result::class.java)

        plugin.onMethodCall(MethodCall("signIn", mapOf("clientId" to "cid")), mockResult)

        Mockito.verify(mockResult).error(
            Mockito.eq("NO_ACTIVITY"),
            Mockito.anyString(),
            Mockito.isNull(),
        )
        Mockito.verifyNoMoreInteractions(mockResult)
    }

    @Test
    fun unknownMethod_reportsNotImplemented() {
        val plugin = YandexLoginSdkPlugin()
        val mockResult = Mockito.mock(MethodChannel.Result::class.java)

        plugin.onMethodCall(MethodCall("getPlatformVersion", null), mockResult)

        Mockito.verify(mockResult).notImplemented()
        Mockito.verifyNoMoreInteractions(mockResult)
    }
}
