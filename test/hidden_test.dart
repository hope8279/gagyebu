import 'package:flutter_test/flutter_test.dart';
import 'package:gagyebu/capture/capture.dart';
import 'package:gagyebu/capture/perf_alerts.dart';
import 'package:gagyebu/data/store.dart';
import 'package:gagyebu/main.dart';
import 'package:gagyebu/models/models.dart';
import 'package:gagyebu/state/ledger.dart';
import 'package:gagyebu/sync/sync_service.dart';
import 'package:gagyebu/ui/home.dart';
import 'package:material_ui/material_ui.dart';

import 'fakes.dart';

void main() {
  final now = DateTime(2026, 12, 7, 20);
  var tick = 0;
  DateTime clock() => now.add(Duration(seconds: ++tick));

  late FakeServer server;
  late Ledger dad, mom;
  late SyncService ds, ms;
  late FakeRemote dr;

  Future<void> family() async {
    server = FakeServer();
    dad = Ledger(MemoryStore(), clock: clock);
    await dad.load(runRecurringNow: false);
    dr = FakeRemote(server, 'dad');
    ds = SyncService(dr, dad, clock: clock, debounce: const Duration(days: 1));
    await ds.init();
    mom = Ledger(MemoryStore(), clock: clock);
    await mom.load(runRecurringNow: false);
    ms = SyncService(FakeRemote(server, 'mom'), mom, clock: clock, debounce: const Duration(days: 1));
    await ms.init();
    await ds.createHousehold('우리 집', '아빠');
    await ms.joinHousehold('abc023', '엄마');
    dr.notified.clear();
  }

  Future<void> both() async {
    await ds.sync();
    await ms.sync();
    await ds.sync();
  }

  /// 서버에 올라간 모든 내용 (글자로).
  String uploaded() => [
    for (final m in server.records.values)
      for (final (r, _) in m.values) '${r.id} ${r.data}',
  ].join('\n');

  const pay = '가짜카드(1234)승인 홍*동 80,000원(일시불)12/07 12:34 비밀꽃집';

  test('조용히 기록하기: 서버에도, 가족에게도, 알림에도 없고 내 폰에만', () async {
    await family();
    await dad.setQuiet(true);
    await Capturer(dad).handleText(pay, now: now);
    await both();
    expect((dad.txns.single.hidden, dad.monthExpense), (true, 80000));
    expect(mom.txns, isEmpty);
    expect(dr.notified, isEmpty);
    expect(uploaded(), isNot(contains('비밀꽃집')));
    expect(uploaded(), isNot(contains(dad.txns.single.id)));
    // 고쳐도, 취소돼도, 지워도 새지 않아요
    await dad.saveTxn(dad.txns.single.copyWith(memo: '비밀꽃집 장미'));
    await Capturer(dad).handleText('가짜카드(1234)승인취소 홍*동 80,000원 12/07 13:00 비밀꽃집', now: now);
    await both();
    expect(dad.txns.single.cancelled, isTrue);
    expect(dr.notified, isEmpty);
    await dad.deleteTxn(dad.txns.single.id);
    await both();
    expect(uploaded(), isNot(contains('비밀꽃집')));
    // 끄면 평소처럼
    await dad.setQuiet(false);
    await Capturer(dad).handleText('가짜카드(1234)승인 홍*동 8,000원(일시불)12/07 14:00 동네김밥', now: now);
    await both();
    expect(mom.txns.single.memo, '동네김밥');
    expect(dr.notified.single, [
      {'memo': '동네김밥', 'amount': 8000, 'kind': 'expense'},
    ]);
  });

  test('이미 공유된 내역을 숨기면 가족 쪽에서 사라지고 내 폰에는 남아요. 끄면 다시 보여요', () async {
    await family();
    await Capturer(dad).handleText(pay, now: now);
    await both();
    expect(mom.txns.single.memo, '비밀꽃집');
    await dad.saveTxn(dad.txns.single.copyWith(hidden: true));
    await both();
    await both();
    expect(mom.txns, isEmpty);
    expect((dad.txns.single.memo, dad.txns.single.hidden), ('비밀꽃집', true));
    expect(uploaded(), isNot(contains('비밀꽃집')));
    await dad.saveTxn(dad.txns.single.copyWith(hidden: false));
    await both();
    expect(mom.txns.single.memo, '비밀꽃집');
    expect(dr.notified.length, 1); // 처음 한 번뿐
  });

  test('가족이 동시에 고쳐도 숨긴 내역은 다시 내려가요', () async {
    await family();
    await Capturer(dad).handleText(pay, now: now);
    await both();
    await dad.saveTxn(dad.txns.single.copyWith(hidden: true));
    await mom.saveTxn(mom.txns.single.copyWith(category: '쇼핑')); // 더 늦게 고침
    await both();
    await both();
    expect(mom.txns, isEmpty);
    expect(dad.txns.single.hidden, isTrue);
  });

  test('올리기 전에 숨기면 알림도 안 가요', () async {
    await family();
    await Capturer(dad).handleText(pay, now: now);
    await dad.saveTxn(dad.txns.single.copyWith(hidden: true));
    await both();
    expect(dr.notified, isEmpty);
    expect(mom.txns, isEmpty);
    expect(uploaded(), isNot(contains('비밀꽃집')));
  });

  test('새 가족 가계부를 만들 때 숨긴 내역은 올리지 않아요. 앱을 다시 켜도 숨김은 그대로', () async {
    await family();
    await dad.setQuiet(true);
    await Capturer(dad).handleText(pay, now: now);
    expect([
      for (final (k, id) in dad.allKeys())
        if (k == 'txn') id,
    ], isEmpty);
    final again = Ledger(dad.store, clock: clock);
    await again.load(runRecurringNow: false);
    expect((again.quiet, again.txns.single.hidden), (true, true));
  });

  test('카드 실적 알림: 가족에게는 숨긴 금액을 빼고 계산해요', () async {
    await family();
    final a = dad.newAccount('실적카드', AccountGroup.card, 0).copyWith(perfMin: 100000);
    await dad.saveAccount(a);
    Future<void> spend(String id, int n, bool hidden) =>
        dad.saveTxn(Txn(id: id, type: TxType.expense, date: now, amount: n, accountId: a.id, hidden: hidden));
    await spend('a', 60000, false);
    await spend('b', 50000, true);
    final shown = <String>[];
    await runPerfCheck(dad, local: (t, b) async => shown.add(b));
    expect(shown.single, contains('110,000원')); // 내 폰: 달성
    await ds.flushNotifications();
    expect(dr.notified, isEmpty); // 가족: 아직 6만 원이라 달성 아님
    await spend('c', 45000, false);
    await runPerfCheck(dad, local: (t, b) async => shown.add(b));
    expect(shown.length, 1); // 내 폰에는 다시 안 떠요
    await ds.flushNotifications();
    expect('${dr.notified.single}', contains('105,000원'));
  });

  testWidgets('입력 화면에서 나만 보기, 설정에서 조용히 기록하기', (tester) async {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await family();
    final acc = dad.accounts.first.id;
    await dad.saveTxn(
      Txn(id: 'mine', type: TxType.expense, date: now, amount: 5000, accountId: acc, memo: '비밀꽃집', author: '아빠'),
    );
    await dad.saveTxn(
      Txn(id: 'hers', type: TxType.expense, date: now, amount: 6000, accountId: acc, memo: '엄마장보기', author: '엄마'),
    );
    await tester.pumpWidget(GagyebuApp(ledger: dad, sync: ds));
    await tester.pumpAndSettle();
    // 가족이 적은 내역은 숨길 수 없어요
    await tester.tap(find.text('엄마장보기'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('hidden')), findsNothing);
    Navigator.of(tester.element(find.byKey(const Key('cancelled')))).pop();
    await tester.pumpAndSettle();
    await tester.tap(find.text('비밀꽃집'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('hidden')));
    await tester.tap(find.byKey(const Key('hidden')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('저장').last);
    await tester.tap(find.text('저장').last);
    await tester.pumpAndSettle();
    expect(dad.txnById('mine')!.hidden, isTrue);
    expect(dad.catMemory.keys.where((k) => k.contains('비밀꽃집')), isEmpty);
    expect(find.descendant(of: find.byType(TxnTile), matching: find.byIcon(Icons.lock_outline)), findsOneWidget);
    // 조용히 기록하기
    expect(find.byKey(const Key('quietBanner')), findsNothing);
    await tester.tap(find.text('자산'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('openSettings')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('quiet')));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('quietBanner')), findsOneWidget);
    await tester.tap(find.byKey(const Key('quietOff')));
    await tester.pumpAndSettle();
    expect((dad.quiet, find.byKey(const Key('quietBanner')).evaluate().isEmpty), (false, true));
    await tester.pumpWidget(const SizedBox());
    ds.dispose();
    ms.dispose();
  });

  testWidgets('웹앱에는 나만 보기·조용히 기록하기가 없어요', (tester) async {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    Ledger.canHide = false;
    addTearDown(() => Ledger.canHide = true);
    await family();
    await dad.saveTxn(
      Txn(
        id: 'mine',
        type: TxType.expense,
        date: now,
        amount: 5000,
        accountId: dad.accounts.first.id,
        memo: '동네꽃집',
        author: '아빠',
      ),
    );
    await tester.pumpWidget(GagyebuApp(ledger: dad, sync: ds));
    await tester.pumpAndSettle();
    await tester.tap(find.text('동네꽃집'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('hidden')), findsNothing);
    Navigator.of(tester.element(find.byKey(const Key('cancelled')))).pop();
    await tester.pumpAndSettle();
    await tester.tap(find.text('자산'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('openSettings')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('familyCard')), findsOneWidget);
    expect(find.byKey(const Key('quiet')), findsNothing);
    await tester.pumpWidget(const SizedBox());
    ds.dispose();
    ms.dispose();
  });
}
