import 'yandex_login_result.dart';
import 'yandex_user_info.dart';

/// One sign-in and the profile loaded with its access token.
/// The plugin does not persist this object or fetch a second JWT.
class YandexLoginSession {
  const YandexLoginSession({required this.result, required this.user});

  final YandexLoginResult result;
  final YandexUserInfo user;

  String get token => result.token;
  String? get jwt => result.jwt;
  int? get expiresIn => result.expiresIn;
  DateTime? get issuedAt => result.issuedAt;
  DateTime? get expiresAt => result.expiresAt;
}
