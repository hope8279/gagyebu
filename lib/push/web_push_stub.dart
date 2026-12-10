import 'push_state.dart';

export 'push_state.dart';

Future<PushState> pushState() async => PushState.unsupported;

/// 돌려주는 값: (endpoint, p256dh, auth) 또는 실패 사유.
Future<(PushSub?, String?)> pushSubscribe(String vapidKey) async => (null, '이 기기에서는 쓸 수 없어요.');

Future<String?> pushUnsubscribe() async => null;
