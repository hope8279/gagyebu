import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../data/store.dart';
import 'capture.dart';

/// Android 의 결제 알림 자동 인식 (네이티브 PaymentListener 와 연결).
class AndroidCapture extends ChangeNotifier {
  AndroidCapture(this.capturer, {MethodChannel? channel, bool? supported})
    : _ch = channel ?? const MethodChannel('gagyebu/capture'),
      supported = supported ?? (!kIsWeb && defaultTargetPlatform == TargetPlatform.android);

  final Capturer capturer;
  final MethodChannel _ch;

  /// 이 기기에서 쓸 수 있는지 (Android 앱만).
  final bool supported;

  /// 알림 접근이 허용돼 있는지.
  bool enabled = false;

  /// 꺼진 앱에서 놓친 결제 알림 수 (‘알림 설정에서 켜 주세요’ 안내용).
  int missed = 0;

  /// 방금 들어온 결과 (화면에 ‘자동으로 n건 추가’ 알림용).
  void Function(List<CaptureResult>)? onResults;

  /// 앱이 꺼져 있는 동안 백그라운드에서 기록이 끝났을 때 (다시 읽기용).
  Future<void> Function()? onReload;

  bool _draining = false;

  /// 새 결제가 기록된 다음 불려요 (카드 실적 확인 등).
  Future<void> Function()? afterDrain;

  /// 이 폰에 알림을 띄워요 (카드 실적 알림).
  Future<void> notifyLocal(String title, String body) async {
    if (!supported) return;
    await _ch.invokeMethod('notify', {'title': title, 'body': body});
  }

  /// Android 13+: 알림 띄우기 허용을 물어봐요.
  Future<void> askNotifyPermission() async {
    if (!supported) return;
    try {
      await _ch.invokeMethod('askNotify');
    } catch (_) {}
  }

  Future<void> init() async {
    if (!supported) return;
    _ch.setMethodCallHandler((call) async {
      if (call.method == 'captured') await drain();
      if (call.method == 'reload') await onReload?.call();
    });
    await refresh();
  }

  /// 앱을 열거나 돌아올 때: 허용 상태 확인 + 쌓인 알림 처리.
  Future<void> refresh() async {
    if (!supported) return;
    try {
      enabled = await _ch.invokeMethod<bool>('isEnabled') ?? false;
    } catch (_) {
      enabled = false;
    }
    await refreshMissed(notify: false);
    notifyListeners();
    await drain();
  }

  Future<List<CaptureResult>> drain() async {
    if (!supported || _draining) return [];
    _draining = true;
    final results = <CaptureResult>[];
    capturer.forgetCache();
    try {
      final s = await _ch.invokeMethod<String>('drain') ?? '[]';
      for (final o in (jsonDecode(s) as List).cast<Map>()) {
        final time = DateTime.fromMillisecondsSinceEpoch((o['time'] as num).toInt());
        final app = '${o['app'] ?? ''} ${o['pkg'] ?? ''}'.trim();
        final r = await capturer.handleText(
          o['text'] as String,
          now: time,
          app: app,
          title: (o['title'] as String?) ?? '',
        );
        if (r.outcome == CaptureOutcome.added || r.outcome == CaptureOutcome.cancelled) results.add(r);
      }
    } catch (_) {
      // 다음에 다시 시도
    } finally {
      _draining = false;
    }
    if (results.isNotEmpty) {
      onResults?.call(results);
      await afterDrain?.call();
    }
    return results;
  }

  /// 설치된 앱 (금융 앱 알림 설정). [all] 이면 모든 앱.
  Future<List<CaptureApp>> apps({bool all = false}) async {
    if (!supported) return [];
    final r = await _ch.invokeMethod<List<Object?>>('apps', {'all': all}) ?? [];
    return [for (final m in r.cast<Map>()) CaptureApp.fromMap(m)];
  }

  Future<void> setApp(String pkg, bool on) async {
    await _ch.invokeMethod('setApp', {'pkg': pkg, 'on': on});
    await refreshMissed();
    if (on) await drain(); // 켠 앱의 알림이 알림창에 남아 있었으면 바로 기록돼요
  }

  /// 이 앱은 놓친 알림을 세지 않아요 (쇼핑 앱 광고처럼 결제가 아닌 알림).
  Future<void> ignoreMissed(String pkg) async {
    await _ch.invokeMethod('ignoreMissed', {'pkg': pkg});
    await refreshMissed();
  }

  /// 지금까지 센 놓친 알림을 모두 지워요.
  Future<void> clearMissed() async {
    await _ch.invokeMethod('clearMissed');
    await refreshMissed();
  }

  Future<void> refreshMissed({bool notify = true}) async {
    if (!supported) return;
    try {
      missed = await _ch.invokeMethod<int>('missed') ?? 0;
    } catch (_) {
      missed = 0;
    }
    if (notify) notifyListeners();
  }

  Future<void> openSettings() => _ch.invokeMethod('openSettings');
  Future<void> openAppInfo() => _ch.invokeMethod('openAppInfo');

  /// 앱이 꺼져 있는 동안 기록된 건수와 마지막 한 건 (읽으면 비워요).
  Future<({int count, String last})?> takeUnseen() => takeUnseenFrom(capturer.ledger.store);
}

const _unseenKey = 'capture.unseen';

/// 백그라운드에서 기록한 것을 적어 둬요 (다음에 앱을 열면 알려 주기).
Future<void> rememberUnseen(LedgerStore store, List<CaptureResult> rs) async {
  final added = rs.where((r) => r.outcome == CaptureOutcome.added).toList();
  if (added.isEmpty) return;
  final prev = await store.getSetting(_unseenKey);
  var count = 0;
  if (prev != null && prev.isNotEmpty) count = ((jsonDecode(prev) as Map)['count'] as num).toInt();
  final t = added.last.txn!;
  await store.setSetting(
    _unseenKey,
    jsonEncode({'count': count + added.length, 'last': '${t.memo.isEmpty ? t.category : t.memo} ${t.amount}'}),
  );
}

Future<({int count, String last})?> takeUnseenFrom(LedgerStore store) async {
  final s = await store.getSetting(_unseenKey);
  if (s == null || s.isEmpty) return null;
  await store.setSetting(_unseenKey, '');
  final m = jsonDecode(s) as Map;
  return (count: (m['count'] as num).toInt(), last: m['last'] as String);
}

/// 알림을 볼지 고르는 앱 하나.
class CaptureApp {
  CaptureApp({
    required this.pkg,
    required this.label,
    required this.kind,
    required this.enabled,
    this.icon,
    this.missed = 0,
  });

  factory CaptureApp.fromMap(Map m) => CaptureApp(
    pkg: m['pkg'] as String,
    label: (m['label'] as String?) ?? m['pkg'] as String,
    kind: (m['kind'] as String?) ?? 'other',
    enabled: (m['enabled'] as bool?) ?? false,
    icon: m['icon'] as Uint8List?,
    missed: (m['missed'] as int?) ?? 0,
  );

  final String pkg;
  final String label;

  /// sms(문자 앱) / finance(카드·은행·페이) / other
  final String kind;
  bool enabled;
  final Uint8List? icon;

  /// 꺼져 있는 동안 놓친 결제처럼 보이는 알림 수
  int missed;
}
