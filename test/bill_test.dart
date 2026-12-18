import 'package:flutter_test/flutter_test.dart';
import 'package:gagyebu/capture/capture.dart';
import 'package:gagyebu/capture/perf_alerts.dart';
import 'package:gagyebu/data/store.dart';
import 'package:gagyebu/main.dart';
import 'package:gagyebu/models/models.dart';
import 'package:gagyebu/state/ledger.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  var today = DateTime(2027, 1, 5);

  Future<(Ledger, Account)> setup({int payDay = 14, int billStart = 1}) async {
    final l = Ledger(MemoryStore(), clock: () => today);
    await l.load(runRecurringNow: false);
    await l.clearAll();
    final a = l.newAccount('가짜카드', AccountGroup.card, 0).copyWith(payDay: payDay, billStart: billStart);
    await l.saveAccount(a);
    return (l, a);
  }

  Future<void> spend(Ledger l, String acc, int amount, DateTime d, {bool cancelled = false, int refunded = 0}) =>
      l.saveTxn(
        Txn(
          id: l.newId(),
          type: TxType.expense,
          date: d,
          amount: amount,
          accountId: acc,
          cancelled: cancelled,
          refunded: refunded,
        ),
      );

  test('이용 기간: 결제일 열흘 전까지 끝난 가장 최근 기간', () {
    // 14일 결제·1일 시작 → 전월 1일~말일
    expect(Ledger.billPeriod(1, DateTime(2027, 1, 14)), (DateTime(2026, 12, 1), DateTime(2026, 12, 31)));
    // 1일 결제·18일 시작 → 전전월 18일~전월 17일
    expect(Ledger.billPeriod(18, DateTime(2027, 2, 1)), (DateTime(2026, 12, 18), DateTime(2027, 1, 17)));
    // 25일 결제·12일 시작 → 전월 12일~이번 달 11일
    expect(Ledger.billPeriod(12, DateTime(2027, 1, 25)), (DateTime(2026, 12, 12), DateTime(2027, 1, 11)));
  });

  test('다음 결제일: 오늘이 결제일이면 오늘, 지났으면 다음 달', () {
    expect(Ledger.nextPayDate(14, DateTime(2027, 1, 5)), DateTime(2027, 1, 14));
    expect(Ledger.nextPayDate(14, DateTime(2027, 1, 14)), DateTime(2027, 1, 14));
    expect(Ledger.nextPayDate(14, DateTime(2027, 1, 15)), DateTime(2027, 2, 14));
    expect(Ledger.nextPayDate(14, DateTime(2026, 12, 20)), DateTime(2027, 1, 14));
  });

  test('결제 예정 금액: 이용 기간의 그 카드 지출만, 취소는 빼고 부분 취소는 남은 금액만', () async {
    today = DateTime(2027, 1, 5);
    final (l, a) = await setup();
    final other = l.newAccount('다른카드', AccountGroup.card, 0);
    await l.saveAccount(other);
    await spend(l, a.id, 100000, DateTime(2026, 12, 1));
    await spend(l, a.id, 50000, DateTime(2026, 12, 31));
    await spend(l, a.id, 30000, DateTime(2026, 12, 10), cancelled: true);
    await spend(l, a.id, 20000, DateTime(2026, 12, 10), refunded: 5000);
    await spend(l, a.id, 70000, DateTime(2026, 11, 30)); // 지난 기간
    await spend(l, a.id, 9000, DateTime(2027, 1, 2)); // 다음 기간
    await spend(l, other.id, 40000, DateTime(2026, 12, 5)); // 다른 카드
    final b = l.billOf(l.accountById(a.id)!);
    expect(b.payDate, DateTime(2027, 1, 14));
    expect(b.amount, 165000);
    expect(b.inProgress, isFalse);
    expect(l.cardBills.length, 1); // 결제일을 안 정한 카드는 없어요
  });

  test('이용 기간이 안 끝났으면 ‘지금까지 사용분’', () async {
    today = DateTime(2027, 1, 20); // 다음 결제 2/14 = 1월 사용분, 아직 진행 중
    final (l, a) = await setup();
    await spend(l, a.id, 12000, DateTime(2027, 1, 3));
    final b = l.cardBills.single;
    expect(b.payDate, DateTime(2027, 2, 14));
    expect((b.start, b.end), (DateTime(2027, 1, 1), DateTime(2027, 1, 31)));
    expect(b.inProgress, isTrue);
    expect(b.amount, 12000);
  });

  test('계좌 흐름: 내역마다 그 뒤 잔액 (이체 들어오고 나감, 취소는 0)', () async {
    today = DateTime(2027, 1, 5);
    final l = Ledger(MemoryStore(), clock: () => today);
    await l.load(runRecurringNow: false);
    await l.clearAll();
    final bank = l.newAccount('가짜통장', AccountGroup.bank, 100000);
    final card = l.newAccount('가짜카드', AccountGroup.card, 0);
    await l.saveAccount(bank);
    await l.saveAccount(card);
    await l.saveTxn(Txn(id: 'i', type: TxType.income, date: DateTime(2027, 1, 1), amount: 50000, accountId: bank.id));
    await spend(l, bank.id, 30000, DateTime(2027, 1, 2));
    await spend(l, bank.id, 9999, DateTime(2027, 1, 2), cancelled: true);
    await l.saveTxn(
      Txn(
        id: 't',
        type: TxType.transfer,
        date: DateTime(2027, 1, 3),
        amount: 20000,
        accountId: bank.id,
        toAccountId: card.id,
      ),
    );
    final h = l.accountHistory(bank.id);
    expect([for (final e in h) e.balance], [150000, 120000, 120000, 100000]);
    expect(h.last.balance, l.balances()[bank.id]);
    expect(l.accountHistory(card.id).single.delta, 20000);
  });

  test('결제일 3일 전부터 한 번 알려요 (이 폰 + 가족)', () async {
    today = DateTime(2027, 1, 10); // 결제일 4일 전
    final (l, a) = await setup();
    await spend(l, a.id, 123000, DateTime(2026, 12, 15));
    expect(perfAlerts(l).where((x) => x.key.startsWith('bill:')), isEmpty);
    today = DateTime(2027, 1, 11); // 3일 전
    await l.store.setSetting('sync.household', 'h1');
    final shown = <String>[];
    expect(await runPerfCheck(l, local: (t, b) async => shown.add('$t|$b')), 1);
    expect(shown.single, '카드 결제 예정|가짜카드 1월 14일 결제 예정 123,000원 (12/1~12/31 사용분)');
    final q = await readPushQueue(l);
    expect(q.single['title'], '카드 결제 예정');
    today = DateTime(2027, 1, 12);
    expect(await runPerfCheck(l, local: (t, b) async => shown.add(b)), 0); // 다시 안 알려요
  });

  testWidgets('자산 탭: 다음 결제 예정 → 누르면 계좌 세부 화면 (월별·그래프)', (tester) async {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    today = DateTime(2027, 1, 5);
    final (l, a) = await setup();
    await spend(l, a.id, 45000, DateTime(2026, 12, 20));
    await spend(l, a.id, 5000, DateTime(2027, 1, 2));
    await tester.pumpWidget(GagyebuApp(ledger: l));
    await tester.pumpAndSettle();
    await tester.tap(find.text('자산').last);
    await tester.pumpAndSettle();
    expect(find.text('다음 카드 결제 예정'), findsOneWidget);
    expect(find.text('45,000원'), findsOneWidget);
    expect(find.text('1월 14일 결제'), findsOneWidget);
    await tester.tap(find.byKey(Key('bill-${a.id}')));
    await tester.pumpAndSettle();
    // 세부 화면: 이번 달 내역과 잔액, 결제 예정 줄
    expect(find.byKey(const Key('acctBill')), findsOneWidget);
    expect(find.text('2027년 1월'), findsOneWidget);
    expect(find.text('잔액 −50,000'), findsOneWidget); // 12월 45,000 + 1월 5,000
    // 지난달로 가면 12월 내역
    await tester.tap(find.byTooltip('이전'));
    await tester.pumpAndSettle();
    expect(find.text('잔액 −45,000'), findsOneWidget);
    // 월별
    await tester.tap(find.text('월별'));
    await tester.pumpAndSettle();
    expect(find.text('2026년'), findsOneWidget);
    expect(find.text('12월'), findsOneWidget);
    // 그래프
    await tester.tap(find.byKey(const Key('acctChart')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('balanceChart')), findsOneWidget);
    expect(find.byKey(const Key('flowChart')), findsOneWidget);
  });

  testWidgets('카드 수정: 결제일·이용 기간 시작일을 고르면 다음 결제 사용분을 미리 보여 줘요', (tester) async {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    today = DateTime(2027, 1, 5);
    final (l, a) = await setup(payDay: 0);
    await tester.pumpWidget(GagyebuApp(ledger: l));
    await tester.pumpAndSettle();
    await tester.tap(find.text('자산').last);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('가짜카드').first);
    await tester.tap(find.text('가짜카드').first);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('acctEdit')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('payDay')));
    await tester.tap(find.byKey(const Key('payDay')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('매월 14일').last);
    await tester.pumpAndSettle();
    expect(find.textContaining('다음 결제 1월 14일 → 12/1~12/31 사용분'), findsOneWidget);
    await tester.ensureVisible(find.text('저장'));
    await tester.tap(find.text('저장'));
    await tester.pumpAndSettle();
    expect(l.accountById(a.id)!.payDay, 14);
    expect(l.accountById(a.id)!.billStart, 1);
  });

  test('결제일 설정은 계좌와 함께 저장·동기화돼요', () {
    final a = Account(id: 'x', name: '가짜카드', group: AccountGroup.card, payDay: 14, billStart: 18);
    final b = Account.fromMap(a.toMap());
    expect((b.payDay, b.billStart), (14, 18));
    final old = Account.fromMap({'id': 'y', 'name': '옛 카드', 'grp': AccountGroup.card.index, 'initial': 0});
    expect((old.payDay, old.billStart, old.hasBill), (0, 1, false));
  });
}
