import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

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

  /// 방금 들어온 결과 (화면에 ‘자동으로 n건 추가’ 알림용).
  void Function(List<CaptureResult>)? onResults;

  bool _draining = false;

  Future<void> init() async {
    if (!supported) return;
    _ch.setMethodCallHandler((call) async {
      if (call.method == 'captured') await drain();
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
    notifyListeners();
    await drain();
  }

  Future<List<CaptureResult>> drain() async {
    if (!supported || _draining) return [];
    _draining = true;
    final results = <CaptureResult>[];
    try {
      final s = await _ch.invokeMethod<String>('drain') ?? '[]';
      for (final o in (jsonDecode(s) as List).cast<Map>()) {
        final time = DateTime.fromMillisecondsSinceEpoch((o['time'] as num).toInt());
        final r = await capturer.handleText(o['text'] as String, now: time);
        if (r.outcome == CaptureOutcome.added || r.outcome == CaptureOutcome.cancelled) results.add(r);
      }
    } catch (_) {
      // 다음에 다시 시도
    } finally {
      _draining = false;
    }
    if (results.isNotEmpty) onResults?.call(results);
    return results;
  }

  Future<void> openSettings() => _ch.invokeMethod('openSettings');
  Future<void> openAppInfo() => _ch.invokeMethod('openAppInfo');
}
