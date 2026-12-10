import 'dart:convert';
import 'dart:js_interop';

import 'push_state.dart';

export 'push_state.dart';

// web/index.html 의 window.gagyebuPush
@JS('gagyebuPush.state')
external JSPromise<JSString> _state();

@JS('gagyebuPush.subscribe')
external JSPromise<JSString> _subscribe(JSString key);

@JS('gagyebuPush.unsubscribe')
external JSPromise<JSString> _unsubscribe();

@JS('gagyebuPush')
external JSObject? get _helper;

Future<PushState> pushState() async {
  if (_helper == null) return PushState.unsupported;
  try {
    return switch ((await _state().toDart).toDart) {
      'needsHomeScreen' => PushState.needsHomeScreen,
      'denied' => PushState.denied,
      'on' => PushState.on,
      'off' => PushState.off,
      _ => PushState.unsupported,
    };
  } catch (_) {
    return PushState.unsupported;
  }
}

/// 꼭 버튼을 누른 바로 그때 불러야 해요 (iOS 는 그때만 권한을 물어요).
Future<(PushSub?, String?)> pushSubscribe(String vapidKey) async {
  if (_helper == null) return (null, '이 기기에서는 쓸 수 없어요.');
  try {
    final s = (await _subscribe(vapidKey.toJS).toDart).toDart;
    if (s.startsWith('error:')) return (null, s.substring(6));
    final m = jsonDecode(s) as Map;
    final keys = (m['keys'] as Map).cast<String, String>();
    return (PushSub(m['endpoint'] as String, keys['p256dh']!, keys['auth']!), null);
  } catch (e) {
    return (null, '$e');
  }
}

/// 끈 기기의 endpoint (서버에서도 지우게).
Future<String?> pushUnsubscribe() async {
  if (_helper == null) return null;
  try {
    final s = (await _unsubscribe().toDart).toDart;
    return s.isEmpty ? null : s;
  } catch (_) {
    return null;
  }
}
