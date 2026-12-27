import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import 'src/yandex_login_configuration.dart';
import 'src/yandex_login_result.dart';
import 'src/yandex_login_strategy.dart';
import 'yandex_login_sdk_method_channel.dart';

// Separate capabilities keep existing platform implementations compatible.
abstract interface class YandexConfigurationProvider {
  Future<YandexLoginConfiguration> checkConfiguration({
    required String clientId,
    required YandexLoginStrategy strategy,
  });
}

abstract interface class YandexLoginRecovery {
  /// Returns null if the result has no recoverable native session.
  Future<YandexLoginResult?> retryRejectedLogin({
    required YandexLoginResult rejected,
    required String clientId,
    required YandexLoginStrategy strategy,
  });
}

abstract class YandexLoginSdkPlatform extends PlatformInterface {
  YandexLoginSdkPlatform() : super(token: _token);

  static final Object _token = Object();

  static YandexLoginSdkPlatform _instance = MethodChannelYandexLoginSdk();

  static YandexLoginSdkPlatform get instance => _instance;

  static set instance(YandexLoginSdkPlatform instance) {
    PlatformInterface.verifyToken(instance, _token);
    _instance = instance;
  }

  Future<YandexLoginResult> signIn({
    required String clientId,
    YandexLoginStrategy strategy = YandexLoginStrategy.auto,
  }) {
    throw UnimplementedError('signIn() has not been implemented.');
  }

  Future<void> signOut() {
    throw UnimplementedError('signOut() has not been implemented.');
  }
}
