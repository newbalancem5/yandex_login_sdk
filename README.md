# yandex_login_sdk

[![pub package](https://img.shields.io/pub/v/yandex_login_sdk.svg)](https://pub.dev/packages/yandex_login_sdk)
[![CI](https://github.com/newbalancem5/yandex_login_sdk/actions/workflows/ci.yml/badge.svg)](https://github.com/newbalancem5/yandex_login_sdk/actions/workflows/ci.yml)
[![Coverage Status](https://coveralls.io/repos/github/newbalancem5/yandex_login_sdk/badge.svg?branch=main)](https://coveralls.io/github/newbalancem5/yandex_login_sdk?branch=main)
[![License: BSD-3-Clause](https://img.shields.io/badge/License-BSD%203--Clause-blue.svg)](LICENSE)

A Flutter plugin for Yandex sign-in on **Android**, **iOS** and **Web**. On
mobile it wraps the official **Yandex LoginSDK** — native single sign-on
through installed Yandex apps (Browser, Mail, Старт, …) with automatic
fallback to a Chrome Custom Tab, WebView, or `ASWebAuthenticationSession`. On
web it runs the OAuth 2.0 **Authorization Code + PKCE** flow in a popup.

- ✅ Native SSO via installed Yandex apps (Android / iOS)
- ✅ Automatic browser fallback when no Yandex app is present
- ✅ **Web support** — code + PKCE popup flow, token never appears in a URL
- ✅ Optional `webOnly` strategy to skip the installed apps entirely
- ✅ Cancellation surfaced as a typed exception
- ✅ Returns the OAuth `access_token` (and JWT on iOS, `expires_in` on Android/Web)
- ✅ Fetch the user profile (`getUserInfo`) and a cross-platform JWT (`getJwt`) — pure Dart
- ✅ Sign in and load a profile in one call with `signInWithProfile()`
- ✅ Check local Android, iOS and Web settings with `checkConfiguration()`
- ✅ `signOut()` to clear local sign-in state
- ✅ **100% Dart test coverage**, every commit verified by CI

> Yandex sign-in has been tested in production on **Android**.
> On **iOS**, sign-in succeeded on a physical iPhone with version `1.0.3`
> from pub.dev. See [iOS verification](#ios-verification) for details.

## Setup

### 1. Register an OAuth app in Yandex

Create or open your app at [oauth.yandex.ru](https://oauth.yandex.ru), enable
the **mobile platform**, and provide both bundle identifiers:

- iOS Bundle ID
- Android Package name

You'll get a `client_id` (32-char hex string) — used in every step below.

### 2. Add the dependency

```yaml
dependencies:
  yandex_login_sdk: ^1.1.0
```

### 3. Android setup

**`android/app/build.gradle.kts`** — add manifest placeholders (required for
the native SDK to initialize; the `clientId` you pass to `signIn` overrides
the placeholder value at runtime):

```kotlin
android {
    defaultConfig {
        manifestPlaceholders["YANDEX_CLIENT_ID"] = "<your_client_id>"
        manifestPlaceholders["YANDEX_OAUTH_HOST"] = "oauth.yandex.ru"
    }
}
```

**`android/app/src/main/kotlin/.../MainActivity.kt`** — switch to
`FlutterFragmentActivity` (required for `ActivityResultLauncher`):

```kotlin
import io.flutter.embedding.android.FlutterFragmentActivity

class MainActivity : FlutterFragmentActivity()
```

That's it on Android — the plugin's manifest contributes the package
visibility queries for known Yandex apps.

### 4. iOS setup

**`ios/Runner/Info.plist`** — add the URL scheme returned by the SDK and
declare the schemes it queries:

```xml
<key>CFBundleURLTypes</key>
<array>
    <dict>
        <key>CFBundleTypeRole</key><string>Editor</string>
        <key>CFBundleURLName</key><string>YandexLoginSDK</string>
        <key>CFBundleURLSchemes</key>
        <array>
            <string>yx0123456789abcdef0123456789abcdef</string>
            <!-- "yx" + your client_id, no angle brackets -->
        </array>
    </dict>
</array>

<key>LSApplicationQueriesSchemes</key>
<array>
    <string>primaryyandexloginsdk</string>
    <string>secondaryyandexloginsdk</string>
</array>
```

**iOS callbacks.** Standard `FlutterAppDelegate` apps and Flutter versions
that provide `FlutterSceneDelegate` with plugin scene registration receive
callbacks automatically. Existing manual forwarding still works.

If your custom scene delegate bypasses Flutter, forward both URL schemes and
Universal Links. Keep your existing handler for links the plugin declines.

```swift
import Flutter
import UIKit
import yandex_login_sdk

class SceneDelegate: FlutterSceneDelegate {
  override func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
    if !URLContexts.contains(where: { YandexLoginSdkPlugin.handle(openURL: $0.url) }) {
      super.scene(scene, openURLContexts: URLContexts)
    }
  }

  override func scene(_ scene: UIScene, continue userActivity: NSUserActivity) {
    if !YandexLoginSdkPlugin.handle(continue: userActivity) {
      super.scene(scene, continue: userActivity)
    }
  }
}
```

An `access_denied` redirect with the current OAuth state completes
`signIn()` with `YandexAuthCancelledException`. You can retry immediately.
Returning to the app without a callback does not cancel a pending login.

The plugin targets iOS 13.0. Your Flutter version may require a higher
deployment target. Reading the current OAuth state requires YandexLoginSDK
3.1.1 or later. CocoaPods uses `~> 3.1.1` and Swift Package Manager uses
`>=3.1.1, <3.3.0`. Versions 3.3.0 and 3.4.0 require iOS 15 in the plugin target.
If your Podfile.lock pins 3.1.0, run `pod update YandexLoginSDK` in `ios/`.

Keep both `LSApplicationQueriesSchemes` entries and register a
`yx<client_id>` URL scheme for each OAuth client.

**Switching clients on iOS.** The supported SDKs share a login cache. The plugin
records only the public client ID in app preferences and clears the SDK cache
when the client changes or its owner is unknown. The first sign-in after
upgrading may require an interactive login.

### 5. Web setup

The web flow is plain OAuth (Authorization Code + PKCE) — no Yandex JS SDK,
no client secret.

1. At [oauth.yandex.ru](https://oauth.yandex.ru) enable the **Web services**
   platform for your app and register the Redirect URI:
   `https://your.app/yandex_auth_callback.html` (plus
   `http://localhost:5000/yandex_auth_callback.html` for development — run
   with a fixed port: `flutter run -d chrome --web-port 5000`).

2. Add `web/yandex_auth_callback.html` to your app:

```html
<!DOCTYPE html>
<html>
<head><meta charset="utf-8"><title>Yandex auth callback</title></head>
<body>
<script>
  (function () {
    if (window.opener) {
      window.opener.postMessage(
        'yandex_login_sdk:' + window.location.search + window.location.hash,
        window.location.origin
      );
    }
    window.close();
  })();
</script>
</body>
</html>
```

That's it — `signIn()` opens the Yandex consent popup and resolves with the
token; `getUserInfo` / `getJwt` work in the browser out of the box
(`login.yandex.ru` serves CORS headers). Call `signIn()` from a user gesture
(button tap), otherwise the browser blocks the popup (code `POPUP_BLOCKED`).
If the app is deployed under a sub-path, set
`YandexLoginSdkWeb.redirectUriOverride` before signing in.

## Usage

```dart
import 'package:yandex_login_sdk/yandex_login_sdk.dart';

Future<void> signIn() async {
  try {
    final session = await YandexLoginSdk.signInWithProfile(
      clientId: 'your_yandex_oauth_client_id',
      timeout: const Duration(seconds: 15),
      // strategy: YandexLoginStrategy.webOnly, // skip installed Yandex apps
    );
    final user = session.user;
    print('Signed in as ${user.displayName ?? user.login}');
  } on YandexAuthCancelledException {
    // User dismissed the sheet — no need to show an error.
  } on YandexAuthInProgressException {
    // A sign-in is already running — ignore the extra tap.
  } on YandexAuthUnsupportedException {
    // Handle unsupported desktop platforms.
  } on YandexAuthException catch (e) {
    print('Yandex SDK error ${e.code}');
  }
}
```

Use `signIn()` alone when you only need the token or want to handle profile
errors separately. Existing calls to `signIn()` and `getUserInfo()` still work.

### Profile and retry behavior

`signInWithProfile()` returns a `YandexLoginSession` with the original
`result`, the matching `user`, and getters for `token`, `jwt`, `issuedAt`,
`expiresIn` and `expiresAt`. It makes one profile request per login and
does not request a JWT separately. The optional `timeout` applies to each
profile request. A supplied `httpClient` remains open.

On iOS, pass `retryOnInvalidToken: true` to allow a second sign-in prompt
if the profile endpoint rejects the token with HTTP 401. The plugin clears
the current native cache and retries once using the same client and strategy.
A later login or sign-out invalidates the old attempt's permission to retry.
Cancellation, network errors and a second 401 propagate to the caller.

Recovery is off by default. Android and Web always propagate the 401 without
starting another login. A failed profile request does not return a partial
session. Use the two separate methods if you need to keep the login result
when the profile request fails.

### Check local configuration

Run this separately from a sign-in button, for example on a diagnostics screen.
On Web, call sign-in directly from a user gesture so the browser allows the popup.

```dart
final report = await YandexLoginSdk.checkConfiguration(clientId: clientId);
if (!report.isValid) {
  debugPrint(report.errors.join(', '));
}
for (final warning in report.warnings) {
  debugPrint(warning);
}
```

`isValid` means the local checks found no errors. Warnings are advisory.
The check never signs in, clears a session or calls Yandex. It cannot verify
the OAuth registration, the availability of the Web callback page or the
delivery of a link on a device.

| Platform | Code | What to check |
|---|---|---|
| All | `INVALID_CLIENT_ID` | Replace empty or example IDs and remove surrounding whitespace. |
| iOS | `MISSING_URL_SCHEME` | Add `yx<client_id>` to `CFBundleURLSchemes`. |
| iOS | `MISSING_PRIMARY_QUERY_SCHEME`, `MISSING_SECONDARY_QUERY_SCHEME` | Add the two Yandex schemes to `LSApplicationQueriesSchemes`. The `webOnly` strategy skips these checks. |
| Android | `NO_ACTIVITY`, `NOT_FRAGMENT_ACTIVITY` | Attach the plugin to a `FlutterFragmentActivity`. |
| Android | `INVALID_MANIFEST`, `INVALID_MANIFEST_CLIENT_ID`, `MISSING_OAUTH_HOST` | Check the merged manifest and Gradle placeholders. |
| Android | `CLIENT_ID_MISMATCH` (warning) | A runtime override is allowed. Check the redirect filters generated from the manifest ID. |
| Web | `INVALID_REDIRECT_URI`, `REDIRECT_ORIGIN_MISMATCH`, `INSECURE_REDIRECT_URI` | Use an absolute same-origin HTTPS URL without credentials or a fragment. HTTP is allowed on localhost and loopback. |

`report.sdkVersion` is the declared dependency on Android, the SDK's own
version string on iOS, and `null` on Web. YandexLoginSDK 3.2.0 reports
`3.0.2` internally. Check Xcode's resolved packages for the build version.

### Login strategy

`signIn` accepts an optional `strategy`:

| Value | Android | iOS | Web |
|---|---|---|---|
| `YandexLoginStrategy.auto` (default) | `NATIVE → CHROME_TAB → WEBVIEW` | Yandex apps → web session | popup (ignored) |
| `YandexLoginStrategy.webOnly` | `CHROME_TAB → WEBVIEW` | `ASWebAuthenticationSession` only | popup (ignored) |

There is deliberately no `nativeOnly`: neither native SDK can *require* the
app-only flow — both fall back to the browser when no Yandex app is
installed. On web there is only the popup flow, so the strategy is ignored.

### Fetching the user profile

`getUserInfo` is a pure-Dart call to `login.yandex.ru/info` — it behaves the
same on every platform and needs no native support. Which fields are populated
depends on the permissions your OAuth app was granted (see
[Scopes](#scopes-permissions)).

```dart
final result = await YandexLoginSdk.signIn(clientId: clientId);
final user = await YandexLoginSdk.getUserInfo(token: result.token);

print(user.displayName);   // e.g. "Vasya"
print(user.defaultEmail);  // requires login:email
print(user.avatarUrl());   // requires login:avatar; null when no avatar
```

### Cross-platform JWT

`YandexLoginResult.jwt` is only populated natively on iOS. For a JWT that is
identical on both platforms, call `getJwt` — it fetches the signed JWT from
`login.yandex.ru/info?format=jwt` (the same endpoint the Android SDK uses
internally):

```dart
final jwt = await YandexLoginSdk.getJwt(token: result.token);
```

Both `getUserInfo` and `getJwt` throw `YandexAuthInvalidTokenException` on an
expired or revoked token (HTTP 401), and both accept an optional
`timeout: Duration(...)` that bounds the whole request (code `TIMEOUT` on
expiry).

### Signing out

```dart
await YandexLoginSdk.signOut();
```

- **iOS** — calls the native `YandexLoginSDK.logout()`, clearing the cached
  token/JWT, PKCE verifier and CSRF state from the Keychain. This forces the
  next `signIn` to present interactive UI (and lets the user switch accounts).
- **Android** — the `authsdk` is stateless and has no logout, so this is a
  **documented no-op**.
- **Web** — the plugin holds no session state, so this is a **documented
  no-op** too (the Yandex cookie session in the browser is not touched).

On **both** platforms it is *local only*: it does **not** revoke the token on
Yandex's servers, nor clear the Yandex-app / browser cookie session. Drop your
own copy of the token afterwards.

### Scopes (permissions)

Yandex fixes OAuth permissions when you **register your app** at
[oauth.yandex.ru](https://oauth.yandex.ru). The native Yandex SDKs (3.x) do
**not** support requesting scopes at runtime, so this plugin has no `scopes`
argument. The `YandexScope` constants are provided for reference — they
document which `YandexUserInfo` fields each permission unlocks:

| Constant | Scope | Unlocks |
|---|---|---|
| `YandexScope.loginInfo` | `login:info` | `displayName`, `realName`, `firstName`, `lastName`, `sex` |
| `YandexScope.loginEmail` | `login:email` | `defaultEmail`, `emails` |
| `YandexScope.loginAvatar` | `login:avatar` | `defaultAvatarId` / `avatarUrl()` |
| `YandexScope.loginBirthday` | `login:birthday` | `birthday` |
| `YandexScope.loginDefaultPhone` | `login:default_phone` | `defaultPhone` |

## Logging

The plugin emits diagnostic events through an opt-in callback — disabled by
default, no `print` calls in release builds. While a handler is installed the
**native** Kotlin/Swift layers mirror their own events into the same hook
(prefixed with `[native]`), and on Android the underlying `authsdk`'s logcat
output is enabled too. Wire it up to your logger of choice:

```dart
import 'package:yandex_login_sdk/yandex_login_sdk.dart';

YandexLoginSdk.onLog = (level, message, {error, stackTrace}) {
  switch (level) {
    case YandexLogLevel.error:
      // forward to Sentry, Crashlytics, etc.
      mySentry.captureException(error, stackTrace: stackTrace, hint: message);
    case YandexLogLevel.warning:
    case YandexLogLevel.info:
    case YandexLogLevel.debug:
      myLogger.log(level.name, message);
  }
};
```

What you'll see during a normal flow:

| Level | Message |
|---|---|
| `info` | `signIn() invoked` |
| `debug` | `Invoking native signIn (clientId length=N)` |
| `debug` | `Native signIn returned token (length=N)` |
| `info` | `signIn() succeeded` |

On cancel: `info: signIn() cancelled by user`. On unsupported platform:
`warning: signIn() unsupported on this platform`. On any other error:
`error: signIn() failed: <code> <message>` with `error` and `stackTrace`
populated.

## API

### `YandexLoginSdk.signIn({required String clientId, YandexLoginStrategy strategy = .auto}) → Future<YandexLoginResult>`

Triggers the authorization flow. `clientId` is used on every platform: on
Android it overrides the manifest placeholder at runtime (authsdk 3.2+), on
iOS it (re-)activates the SDK, on web it goes into the OAuth URL. See
[Login strategy](#login-strategy) for `strategy`.

Web-specific error codes: `POPUP_BLOCKED` (call from a user gesture) and
`STATE_MISMATCH` (CSRF-mismatched callback discarded).

### `YandexLoginResult`

| Field        | Type      | Notes                                  |
|--------------|-----------|----------------------------------------|
| `token`      | `String`  | OAuth 2.0 access token                 |
| `jwt`        | `String?` | Native JWT — iOS only. For every platform use `getJwt`. |
| `expiresIn`  | `int?`    | Relative TTL in **seconds** from issuance — Android and Web (`null` on iOS) |
| `issuedAt`   | `DateTime?` | When the sign-in response arrived on the Dart side |
| `expiresAt`  | `DateTime?` (getter) | `issuedAt + expiresIn`; `null` on iOS |

### `YandexLoginSdk.getUserInfo({required String token, http.Client? httpClient, Duration? timeout}) → Future<YandexUserInfo>`

Pure-Dart `GET login.yandex.ru/info`. Throws `YandexAuthInvalidTokenException`
on HTTP 401 and `YandexAuthException` (codes `HTTP_<status>`, `BAD_RESPONSE`,
`TIMEOUT`, `CONNECTION_ERROR`, `BAD_ARGS`) otherwise.

### `YandexLoginSdk.getJwt({required String token, String? jwtSecret, http.Client? httpClient, Duration? timeout}) → Future<String>`

Pure-Dart `GET login.yandex.ru/info?format=jwt`. Returns the raw signed JWT.
`jwtSecret` only changes the HMAC signing key — avoid shipping a real
`client_secret` in the app.

### `YandexLoginSdk.signOut() → Future<void>`

Clears local sign-in state. Real `logout()` on iOS; documented no-op on
Android. Local-only — no server-side revocation. See
[Signing out](#signing-out).

### `YandexUserInfo`

| Field | Type | Notes |
|---|---|---|
| `id` / `login` / `clientId` | `String` | always present |
| `displayName` / `realName` / `firstName` / `lastName` / `sex` | `String?` | `login:info` |
| `defaultEmail` | `String?` | `login:email` |
| `emails` | `List<String>` | `login:email` |
| `defaultAvatarId` + `avatarUrl([size])` | `String?` | `login:avatar` |
| `birthday` | `String?` | `login:birthday`, raw `YYYY-MM-DD` |
| `defaultPhone` | `YandexPhone?` | `login:default_phone` |
| `psuid` / `oldSocialLogin` | `String?` | |
| `raw` | `Map<String, dynamic>` | full decoded body (forward-compat) |

### `YandexLoginSdk.onLog`

| Type | Notes |
|---|---|
| `YandexLogHandler?` | Optional callback `(level, message, {error, stackTrace})`. `null` = silent. See [Logging](#logging) above. |

### Exceptions

| Exception                          | When                                              |
|-----------------------------------|---------------------------------------------------|
| `YandexAuthCancelledException`     | User dismissed the auth sheet or denied access    |
| `YandexAuthInProgressException`    | `signIn` called while another sign-in is running  |
| `YandexAuthUnsupportedException`   | Plugin not available on this platform             |
| `YandexAuthInvalidTokenException`  | `getUserInfo` / `getJwt` got HTTP 401 (expired/revoked token) |
| `YandexAuthTimeoutException`       | HTTP timeout (`TIMEOUT`) |
| `YandexAuthConnectionException`    | HTTP transport failure (`CONNECTION_ERROR`) |
| `YandexAuthConfigurationException` | Invalid sign-in configuration, such as a missing iOS URL scheme |
| `YandexAuthPopupBlockedException`  | Web browser blocked the popup (`POPUP_BLOCKED`) |
| `YandexAuthException`              | Any other SDK / configuration / network error     |

## Testing

The Dart VM suite covers session recovery, configuration reports,
method-channel responses, the `getUserInfo` /
`getJwt` HTTP paths (success, 401, server error, timeout, transport failure,
malformed body), exception types and `YandexUserInfo.fromJson` edge cases.
Coverage is reported to
[Coveralls](https://coveralls.io/github/newbalancem5/yandex_login_sdk) on every
push and pull request.

### iOS verification

- **Physical iPhone** — the manual check covered successful sign-in with
  `yandex_login_sdk` version `1.0.3` from pub.dev.
- **iOS Simulator** — version `1.1.0` passed all 11 tests
  with both CocoaPods (YandexLoginSDK 3.1.1) and SwiftPM (YandexLoginSDK
  3.2.0). The tests cover denial of access, immediate retry, stale and
  duplicate callbacks, Universal Links, token exchange, cached sign-in,
  configuration checks and recovery after a rejected token.

The offline sign-in test uses the native SDK with simulated redirects and
local token and JWT responses. Replacing the example's all-zero client ID
in `Info.plist` skips this test.

### Running tests locally

```bash
flutter test
flutter test --platform chrome test/yandex_login_sdk_popup_test.dart
flutter test --coverage                 # writes coverage/lcov.info
genhtml coverage/lcov.info -o coverage/html && open coverage/html/index.html
```

### CI

Every push and every pull request runs:

1. `dart format --set-exit-if-changed .` — code style gate
2. `flutter analyze` — static analysis must pass
3. `flutter test --coverage` — all tests must pass
4. `flutter pub publish --dry-run` — packaging must be valid
5. Build the example app for Android, iOS and Web to catch native regressions
6. Kotlin unit tests of the Android plugin layer
7. XCTest on the iOS simulator with SwiftPM and CocoaPods
8. OAuth popup message checks in Chrome

### What's not covered

The Dart coverage report excludes the browser popup and native code.
Use the example app and a Yandex account to test interactive sign-in, app
switching and redirect handling on a device.

## Limitations / known issues

- **`expiresIn` / `expiresAt` are `null` on iOS.** The iOS `YandexLoginSDK`
  discards the OAuth `expires_in`; Android and Web populate both. (JWT
  parity is solved — use `getJwt` for an identical JWT everywhere.)
- **Desktop is not supported** — `signIn` throws
  `YandexAuthUnsupportedException` on macOS/Windows/Linux. `getUserInfo` and
  `getJwt` still work there with a token obtained elsewhere.
- **No runtime scopes.** The native Yandex SDKs 3.x fix permissions at
  OAuth-app registration time; there is no per-login scope selection. See
  [Scopes](#scopes-permissions).
- **`signOut()` is local-only.** It clears on-device state (iOS) or is a no-op
  (Android); it never revokes the token server-side or clears the cookie
  session.
- **No `nativeOnly` strategy.** Neither native SDK can require the app-only
  flow — both fall back to the browser when no Yandex app is installed. See
  [Login strategy](#login-strategy).

## License

BSD-3-Clause. See [LICENSE](LICENSE).

This plugin is a community wrapper. The bundled native code (Android and
iOS) ships under Yandex's own license terms — see the
[Yandex LoginSDK iOS](https://github.com/yandexmobile/yandex-login-sdk-ios)
and [Yandex LoginSDK Android](https://github.com/yandexmobile/yandex-login-sdk-android)
repositories.
