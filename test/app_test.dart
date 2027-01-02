import 'package:flutter_test/flutter_test.dart';
import 'package:gagyebu/capture/filters.dart';
import 'package:gagyebu/data/store.dart';
import 'package:gagyebu/main.dart';
import 'package:gagyebu/models/models.dart';
import 'package:gagyebu/state/ledger.dart';
import 'package:gagyebu/sync/sync_service.dart';
import 'package:gagyebu/ui/review_screen.dart';
import 'package:gagyebu/ui/swipe_delete.dart';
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

  testWidgets('하루 수입·지출이 모두 커도 날짜 줄이 넘치지 않아요', (tester) async {
    final l = await pumpApp(tester, empty: true);
    final acc = l.accounts.first.id;
    await l.saveTxn(Txn(id: 'big1', type: TxType.income, date: now, amount: 123456789, accountId: acc));
    await l.saveTxn(Txn(id: 'big2', type: TxType.expense, date: now, amount: 98765432, accountId: acc));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('+123,456,789'), findsOneWidget);
  });

  group('밀어서 삭제', () {
    Future<(Ledger, Finder, String)> start(WidgetTester tester) async {
      final l = await pumpApp(tester);
      final row = find.byType(SwipeToDelete).first;
      return (l, row, tester.widget<SwipeToDelete>(row).id);
    }

    testWidgets('70% 이상 밀면 빨갛게 바뀌고 3초 뒤 지워져요', (tester) async {
      final (l, row, id) = await start(tester);
      final height = tester.getSize(row).height;
      await tester.drag(row, const Offset(-340, 0));
      await tester.pump();
      expect(find.byKey(Key('deleting-$id')), findsOneWidget);
      expect(tester.getSize(row).height, height); // 줄 높이는 그대로
      await tester.pump(const Duration(milliseconds: 2900));
      expect(l.txnById(id), isNotNull);
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();
      expect(l.txnById(id), isNull);
    });

    testWidgets('취소를 누르면 원래대로 돌아오고 지워지지 않아요', (tester) async {
      final (l, row, id) = await start(tester);
      await tester.drag(row, const Offset(-340, 0));
      await tester.pump();
      await tester.tap(find.byKey(Key('undelete-$id')));
      await tester.pumpAndSettle();
      expect(find.byKey(Key('deleting-$id')), findsNothing);
      await tester.pump(const Duration(seconds: 5));
      expect(l.txnById(id), isNotNull);
    });

    testWidgets('70% 보다 덜 밀거나, 짧게 빠르게 튕기거나, 비스듬히 스크롤하면 그대로', (tester) async {
      final (l, row, id) = await start(tester);
      await tester.drag(row, const Offset(-250, 0));
      await tester.pumpAndSettle();
      await tester.fling(row, const Offset(-120, 0), 4000);
      await tester.pumpAndSettle();
      await tester.fling(row, const Offset(-150, -60), 4000);
      await tester.pumpAndSettle();
      expect(find.text('3초 뒤 삭제돼요'), findsNothing);
      await tester.pump(const Duration(seconds: 5));
      expect(l.txnById(id), isNotNull);
    });

    testWidgets('기다리는 동안 다른 탭으로 가도 3초 뒤 지워져요', (tester) async {
      final (l, row, id) = await start(tester);
      await tester.drag(row, const Offset(-340, 0));
      await tester.pump();
      await tester.tap(find.text('통계'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 3));
      expect(l.txnById(id), isNull);
    });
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
    // 가족 가계부는 자산 탭 ⚙ 설정 안에
    await tester.tap(find.byKey(const Key('openSettings')));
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
    expect(find.byKey(const Key('rawMessage')), findsOneWidget); // 붙여 넣은 문자도 보여요
    await tester.ensureVisible(find.byKey(const Key('save')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('save')));
    await tester.pumpAndSettle();
    final t = l.txns.single;
    expect(t.category, '식비');
    expect(l.accountName(t.accountId), 'KB국민카드');
    expect(t.date, DateTime(2026, 12, 6));
    expect(t.raw, contains('교촌치킨'));
    expect(t.checked, isTrue); // 직접 넣은 건 확인할 필요 없어요
  });

  testWidgets('자동 기록 확인: 원문을 보며 확인·건너뛰기·삭제', (tester) async {
    final l = await pumpApp(tester, empty: true);
    final acc = l.accounts.first.id;
    Txn auto(String id, String memo, int amount) => Txn(
      id: id,
      type: TxType.expense,
      date: now,
      amount: amount,
      accountId: acc,
      memo: memo,
      raw: '하나카드 $memo $amount원 승인',
      checked: false,
    );
    await l.saveTxn(auto('a', '동네우체국', 3000));
    await l.saveTxn(auto('b', '스타벅스', 4500));
    await l.saveTxn(auto('c', '광고문자', 100));
    await tester.pumpAndSettle();

    expect(find.text('자동 기록 3건 확인하기'), findsOneWidget);
    await tester.tap(find.byKey(const Key('reviewBanner')));
    await tester.pumpAndSettle();

    // 1) 받은 알림 원문이 보이고, 확인 (3)
    expect(find.text('하나카드 동네우체국 3000원 승인', skipOffstage: false), findsOneWidget);
    expect(find.text('확인 (3)'), findsOneWidget);
    await tester.tap(find.byKey(const Key('reviewOk')));
    await tester.pumpAndSettle();
    // 2) 건너뛰기
    expect(find.text('하나카드 스타벅스 4500원 승인', skipOffstage: false), findsOneWidget);
    expect(find.text('확인 (2)'), findsOneWidget);
    await tester.tap(find.byKey(const Key('reviewSkip')));
    await tester.pumpAndSettle();
    // 3) 삭제
    await tester.tap(find.byKey(const Key('reviewDelete')));
    await tester.pumpAndSettle();

    expect(find.byType(ReviewScreen), findsNothing);
    expect(find.text('건너뛴 1건은 나중에 다시 확인할 수 있어요.'), findsOneWidget);
    expect(l.txnById('a')!.checked, isTrue);
    // 확인한 분류는 가게별로 기억해요
    expect(l.rememberedCategory(TxType.expense, '동네우체국'), l.txnById('a')!.category);
    expect(l.txnById('b')!.checked, isFalse);
    expect(l.txnById('c'), isNull);
    expect(find.text('자동 기록 1건 확인하기'), findsOneWidget);

    // 목록에서 눌러 고칠 때도 원문이 보여요
    await tester.tap(find.text('스타벅스'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('rawMessage')), findsOneWidget);
  });

  testWidgets('자산 탭: 계좌·반복은 상자로, 버전·데이터·가족은 ⚙ 설정에', (tester) async {
    await pumpApp(tester);
    await tester.tap(find.text('자산'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('accountsBox')), findsOneWidget);
    expect(find.text('매월 반복'), findsOneWidget);
    expect(find.text('CSV로 내보내기'), findsNothing);
    expect(find.byKey(const Key('attention')), findsNothing); // 확인할 게 없으면 안내도 없어요
    await tester.tap(find.byKey(const Key('openSettings')));
    await tester.pumpAndSettle();
    expect(find.text('설정'), findsOneWidget);
    expect(find.byKey(const Key('familyCard')), findsOneWidget);
    expect(find.text('CSV로 내보내기'), findsOneWidget);
    expect(find.byKey(const Key('version')), findsOneWidget);
  });

  testWidgets('받은 알림 ‘다시 읽기’로 빈 메모·분류를 채워요', (tester) async {
    final l = await pumpApp(tester, empty: true);
    await l.saveTxn(
      Txn(
        id: 'u',
        type: TxType.expense,
        date: now,
        amount: 7700,
        category: '기타',
        accountId: l.accounts.first.id,
        raw: '자동납부 요금 정상승인 안내\n[알뜰통신 요금 자동] 자동납부 요금 정상승인 안내 7,700원',
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('기타').last);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('reparse')));
    await tester.tap(find.byKey(const Key('reparse')));
    await tester.pumpAndSettle();
    expect(find.text('알뜰통신 요금'), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('save')));
    await tester.tap(find.byKey(const Key('save')));
    await tester.pumpAndSettle();
    expect(l.txnById('u')!.memo, '알뜰통신 요금');
    expect(l.txnById('u')!.category, '주거·통신');
  });

  testWidgets('‘이런 알림 기록 안 하기’로 제외하고 내역도 지워요', (tester) async {
    final l = await pumpApp(tester, empty: true);
    await l.saveTxn(
      Txn(
        id: 'ad',
        type: TxType.expense,
        date: now,
        amount: 5000,
        accountId: l.accounts.first.id,
        memo: '알뜰보험',
        raw: '알뜰보험\n[알뜰보험] 이번 달 보험료 5,000원 승인 안내',
        checked: false,
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('알뜰보험'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('blockThis')));
    await tester.tap(find.byKey(const Key('blockThis')));
    await tester.pumpAndSettle();
    // 첫 줄(보낸 사람)이 미리 채워져 있어요
    expect(tester.widget<TextField>(find.byKey(const Key('blockSender'))).controller!.text, '알뜰보험');
    await tester.enterText(find.byKey(const Key('blockPhrase')), '보험료;승인');
    await tester.tap(find.byKey(const Key('blockSave')));
    await tester.pumpAndSettle();

    expect(l.txnById('ad'), isNull);
    final f = await CaptureFilters.load(l.store);
    expect(f.senders, ['알뜰보험']);
    expect(f.phrases, contains('보험료;승인'));
  });

  testWidgets('삭제 안내(되돌리기)는 잠시 뒤 저절로 사라져요', (tester) async {
    final l = await pumpApp(tester, empty: true);
    await l.saveTxn(
      Txn(id: 'x', type: TxType.expense, date: now, amount: 3000, accountId: l.accounts.first.id, memo: '동네김밥'),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('동네김밥'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('삭제'));
    await tester.pumpAndSettle();
    expect(find.text('내역을 삭제했어요.'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.text('내역을 삭제했어요.'), findsNothing);
  });

  testWidgets('‘모두 확인’을 누르면 확인 줄이 사라져요', (tester) async {
    final l = await pumpApp(tester, empty: true);
    for (final (id, memo) in [('a', '동네김밥'), ('b', '동네상회')]) {
      await l.saveTxn(
        Txn(
          id: id,
          type: TxType.expense,
          date: now,
          amount: 5000,
          accountId: l.accounts.first.id,
          memo: memo,
          raw: '가짜카드 $memo 5,000원 승인',
          checked: false,
        ),
      );
    }
    await tester.pumpAndSettle();
    expect(find.text('자동 기록 2건 확인하기'), findsOneWidget);
    await tester.tap(find.byKey(const Key('reviewAll')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('reviewBanner')), findsNothing);
    expect(find.text('2건을 확인했어요.'), findsOneWidget);
    expect(l.txns.every((t) => t.checked), isTrue);
    expect(l.txns.length, 2); // 내역은 그대로
  });

  testWidgets('목록에 결제 시각이 보이고, 수정 화면에서 바꿀 수 있어요', (tester) async {
    final l = await pumpApp(tester, empty: true);
    await l.saveTxn(
      Txn(
        id: 't',
        type: TxType.expense,
        date: now,
        amount: 8000,
        accountId: l.accounts.first.id,
        memo: '동네김밥',
        time: '12:35',
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('12:35 · '), findsOneWidget);
    await tester.tap(find.text('동네김밥'));
    await tester.pumpAndSettle();
    expect(find.text('12:35'), findsOneWidget);
    await tester.tap(find.byKey(const Key('time')));
    await tester.pumpAndSettle();
    expect(find.byType(TimePickerDialog), findsOneWidget);
    await tester.tap(find.text('취소').last);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('save')));
    await tester.tap(find.byKey(const Key('save')));
    await tester.pumpAndSettle();
    expect(l.txnById('t')!.time, '12:35');
  });

  testWidgets('분류 추가하고 길게 눌러 지우기', (tester) async {
    addTearDown(() => customCategories.updateAll((_, v) => []));
    final l = await pumpApp(tester, empty: true);
    await tester.tap(find.byKey(const Key('add')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('addCategory')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('newCategory')), '육아');
    await tester.tap(find.byKey(const Key('addCategoryOk')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('amount')), '9000');
    await tester.tap(find.byKey(const Key('save')));
    await tester.pumpAndSettle();
    expect(l.txns.single.category, '육아');
    expect(categoriesFor(TxType.expense).map((c) => c.name), contains('육아'));

    // 같은 이름은 또 추가되지 않아요
    expect(await l.addCategory(TxType.expense, '육아'), isFalse);

    // 지워도 이미 적은 내역은 ‘육아’ 그대로
    await tester.tap(find.byKey(const Key('add')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.widgetWithText(ChoiceChip, '육아'));
    await tester.longPress(find.widgetWithText(ChoiceChip, '육아'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('removeCategoryOk')));
    await tester.pumpAndSettle();
    expect(categoriesFor(TxType.expense).map((c) => c.name), isNot(contains('육아')));
    expect(l.txns.single.category, '육아');
  });

  testWidgets('취소된 결제: 줄 그어 보이고 합계에서 빠지며, 스위치로 되돌릴 수 있어요', (tester) async {
    final l = await pumpApp(tester, empty: true);
    await l.saveTxn(
      Txn(
        id: 'x',
        type: TxType.expense,
        date: now,
        amount: 8000,
        accountId: l.accounts.first.id,
        memo: '동네김밥',
        cancelled: true,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('취소됨'), findsOneWidget);
    expect(l.monthExpense, 0);
    final memo = tester.widget<Text>(find.text('동네김밥'));
    expect(memo.style?.decoration, TextDecoration.lineThrough);

    await tester.tap(find.text('동네김밥'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('cancelled')));
    await tester.tap(find.byKey(const Key('cancelled')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('save')));
    await tester.pumpAndSettle();
    expect(l.txnById('x')!.cancelled, isFalse);
    expect(l.monthExpense, 8000);
  });

  testWidgets('부분 취소 금액을 직접 넣으면 남은 금액만 합계에', (tester) async {
    final l = await pumpApp(tester, empty: true);
    await l.saveTxn(
      Txn(id: 'y', type: TxType.expense, date: now, amount: 30000, accountId: l.accounts.first.id, memo: '동네상회'),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('동네상회'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('refund')));
    await tester.enterText(find.byKey(const Key('refund')), '10000');
    await tester.tap(find.byKey(const Key('save')));
    await tester.pumpAndSettle();
    expect(l.txnById('y')!.refunded, 10000);
    expect(l.monthExpense, 20000);
    expect(find.text('−20,000원'), findsWidgets);
    expect(find.textContaining('부분 취소 10,000원'), findsOneWidget);
  });

  testWidgets('카드 계좌에 최소 실적을 넣으면 자산 탭에 실적 막대가 보여요', (tester) async {
    final l = await pumpApp(tester, empty: true);
    final card = l.accounts.firstWhere((a) => a.group == AccountGroup.card);
    await l.saveTxn(Txn(id: 'p1', type: TxType.expense, date: now, amount: 120000, accountId: card.id));
    await tester.tap(find.text('자산').last);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text(card.name).first);
    await tester.tap(find.text(card.name).first);
    await tester.pumpAndSettle();
    // 계좌를 누르면 세부 화면, 연필을 누르면 수정
    await tester.tap(find.byKey(const Key('acctEdit')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('perfMin')), '300000');
    await tester.ensureVisible(find.text('저장'));
    await tester.tap(find.text('저장'));
    await tester.pumpAndSettle();
    expect(l.accountById(card.id)!.perfMin, 300000);
    // 세부 화면에도, 돌아가면 자산 탭에도 실적 막대
    expect(find.textContaining('실적 120,000 / 300,000원 · 180,000원 남음'), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.textContaining('실적 120,000 / 300,000원 · 180,000원 남음'), findsOneWidget);
  });

  testWidgets('어느 결제의 취소인지 모르면 위쪽에서 고를 수 있어요', (tester) async {
    final l = await pumpApp(tester, empty: true);
    expect(find.byKey(const Key('cancelAsk')), findsNothing);
    final acc = l.accounts.first.id;
    for (final (id, amount) in [('a', 20000), ('b', 30000)]) {
      await l.saveTxn(Txn(id: id, type: TxType.expense, date: now, amount: amount, accountId: acc, memo: '동네몰'));
    }
    PendingCancel ask(String id) =>
        PendingCancel(id: id, amount: 8900, merchant: '동네몰', day: DateTime(2026, 12, 6), raw: '취소 $id');
    await l.addCancel(ask('1'));
    await l.addCancel(ask('2'));
    await tester.pumpAndSettle();
    expect(find.text('동네몰 8,900원 취소 · 어느 결제인가요? (외 1건)'), findsOneWidget);
    await tester.tap(find.byKey(const Key('cancelAsk')));
    await tester.pumpAndSettle();
    expect(find.text('취소 뒤 11,100원'), findsOneWidget);
    await tester.tap(find.byKey(const Key('cancel-a')));
    await tester.pumpAndSettle();
    expect((l.txnById('a')!.net, l.txnById('b')!.net), (11100, 30000));
    // 남은 한 건은 무시
    await tester.tap(find.byKey(const Key('cancelAsk')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('cancelIgnore')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('cancelAsk')), findsNothing);
    expect((l.txnById('a')!.net, l.txnById('b')!.net), (11100, 30000));
  });

  testWidgets('통계: 그래프에 분류 이름과 %, 주간·월간·연간을 골라 봐요', (tester) async {
    final l = await pumpApp(tester, empty: true); // 오늘은 12월 6일 일요일
    final acc = l.accounts.first.id;
    Future<void> spend(String id, String cat, int amount, DateTime d) =>
        l.saveTxn(Txn(id: id, type: TxType.expense, date: d, amount: amount, accountId: acc, category: cat));
    await spend('a', '식비', 60000, DateTime(2026, 12, 2));
    await spend('b', '쇼핑', 38000, DateTime(2026, 12, 3));
    await spend('c', '교통', 2000, DateTime(2026, 12, 4)); // 2%
    await spend('d', '의료', 100000, DateTime(2026, 5, 1));
    l.goToday();
    await tester.tap(find.text('통계'));
    await tester.pumpAndSettle();
    expect(find.text('월간'), findsOneWidget);
    expect(find.text('60.0%'), findsOneWidget);
    expect(find.byKey(const Key('slice-쇼핑')), findsOneWidget);
    expect(find.byKey(const Key('slice-교통')), findsNothing); // 너무 작은 조각
    expect(find.text('월 예산'), findsOneWidget);

    Future<void> pick(String name) async {
      await tester.tap(find.byKey(const Key('statPeriod')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(name).last);
      await tester.pumpAndSettle();
    }

    await pick('연간');
    expect(find.text('2026년'), findsOneWidget);
    expect(find.text('50.0%'), findsOneWidget); // 의료 10만 / 20만
    expect(find.text('월 예산'), findsNothing);
    await pick('주간');
    expect(find.text('11월 30일 ~ 12월 6일'), findsOneWidget);
    expect(find.text('지난주 같은 기간 대비'), findsOneWidget);
    await tester.tap(find.byTooltip('이전 주'));
    await tester.pumpAndSettle();
    expect(find.text('11월 23일 ~ 29일'), findsOneWidget);
    expect(find.text('이 주의 지출 내역이 없어요.'), findsOneWidget);
    // 일일 탭은 월 단위 그대로
    await tester.tap(find.text('일일'));
    await tester.pumpAndSettle();
    expect(find.text('2026년 12월'), findsOneWidget);
  });

  testWidgets('통계: 작은 분류가 많아도 이름끼리 겹치지 않아요', (tester) async {
    final l = await pumpApp(tester, empty: true);
    final acc = l.accounts.first.id;
    final cats = categoriesFor(TxType.expense).take(10).toList();
    for (var i = 0; i < cats.length; i++) {
      await l.saveTxn(
        Txn(
          id: 't$i',
          type: TxType.expense,
          date: now,
          amount: i == 0 ? 60000 : 4500,
          accountId: acc,
          category: cats[i].name,
        ),
      );
    }
    await tester.tap(find.text('통계'));
    await tester.pumpAndSettle();
    final boxes = [
      for (final c in cats)
        if (find.byKey(Key('slice-${c.name}')).evaluate().isNotEmpty)
          tester.getRect(find.byKey(Key('slice-${c.name}'))),
    ];
    expect(boxes.length, greaterThan(6));
    for (var i = 0; i < boxes.length; i++) {
      for (var j = i + 1; j < boxes.length; j++) {
        expect(boxes[i].deflate(1).overlaps(boxes[j].deflate(1)), isFalse);
      }
    }
  });

  testWidgets('매월 반복은 새로 등록할 수 없고, 예전에 등록한 게 있을 때만 자산 탭에 보여요', (tester) async {
    final l = await pumpApp(tester, empty: true);
    await tester.tap(find.byKey(const Key('add')));
    await tester.pumpAndSettle();
    expect(find.text('매월 반복', skipOffstage: false), findsNothing);
    Navigator.of(tester.element(find.text('저장').last)).pop();
    await tester.pumpAndSettle();
    await tester.tap(find.text('자산'));
    await tester.pumpAndSettle();
    expect(find.text('매월 반복'), findsNothing);
    await l.addRecurring(
      Txn(id: 'r', type: TxType.expense, date: now, amount: 9900, accountId: l.accounts.first.id, memo: '동네구독'),
    );
    await tester.pumpAndSettle();
    expect(find.text('매월 반복'), findsOneWidget);
    await tester.drag(find.byType(ListView).last, const Offset(0, -300)); // + 버튼에 가리지 않게
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('반복 그만하기'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('확인'));
    await tester.pumpAndSettle();
    expect(find.text('매월 반복'), findsNothing);
    expect(l.txns.where((t) => t.memo == '동네구독').length, 1); // 기록된 내역은 그대로
  });

  testWidgets('자산 탭: 카드와 현금은 이번 달 쓴 금액을 보여 줘요', (tester) async {
    final l = await pumpApp(tester, empty: true);
    final card = l.accounts.firstWhere((a) => a.group == AccountGroup.card);
    await l.saveTxn(
      Txn(id: 'x', type: TxType.expense, date: DateTime(2026, 11, 30), amount: 70000, accountId: card.id),
    );
    await l.saveTxn(Txn(id: 'y', type: TxType.expense, date: now, amount: 12000, accountId: card.id));
    await tester.tap(find.text('자산'));
    await tester.pumpAndSettle();
    expect(find.text('−12,000원'), findsOneWidget);
    expect(find.text('이번 달 쓴 금액'), findsNWidgets(2)); // 카드, 현금
    await tester.tap(find.text(card.name));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('acctSpend')), findsOneWidget);
    expect(find.text('누적 −82,000'), findsOneWidget);
  });
}
