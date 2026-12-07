import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gagyebu/capture/android_capture.dart';
import 'package:gagyebu/capture/capture.dart';
import 'package:gagyebu/data/store.dart';
import 'package:gagyebu/state/ledger.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const ch = MethodChannel('gagyebu/capture');

  test('앱이 꺼져 있는 동안 쌓인 결제 알림을 기록해요', () async {
    final queue = [
      {
        'text': '신한카드(1234)승인 홍*동 12,500원(일시불)12/07 12:34 스타벅스',
        'time': DateTime(2026, 12, 7, 12, 34).millisecondsSinceEpoch,
        'pkg': 'sms',
      },
      // 같은 결제가 카드사 앱 알림으로도 옴
      {
        'text': '신한카드\n신한카드(1234)승인 홍*동 12,500원(일시불)12/07 12:34 스타벅스 누적1,000원',
        'time': DateTime(2026, 12, 7, 12, 34).millisecondsSinceEpoch,
        'pkg': 'shinhan',
      },
      {'text': '광고 아님 그냥 대화', 'time': 0, 'pkg': 'x'},
    ];
    var drained = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(ch, (call) async {
      switch (call.method) {
        case 'isEnabled':
          return true;
        case 'drain':
          if (drained) return '[]';
          drained = true;
          return jsonEncode(queue);
      }
      return null;
    });

    final l = Ledger(MemoryStore(), clock: () => DateTime(2026, 12, 7, 20));
    await l.load();
    await l.clearAll();
    final c = AndroidCapture(Capturer(l), supported: true);
    List<CaptureResult>? shown;
    c.onResults = (r) => shown = r;
    await c.init();

    expect(c.enabled, isTrue);
    expect(l.txns.length, 1);
    expect(l.txns.single.memo, '스타벅스');
    expect(shown!.length, 1);

    await c.refresh(); // 대기열이 비었으면 아무 일 없음
    expect(l.txns.length, 1);
  });
}
