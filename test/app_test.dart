import 'package:flutter_test/flutter_test.dart';
import 'package:gagyebu/data/store.dart';
import 'package:gagyebu/main.dart';
import 'package:gagyebu/state/ledger.dart';
import 'package:gagyebu/sync/sync_service.dart';
import 'package:material_ui/material_ui.dart';

import 'fakes.dart';

void main() {
  final now = DateTime(2026, 12, 6, 9);

  Future<Ledger> pumpApp(WidgetTester tester, {bool empty = false}) async {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final l = Ledger(MemoryStore(), clock: () => now);
    await l.load();
    if (empty) await l.clearAll();
    await tester.pumpWidget(GagyebuApp(ledger: l));
    await tester.pumpAndSettle();
    return l;
  }

  testWidgets('지출을 입력하면 목록과 합계에 반영돼요', (tester) async {
    final l = await pumpApp(tester, empty: true);
    expect(find.text('+0원'), findsOneWidget);
    expect(find.textContaining('아직 내역이 없어요'), findsOneWidget);

    await tester.tap(find.byKey(const Key('add')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('amount')), '12500');
    expect(find.text('12,500'), findsOneWidget); // 쉼표 자동
    await tester.enterText(find.byKey(const Key('memo')), '점심 김밥');
    await tester.tap(find.byKey(const Key('save')));
    await tester.pumpAndSettle();

    expect(l.txns.single.amount, 12500);
    expect(find.text('점심 김밥'), findsOneWidget);
    expect(find.text('−12,500원'), findsWidgets);
  });

  testWidgets('금액 없이 저장하면 안내가 나와요', (tester) async {
    await pumpApp(tester, empty: true);
    await tester.tap(find.byKey(const Key('add')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('save')));
    await tester.pumpAndSettle();
    expect(find.text('금액을 입력해 주세요.'), findsOneWidget);
  });

  testWidgets('네 개의 탭이 모두 열려요', (tester) async {
    await pumpApp(tester);
    await tester.tap(find.text('달력'));
    await tester.pumpAndSettle();
    expect(find.text('12월 6일 일요일'), findsOneWidget);

    await tester.tap(find.text('통계'));
    await tester.pumpAndSettle();
    expect(find.text('월 예산'), findsOneWidget);

    await tester.tap(find.text('자산'));
    await tester.pumpAndSettle();
    expect(find.text('순자산'), findsOneWidget);
    expect(find.text('매월 반복'), findsOneWidget);
    expect(find.text('월세'), findsOneWidget);
  });

  testWidgets('밀어서 삭제하고 되돌리기', (tester) async {
    final l = await pumpApp(tester);
    final before = l.txns.length;
    final first = find.byType(Dismissible).first;
    await tester.drag(first, const Offset(-600, 0));
    await tester.pumpAndSettle();
    expect(l.txns.length, before - 1);
    await tester.tap(find.text('되돌리기'));
    await tester.pumpAndSettle();
    expect(l.txns.length, before);
  });

  testWidgets('가족 가계부를 만들면 초대 코드가 보여요', (tester) async {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final l = Ledger(MemoryStore(), clock: () => now);
    await l.load();
    final sync = SyncService(FakeRemote(FakeServer(), 'dad'), l, debounce: const Duration(days: 1));
    await sync.init();
    await tester.pumpWidget(GagyebuApp(ledger: l, sync: sync));
    await tester.pumpAndSettle();

    await tester.tap(find.text('자산'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('familyCard')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('displayName')), '아빠');
    await tester.tap(find.byKey(const Key('createHousehold')));
    await tester.pumpAndSettle();

    expect(find.text('ABC023'), findsOneWidget);
    expect(l.shared, isTrue);
    expect(l.hasSample, isFalse);
    sync.dispose();
  });

  testWidgets('결제 문자를 붙여 넣으면 칸이 채워져요', (tester) async {
    final l = await pumpApp(tester, empty: true);
    await tester.tap(find.byKey(const Key('add')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('fromMessage')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('pasteField')),
      '[Web발신]\nKB국민카드1234승인\n홍*동님\n45,000원 일시불\n12/06 19:02\n교촌치킨 역삼점\n누적 812,300원',
    );
    await tester.tap(find.byKey(const Key('pasteOk')));
    await tester.pumpAndSettle();
    expect(find.text('45,000'), findsOneWidget);
    expect(find.text('교촌치킨 역삼점'), findsOneWidget);
    await tester.tap(find.byKey(const Key('save')));
    await tester.pumpAndSettle();
    final t = l.txns.single;
    expect(t.category, '식비');
    expect(l.accountName(t.accountId), 'KB국민카드');
    expect(t.date, DateTime(2026, 12, 6));
  });
}
