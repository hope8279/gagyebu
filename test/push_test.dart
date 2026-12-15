import 'package:flutter_test/flutter_test.dart';
import 'package:gagyebu/capture/capture.dart';
import 'package:gagyebu/data/store.dart';
import 'package:gagyebu/state/ledger.dart';
import 'package:gagyebu/push/push_state.dart';
import 'package:gagyebu/sync/sync_service.dart';
import 'package:gagyebu/ui/push_card.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'fakes.dart';

void main() {
  final now = DateTime(2026, 12, 7, 20);

  Future<(Ledger, SyncService, FakeRemote, Ledger)> family() async {
    final server = FakeServer();
    final l = Ledger(MemoryStore(), clock: () => now);
    await l.load(runRecurringNow: false);
    final r = FakeRemote(server, 'dad');
    final s = SyncService(r, l, clock: () => now, debounce: const Duration(days: 1));
    await s.init();
    final l2 = Ledger(MemoryStore(), clock: () => now);
    await l2.load(runRecurringNow: false);
    final s2 = SyncService(FakeRemote(server, 'mom'), l2, clock: () => now, debounce: const Duration(days: 1));
    await s2.init();
    await s.createHousehold('우리 집', '아빠');
    await s2.joinHousehold('abc023', '엄마');
    return (l, s, r, l2);
  }

  test('자동 기록된 결제는 올린 다음 가족에게 ‘어디서 얼마’로 알려요', () async {
    final (l, s, r, _) = await family();
    final c = Capturer(l);
    await c.handleText('가짜카드(1234)승인 홍*동 8,000원(일시불)12/07 12:35 동네김밥', now: now);
    await c.handleText('가짜카드(1234)승인 홍*동 7,700원(일시불)12/07 12:40 알뜰통신 요금', now: now);
    expect(r.notified, isEmpty); // 아직 안 올렸어요
    await s.sync();
    expect(r.notified.single, [
      {'memo': '동네김밥', 'amount': 8000, 'kind': 'expense'},
      {'memo': '알뜰통신 요금', 'amount': 7700, 'kind': 'expense'},
    ]);
    await s.sync(); // 한 번만
    expect(r.notified.length, 1);
  });

  test('결제 취소도 알려요 (부분 취소면 취소된 금액)', () async {
    final (l, s, r, _) = await family();
    final c = Capturer(l);
    await c.handleText('가짜카드(1234)승인 홍*동 8,000원(일시불)12/07 12:35 동네김밥', now: now);
    await c.handleText('가짜카드(1234)승인 홍*동 30,000원(일시불)12/07 12:40 동네상회', now: now);
    await s.sync();
    await c.handleText('가짜카드(1234)승인취소 홍*동 8,000원 12/07 13:00 동네김밥', now: now);
    await c.handleText('가짜카드(1234)승인취소 홍*동 10,000원 12/07 13:05 동네상회', now: now);
    await s.sync();
    expect(r.notified.last, [
      {'memo': '동네김밥', 'amount': 8000, 'kind': 'cancel'},
      {'memo': '동네상회', 'amount': 10000, 'kind': 'cancel'},
    ]);
  });

  test('직접 입력한 내역·가족이 되기 전 기록은 알리지 않아요', () async {
    final server = FakeServer();
    final l = Ledger(MemoryStore(), clock: () => now);
    await l.load(runRecurringNow: false);
    final r = FakeRemote(server, 'dad');
    final s = SyncService(r, l, clock: () => now, debounce: const Duration(days: 1));
    await s.init();
    await Capturer(l).handleText('가짜카드(1234)승인 홍*동 8,000원(일시불)12/07 12:35 동네김밥', now: now);
    await s.createHousehold('우리 집', '아빠');
    await s.sync();
    expect(r.notified, isEmpty);
  });

  test('알림 보내기가 실패해도 동기화는 그대로, 같은 알림을 다시 보내지 않아요', () async {
    final (l, s, r, l2) = await family();
    r.failNotify = true;
    await Capturer(l).handleText('가짜카드(1234)승인 홍*동 8,000원(일시불)12/07 12:35 동네김밥', now: now);
    await s.sync();
    expect(s.lastError, isNull);
    r.failNotify = false;
    await s.sync();
    expect(r.notified, isEmpty);
  });

  testWidgets('웹앱: 가족 가계부에 들어가 있으면 결제 알림을 받을지 한 번만 물어봐요', (tester) async {
    late (Ledger, SyncService, FakeRemote, Ledger) f;
    await tester.runAsync(() async => f = await family());
    final (_, s, r, _) = f;
    late BuildContext ctx;
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: s,
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (c) {
                ctx = c;
                return const SizedBox();
              },
            ),
          ),
        ),
      ),
    );
    Future<(PushSub?, String?)> sub(String _) async => (PushSub('https://push.example/1', 'p', 'a'), null);
    Future<PushState> off() async => PushState.off;

    maybeAskPush(ctx, web: true, state: off, subscribe: sub);
    await tester.pumpAndSettle();
    expect(find.text('결제 알림을 받을까요?'), findsOneWidget);
    await tester.tap(find.byKey(const Key('pushAskOn')));
    await tester.pumpAndSettle();
    expect(r.subs['https://push.example/1'], s.household!.id);
    expect(find.text('결제 알림을 켰어요'), findsOneWidget);

    // 두 번째부터는 묻지 않아요 (나중에 자산 → 가족 가계부에서)
    maybeAskPush(ctx, web: true, state: off, subscribe: sub);
    await tester.pumpAndSettle();
    expect(find.text('결제 알림을 받을까요?'), findsNothing);
  });
}
