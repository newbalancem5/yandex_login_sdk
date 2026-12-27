/// Native Yandex LoginSDK wrapper for Flutter.
///
/// Triggers Yandex authorization via installed Yandex apps (Browser, Mail,
/// Старт, etc.) with automatic fallback to Chrome Custom Tab / WebView on
/// Android and ASWebAuthenticationSession on iOS.
library;

export 'src/yandex_auth_exception.dart';
export 'src/yandex_log.dart' show YandexLogLevel, YandexLogHandler;
export 'src/yandex_login_configuration.dart';
export 'src/yandex_login_result.dart';
export 'src/yandex_login_session.dart';
export 'src/yandex_login_sdk_api.dart';
export 'src/yandex_login_strategy.dart';
export 'src/yandex_scope.dart';
export 'src/yandex_user_info.dart';
