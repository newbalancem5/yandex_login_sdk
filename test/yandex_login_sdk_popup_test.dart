@TestOn('browser')
library;

import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter_test/flutter_test.dart';
import 'package:web/web.dart' as web;
import 'package:yandex_login_sdk/yandex_login_sdk.dart';
import 'package:yandex_login_sdk/yandex_login_sdk_web.dart';

void main() {
  test('diagnostics check the effective callback without opening a popup',
      () async {
    final platform = YandexLoginSdkWeb();
    addTearDown(() => YandexLoginSdkWeb.redirectUriOverride = null);
    Future<YandexLoginConfiguration> check() => platform.checkConfiguration(
        clientId: 'client', strategy: YandexLoginStrategy.auto);
    expect((await check()).isValid, isTrue);
    YandexLoginSdkWeb.redirectUriOverride =
        '${web.window.location.origin}/app/callback.html';
    expect((await check()).errors, isEmpty);
    YandexLoginSdkWeb.redirectUriOverride = 'http://example.org/callback.html';
    expect((await check()).errors,
        ['REDIRECT_ORIGIN_MISMATCH', 'INSECURE_REDIRECT_URI']);
    YandexLoginSdkWeb.redirectUriOverride = '/missing-origin';
    expect((await check()).errors, ['INVALID_REDIRECT_URI']);
  });

  test('a blocked popup raises a typed error and releases the login', () async {
    final platform = YandexLoginSdkWeb();
    final original = web.window.getProperty<JSFunction>('open'.toJS);
    addTearDown(() => web.window.setProperty('open'.toJS, original));
    web.window.setProperty(
        'open'.toJS,
        ((JSString url, JSString name, JSString options) => null as JSObject?)
            .toJS);
    for (var i = 0; i < 2; i++) {
      await expectLater(
          platform.signIn(clientId: 'client'),
          throwsA(isA<YandexAuthPopupBlockedException>()
              .having((e) => e.code, 'code', 'POPUP_BLOCKED')));
    }
  });

  test('only the popup at our origin can cancel an active login', () async {
    // Use a local iframe as the popup so no request leaves the test page.
    final frame = web.HTMLIFrameElement();
    web.document.body!.append(frame);
    final popup = frame.contentWindow!;
    final original = web.window.getProperty<JSFunction>('open'.toJS);
    addTearDown(() {
      web.window.setProperty('open'.toJS, original);
      frame.remove();
    });
    late String state;
    web.window.setProperty(
        'open'.toJS,
        ((JSString url, JSString name, JSString options) {
          state = Uri.parse(url.toDart).queryParameters['state']!;
          return popup;
        }).toJS);
    final login = YandexLoginSdkWeb().signIn(clientId: 'test');
    final origin = web.window.location.origin;
    void send(web.Window source, String site, String error) {
      web.window.dispatchEvent(web.MessageEvent(
          'message',
          web.MessageEventInit(
            origin: site,
            source: source,
            data: 'yandex_login_sdk:?error=$error&state=$state'.toJS,
          )));
    }

    send(web.window, origin, 'wrong_window');
    send(popup, 'https://other.invalid', 'wrong_origin');
    send(popup, origin, 'access_denied');
    await expectLater(login, throwsA(isA<YandexAuthCancelledException>()));
  });
}
