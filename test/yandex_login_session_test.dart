import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:yandex_login_sdk/yandex_login_sdk.dart';
import 'package:yandex_login_sdk/yandex_login_sdk_method_channel.dart';
import 'package:yandex_login_sdk/yandex_login_sdk_platform_interface.dart';

class _LegacyPlatform extends YandexLoginSdkPlatform {
  @override
  Future<YandexLoginResult> signIn({
    required String clientId,
    YandexLoginStrategy strategy = YandexLoginStrategy.auto,
  }) async =>
      const YandexLoginResult(token: 'old');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('yandex_login_sdk');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final original = YandexLoginSdkPlatform.instance;
  late List<MethodCall> calls;
  const profile = '{"id":"42","login":"alice","client_id":"client"}';
  const rejected = {'token': 'old', 'recoveryId': 'id-1'};
  setUp(() {
    calls = [];
    YandexLoginSdkPlatform.instance = MethodChannelYandexLoginSdk();
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (calls.length == 1) return rejected;
      return {'token': 'fresh', 'jwt': 'jwt', 'expiresIn': 60};
    });
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    YandexLoginSdkPlatform.instance = original;
  });

  Future<YandexLoginSession> login(http.Client client) =>
      YandexLoginSdk.signInWithProfile(
        clientId: 'client',
        strategy: YandexLoginStrategy.webOnly,
        retryOnInvalidToken: true,
        httpClient: client,
        timeout: const Duration(seconds: 1),
      );

  test(
      'one request returns the profile and original token, without a JWT request',
      () async {
    var requests = 0;
    final session = await login(MockClient((request) async {
      requests++;
      expect(request.url.queryParameters, {'format': 'json'});
      expect(request.headers['Authorization'], 'OAuth old');
      return http.Response(profile, 200);
    }));
    expect(session.user.id, '42');
    expect(session.user.login, 'alice');
    expect(session.token, 'old');
    expect(session.jwt, isNull);
    expect(session.expiresAt, isNull);
    expect(session.toString(), isNot(contains('alice')));
    expect(requests, 1);
    expect(calls, hasLength(1));
  });

  test(
      '401 retries once with the same client and strategy, only using the new profile',
      () async {
    final headers = <String?>[];
    final session = await login(MockClient((req) async {
      headers.add(req.headers['Authorization']);
      if (headers.length == 1) return http.Response('', 401);
      return http.Response(profile, 200);
    }));
    expect(headers, ['OAuth old', 'OAuth fresh']);
    expect(calls.map((c) => c.method), ['signIn', 'signIn']);
    expect(calls.last.arguments, {
      'clientId': 'client',
      'strategy': 'webOnly',
      'nativeLogging': false,
      'retryId': 'id-1',
    });
    expect(session.token, 'fresh');
    expect(session.jwt, 'jwt');
    expect(session.expiresIn, 60);
    expect(
        session.expiresAt, session.issuedAt!.add(const Duration(minutes: 1)));
    expect(session.user.id, '42');
  });

  final denied = MockClient((_) async => http.Response('', 401));
  test('invalid profiles and server failures never clear the cache', () async {
    for (final response in [
      http.Response('{}', 200),
      http.Response('{"id":"42","client_id":"another"}', 200),
      http.Response('', 503),
    ]) {
      calls.clear();
      await expectLater(
        login(MockClient((_) async => response)),
        throwsA(isA<YandexAuthException>().having((e) => e.code, 'code',
            response.statusCode == 200 ? 'BAD_RESPONSE' : 'HTTP_503')),
      );
      expect(calls, hasLength(1));
    }
  });

  test('recovery is opt-in and a second 401 stops the retry', () async {
    await expectLater(
        YandexLoginSdk.signInWithProfile(
          clientId: 'client',
          httpClient: denied,
        ),
        throwsA(isA<YandexAuthInvalidTokenException>()));
    expect(calls, hasLength(1));
    calls.clear();
    await expectLater(
        login(denied), throwsA(isA<YandexAuthInvalidTokenException>()));
    expect(calls, hasLength(2));
  });

  for (final code in ['CANCELLED', 'UNAUTHORIZED']) {
    test('retry propagates $code without a third attempt', () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        if (calls.length == 1) return rejected;
        throw PlatformException(code: code);
      });
      await expectLater(
          login(denied),
          throwsA(code == 'CANCELLED'
              ? isA<YandexAuthCancelledException>()
              : isA<YandexAuthInvalidTokenException>()));
      expect(calls, hasLength(2));
    });
  }

  test('no retry UI on platforms without native recovery', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return {'token': 'old'};
    });
    await expectLater(
        login(denied), throwsA(isA<YandexAuthInvalidTokenException>()));
    expect(calls, hasLength(1));
    YandexLoginSdkPlatform.instance = _LegacyPlatform();
    await expectLater(
        login(denied), throwsA(isA<YandexAuthInvalidTokenException>()));
    await expectLater(YandexLoginSdk.checkConfiguration(clientId: 'client'),
        throwsA(isA<YandexAuthUnsupportedException>()));
  });

  test('transport and timeout exceptions stay typed without reauthorization',
      () async {
    await expectLater(
        login(MockClient((_) async => throw TimeoutException('expired'))),
        throwsA(isA<YandexAuthTimeoutException>()));
    expect(calls, hasLength(1));
    calls.clear();
    await expectLater(
        login(MockClient((_) async => throw http.ClientException('offline'))),
        throwsA(isA<YandexAuthConnectionException>()));
    expect(calls, hasLength(1));
  });

  test(
      'checkConfiguration sends only the settings, passes through platform diagnostics',
      () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return {
        'platform': 'android',
        'sdkVersion': '3.3.0',
        'errors': [],
        'warnings': ['CLIENT_ID_MISMATCH'],
      };
    });
    final report = await YandexLoginSdk.checkConfiguration(
        clientId: 'client', strategy: YandexLoginStrategy.webOnly);
    expect(calls.single.method, 'checkConfiguration');
    expect(
        calls.single.arguments, {'clientId': 'client', 'strategy': 'webOnly'});
    expect(report.platform, 'android');
    expect(report.sdkVersion, '3.3.0');
    expect(report.isValid, isTrue);
    expect(report.warnings, ['CLIENT_ID_MISMATCH']);
    expect(() => report.errors.add('other'), throwsUnsupportedError);
    for (final id in [
      '',
      ' ',
      'REPLACE_WITH_YOUR_CLIENT_ID',
      '00000000000000000000000000000000'
    ]) {
      final bad = await YandexLoginSdk.checkConfiguration(clientId: id);
      expect(bad.errors, contains('INVALID_CLIENT_ID'));
      expect(bad.isValid, isFalse);
    }
  });

  test('diagnostics map missing, invalid and failed platform responses',
      () async {
    Future<YandexLoginConfiguration> check() =>
        YandexLoginSdk.checkConfiguration(clientId: 'client');
    messenger.setMockMethodCallHandler(channel, null);
    await expectLater(check(), throwsA(isA<YandexAuthUnsupportedException>()));
    messenger.setMockMethodCallHandler(channel, (_) async => {});
    await expectLater(
        check(),
        throwsA(isA<YandexAuthException>()
            .having((e) => e.code, 'code', 'BAD_RESPONSE')));
    messenger.setMockMethodCallHandler(
        channel,
        (_) async => throw PlatformException(code: 'SDK_ERROR', details: {
              'configurationErrors': ['MISSING_URL_SCHEME']
            }));
    await expectLater(
        check(), throwsA(isA<YandexAuthConfigurationException>()));
    await expectLater(
        YandexLoginSdk.signIn(clientId: 'client'),
        throwsA(isA<YandexAuthConfigurationException>()
            .having((e) => e.code, 'code', 'SDK_ERROR')));
  });
}
