import 'package:flutter_test/flutter_test.dart';
import 'package:gagyebu/capture/capture.dart';
import 'package:gagyebu/capture/perf_alerts.dart';
import 'package:gagyebu/data/store.dart';
import 'package:gagyebu/models/models.dart';
import 'package:gagyebu/state/ledger.dart';

void main() {
  var today = DateTime(2026, 12, 20);

  Future<(Ledger, Account)> setup({int min = 300000, int cap = 0, int start = 1}) async {
    final l = Ledger(MemoryStore(), clock: () => today);
    await l.load(runRecurringNow: false);
    await l.clearAll();
    final a = l.newAccount('가짜카드', AccountGroup.card, 0).copyWith(perfMin: min, perfCap: cap, perfStart: start);
    await l.saveAccount(a);
    return (l, a);
  }

  Future<void> spend(Ledger l, Account a, int amount, DateTime d, {bool cancelled = false, int refunded = 0}) =>
      l.saveTxn(
        Txn(
          id: l.newId(),
          type: TxType.expense,
          date: d,
          amount: amount,
          accountId: a.id,
          cancelled: cancelled,
          refunded: refunded,
        ),
      );

  test('실적 기간: 1일 시작이면 그 달, 14일 시작이면 14일~다음 달 13일', () {
    expect(Ledger.perfPeriod(1, DateTime(2026, 12, 20)), (DateTime(2026, 12, 1), DateTime(2026, 12, 31)));
    expect(Ledger.perfPeriod(14, DateTime(2026, 12, 20)), (DateTime(2026, 12, 14), DateTime(2027, 1, 13)));
    expect(Ledger.perfPeriod(14, DateTime(2026, 12, 5)), (DateTime(2026, 11, 14), DateTime(2026, 12, 13)));
  });

  test('실적 합계: 기간 안의 그 카드 지출만, 취소는 빼고 부분 취소는 남은 금액만', () async {
    today = DateTime(2026, 12, 20);
    final (l, a) = await setup();
    await spend(l, a, 100000, DateTime(2026, 12, 3));
    await spend(l, a, 50000, DateTime(2026, 12, 5), cancelled: true);
    await spend(l, a, 40000, DateTime(2026, 12, 6), refunded: 10000);
    await spend(l, a, 70000, DateTime(2026, 11, 30)); // 지난 기간
    final p = l.perfOf(a);
    expect(p.spent, 130000);
    expect(p.remaining, 170000);
    expect(p.daysLeft, 12);
    expect(p.met, isFalse);
  });

  test('알림: 달성·한도는 한 번씩, 월말 부족은 5일 전과 2일 전에', () async {
    today = DateTime(2026, 12, 27); // 5일 남음 (27~31)
    final (l, a) = await setup(min: 300000, cap: 500000);
    await spend(l, a, 200000, DateTime(2026, 12, 10));
    var fresh = await takeNewPerfAlerts(l);
    expect(fresh.map((x) => x.text).single, contains('100,000원 모자라요'));
    expect(await takeNewPerfAlerts(l), isEmpty); // 같은 날 다시는 안 보내요

    today = DateTime(2026, 12, 30); // 2일 남음
    fresh = await takeNewPerfAlerts(l);
    expect(fresh.single.key, endsWith(':short2'));

    await spend(l, a, 150000, DateTime(2026, 12, 30));
    fresh = await takeNewPerfAlerts(l);
    expect(fresh.single.text, contains('실적 300,000원을 채웠어요'));

    await spend(l, a, 200000, DateTime(2026, 12, 30));
    fresh = await takeNewPerfAlerts(l);
    expect(fresh.single.text, contains('혜택 한도 500,000원을 다 썼어요'));
    expect(await takeNewPerfAlerts(l), isEmpty);
  });

  test('처음 확인한 날이 이미 2일 남음이면 5일 알림은 건너뛰어요', () async {
    today = DateTime(2026, 12, 31);
    final (l, a) = await setup();
    final fresh = await takeNewPerfAlerts(l);
    expect(fresh.single.key, endsWith(':short2'));
    today = DateTime(2026, 12, 31);
    expect(await takeNewPerfAlerts(l), isEmpty);
  });

  test('가족 가계부면 가족에게도 보내려고 대기열에 넣어요', () async {
    today = DateTime(2026, 12, 20);
    final (l, a) = await setup(min: 100000);
    await l.store.setSetting('sync.household', '{"id":"h1"}');
    await spend(l, a, 120000, DateTime(2026, 12, 3));
    final shown = <String>[];
    final n = await runPerfCheck(l, local: (t, b) async => shown.add('$t|$b'));
    expect(n, 1);
    expect(shown.single, startsWith('카드 실적|가짜카드 이번 달 실적'));
    final q = await readPushQueue(l);
    expect(q.single['kind'], 'perf');
  });

  test('카드 실적 설정은 계좌와 함께 저장·동기화돼요', () {
    final a = Account(
      id: 'x',
      name: '가짜카드',
      group: AccountGroup.card,
      perfMin: 300000,
      perfCap: 1000000,
      perfStart: 14,
    );
    final b = Account.fromMap(a.toMap());
    expect((b.perfMin, b.perfCap, b.perfStart), (300000, 1000000, 14));
    expect(Account.fromMap({'id': 'y', 'name': '옛 계좌', 'grp': 1, 'initial': 0}).hasPerf, isFalse);
  });
}
