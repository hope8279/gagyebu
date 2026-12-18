import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gagyebu/capture/android_capture.dart';
import 'package:gagyebu/capture/capture.dart';
import 'package:gagyebu/capture/filters.dart';
import 'package:gagyebu/data/store.dart';
import 'package:gagyebu/main.dart';
import 'package:gagyebu/state/ledger.dart';
import 'package:gagyebu/ui/capture_settings.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('CaptureFilters', () {
    test('기본 제외 문구: 결제 예정·카드대금 납부', () {
      final f = CaptureFilters();
      expect(f.blockedBy('[가짜카드] 12월 결제 예정 금액 987,654원'), '결제예정금액');
      expect(f.blockedBy('동네은행 출금 카드대금 50,000원 납부 완료'), '카드대금;납부');
      // 한쪽만 있으면 제외 안 함
      expect(f.blockedBy('카드대금 확인하세요 50,000원 승인'), isNull);
      expect(f.blockedBy('가짜카드(1234)승인 홍*동 12,500원 스타벅스'), isNull);
    });

    test('발신자: 숫자는 번호가 똑같을 때만, 글자는 이름·앱에 들어 있으면', () {
      final f = CaptureFilters(senders: ['1588-0000', '알뜰보험'], phrases: []);
      expect(f.blockedBy('10,000원 승인', title: '15880000'), '1588-0000');
      expect(f.blockedBy('10,000원 승인', title: '1588-00001'), isNull);
      expect(f.blockedBy('10,000원 승인', title: '010-1588-0000'), isNull);
      expect(f.blockedBy('10,000원 승인', title: '알뜰보험 고객센터'), '알뜰보험');
      expect(f.blockedBy('10,000원 승인', app: '알뜰보험 com.example.insure'), '알뜰보험');
      expect(f.blockedBy('10,000원 승인', title: '가짜카드'), isNull);
    });

    test('저장하고 다시 읽기 (지운 기본 문구는 다시 안 생겨요)', () async {
      final store = MemoryStore();
      final f = await CaptureFilters.load(store);
      f.phrases.remove('안내서');
      f.senders.add('106');
      await f.save(store);
      final g = await CaptureFilters.load(store);
      expect(g.phrases, isNot(contains('안내서')));
      expect(g.senders, ['106']);
    });
  });

  test('제외된 알림은 기록하지 않아요 (앱이 넘긴 보낸 사람 포함)', () async {
    const ch = MethodChannel('gagyebu/capture');
    final t = DateTime(2026, 12, 7, 12, 34).millisecondsSinceEpoch;
    final queue = [
      {'text': '가짜카드(1234)승인 홍*동 12,500원(일시불)12/07 12:34 스타벅스', 'time': t, 'pkg': 'sms', 'title': '1588-0000'},
      {'text': '가짜카드(1234)승인 홍*동 8,000원(일시불)12/07 12:35 동네김밥', 'time': t, 'pkg': 'sms', 'title': '가짜카드'},
      {'text': '[가짜카드] 결제예정금액 987,654원 안내', 'time': t, 'pkg': 'sms', 'title': '가짜카드'},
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
        case 'apps':
          return [
            {'pkg': 'com.example.card', 'label': '가짜카드', 'kind': 'finance', 'enabled': true},
          ];
      }
      return null;
    });

    final store = MemoryStore();
    final l = Ledger(store, clock: () => DateTime(2026, 12, 7, 20));
    await l.load();
    await l.clearAll();
    await CaptureFilters(senders: ['15880000']).save(store);
    final c = AndroidCapture(Capturer(l), supported: true);
    await c.init();

    expect(l.txns.map((x) => x.memo), ['동네김밥']);
    final apps = await c.apps();
    expect(apps.single.label, '가짜카드');
    expect(apps.single.enabled, isTrue);
  });

  testWidgets('알림 설정: 금융 앱 켜기/끄기, 제외 문구 추가', (tester) async {
    const ch = MethodChannel('gagyebu/capture');
    final set = <String, bool>{};
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(ch, (call) async {
      final a = call.arguments as Map?;
      switch (call.method) {
        case 'isEnabled':
          return true;
        case 'drain':
          return '[]';
        case 'apps':
          return [
            {'pkg': 'com.example.sms', 'label': '메시지', 'kind': 'sms', 'enabled': true},
            {'pkg': 'com.example.card', 'label': '가짜카드', 'kind': 'finance', 'enabled': true},
            {'pkg': 'com.example.newbank', 'label': '새동네', 'kind': 'other', 'enabled': false, 'missed': 2},
            if (a!['all'] == true) {'pkg': 'com.example.talk', 'label': '수다톡', 'kind': 'other', 'enabled': false},
          ];
        case 'setApp':
          set[a!['pkg'] as String] = a['on'] as bool;
      }
      return null;
    });
    final store = MemoryStore();
    final l = Ledger(store);
    await l.load();
    final c = AndroidCapture(Capturer(l), supported: true);
    await c.init();
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: l),
          ChangeNotifierProvider.value(value: c),
        ],
        child: const MaterialApp(home: CaptureSettingsScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('가짜카드'), findsOneWidget);
    // 꺼진 앱이 결제 알림을 보냈으면 알려 줘요
    expect(find.text('결제처럼 보이는 알림 2건'), findsOneWidget);
    await tester.tap(find.byKey(const Key('app-com.example.newbank')));
    await tester.pumpAndSettle();
    expect(set['com.example.newbank'], isTrue);
    expect(find.textContaining('놓쳤어요'), findsNothing);

    await tester.tap(find.byKey(const Key('app-com.example.card')));
    await tester.pumpAndSettle();
    expect(set['com.example.card'], isFalse);

    await tester.tap(find.byKey(const Key('addApp')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('pick-com.example.talk')));
    await tester.pumpAndSettle();
    expect(set['com.example.talk'], isTrue);
    expect(find.text('수다톡'), findsOneWidget);

    await tester.tap(find.text('제외 문구'));
    await tester.pumpAndSettle();
    expect(find.text('카드대금;납부'), findsOneWidget);
    await tester.tap(find.byKey(const Key('addPhrase')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('blockInput')), '포인트;적립');
    await tester.tap(find.text('저장'));
    await tester.pumpAndSettle();
    expect((await CaptureFilters.load(store)).phrases, contains('포인트;적립'));
  });

  testWidgets('놓친 결제 알림: 자산 탭에는 안 띄우고, 알림 설정에서 앱마다 무시·모두 확인', (tester) async {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    const ch = MethodChannel('gagyebu/capture');
    var missed = 3;
    final calls = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(ch, (call) async {
      final a = call.arguments as Map?;
      switch (call.method) {
        case 'isEnabled':
          return true;
        case 'drain':
          return '[]';
        case 'missed':
          return missed;
        case 'apps':
          return [
            {'pkg': 'com.example.card', 'label': '가짜카드', 'kind': 'finance', 'enabled': true},
            {'pkg': 'com.example.shop', 'label': '동네쇼핑', 'kind': 'other', 'enabled': false, 'missed': 2},
            {'pkg': 'com.example.pay', 'label': '동네페이', 'kind': 'other', 'enabled': false, 'missed': 1},
          ];
        case 'ignoreMissed':
          calls.add('ignore:${a!['pkg']}');
          missed = 1;
        case 'clearMissed':
          calls.add('clear');
          missed = 0;
      }
      return null;
    });
    final l = Ledger(MemoryStore());
    await l.load();
    final c = AndroidCapture(Capturer(l), supported: true);
    await c.init();
    await tester.pumpWidget(GagyebuApp(ledger: l, capture: c));
    await tester.pumpAndSettle();
    await tester.tap(find.text('자산'));
    await tester.pumpAndSettle();
    // 자산 탭: 놓친 알림 안내는 없어요
    expect(find.byKey(const Key('attention')), findsNothing);
    expect(find.textContaining('놓쳤어요'), findsNothing);
    // 설정 → 알림 설정
    await tester.tap(find.byKey(const Key('openSettings')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('captureSettings')));
    await tester.pumpAndSettle();
    expect(find.text('결제처럼 보이는 알림 2건'), findsOneWidget);
    await tester.tap(find.byKey(const Key('ignore-com.example.shop')));
    await tester.pumpAndSettle();
    expect(calls, ['ignore:com.example.shop']);
    expect(find.text('결제처럼 보이는 알림 2건'), findsNothing);
    expect(c.missed, 1);
    await tester.tap(find.byKey(const Key('clearMissed')));
    await tester.pumpAndSettle();
    expect(calls.last, 'clear');
    expect(find.text('결제처럼 보이는 알림 1건'), findsNothing);
    expect(c.missed, 0);
  });
}
