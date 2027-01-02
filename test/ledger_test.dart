import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gagyebu/data/sqlite_store.dart';
import 'package:gagyebu/data/store.dart';
import 'package:gagyebu/models/models.dart';
import 'package:gagyebu/state/ledger.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<Ledger> emptyLedger(DateTime now, [LedgerStore? store]) async {
  final l = Ledger(store ?? MemoryStore(), clock: () => now);
  await l.load();
  await l.clearAll();
  return l;
}

Txn tx(Ledger l, TxType t, DateTime d, int a, {String c = '식비', String acc = 'bank', String? to}) =>
    Txn(id: l.newId(), type: t, date: d, amount: a, category: c, accountId: acc, toAccountId: to);

void main() {
  final now = DateTime(2026, 12, 6, 14, 30);

  test('첫 실행에는 예시 데이터와 예산이 들어가요', () async {
    final l = Ledger(MemoryStore(), clock: () => now);
    await l.load();
    expect(l.hasSample, isTrue);
    expect(l.txns, isNotEmpty);
    expect(l.accounts.length, 4);
    expect(l.budget, 1800000);
    expect(l.month, DateTime(2026, 12));
    // 예시의 반복 거래는 이미 기록된 날을 다시 만들지 않아요.
    expect(l.txns.where((t) => t.recurId != null), isEmpty);
    expect(l.txns.every((t) => !t.date.isAfter(DateTime(2026, 12, 6))), isTrue);
  });

  test('월 합계, 날짜별 묶음, 분류별 합계', () async {
    final l = await emptyLedger(now);
    await l.saveTxn(tx(l, TxType.income, DateTime(2026, 12, 1), 3000000, c: '급여'));
    await l.saveTxn(tx(l, TxType.expense, DateTime(2026, 12, 2), 12000));
    await l.saveTxn(tx(l, TxType.expense, DateTime(2026, 12, 2), 8000, c: '교통', acc: 'card'));
    await l.saveTxn(tx(l, TxType.transfer, DateTime(2026, 12, 3), 500000, acc: 'bank', to: 'save'));
    await l.saveTxn(tx(l, TxType.expense, DateTime(2026, 11, 30), 99999));
    expect(l.month, DateTime(2026, 11)); // 저장한 내역의 달로 이동해요
    l.goToday();

    expect(l.monthIncome, 3000000);
    expect(l.monthExpense, 20000); // 이체와 지난달은 빠져요
    final days = l.monthByDay();
    expect(days.map((e) => e.key.day), [3, 2, 1]);
    expect(days[1].value.length, 2);
    final cats = l.byCategory(l.month, TxType.expense);
    expect(cats.first.name, '식비');
    expect(cats.first.amount, 12000);
    expect(l.monthByDay(query: '교통').single.value.single.amount, 8000);
  });

  test('계좌 잔액과 순자산 (카드는 부채)', () async {
    final l = await emptyLedger(now);
    await l.saveTxn(tx(l, TxType.income, DateTime(2026, 12, 1), 1000000, c: '급여'));
    await l.saveTxn(tx(l, TxType.expense, DateTime(2026, 12, 2), 50000, acc: 'card'));
    await l.saveTxn(tx(l, TxType.transfer, DateTime(2026, 12, 3), 200000, to: 'save'));
    final b = l.balances();
    expect(b['bank'], 800000);
    expect(b['save'], 200000);
    expect(b['card'], -50000);
    final nw = l.netWorth();
    expect(nw.assets, 1000000);
    expect(nw.debts, 50000);
  });

  test('삭제 후 되돌리기', () async {
    final l = await emptyLedger(now);
    final t = tx(l, TxType.expense, DateTime(2026, 12, 2), 7000);
    await l.saveTxn(t);
    final removed = await l.deleteTxn(t.id);
    expect(l.txns, isEmpty);
    await l.restoreTxn(removed!);
    expect(l.txns.single.id, t.id);
  });

  test('매월 반복: 지난 날짜분을 채우고 말일을 맞춰요', () async {
    var clock = DateTime(2026, 12, 6);
    final l = Ledger(MemoryStore(), clock: () => clock);
    await l.load();
    await l.clearAll();
    await l.addRecurring(tx(l, TxType.expense, DateTime(2026, 10, 31), 15000, c: '문화·여가'));
    // 10/31, 11/30 (11월엔 31일이 없음)
    expect(l.txns.map((t) => dateKey(t.date)), ['2026-10-31', '2026-11-30']);
    expect(l.recurring.single.next, DateTime(2026, 12, 31));

    clock = DateTime(2027, 2, 28);
    expect(await l.runRecurring(), 3); // 12/31, 1/31, 2/28 (2월은 말일)
    expect(l.recurring.single.next, DateTime(2027, 3, 31));
    expect(await l.runRecurring(), 0); // 두 번 불러도 겹치지 않아요
  });

  test('지난달 같은 기간 비교와 남은 날', () async {
    final l = await emptyLedger(now);
    await l.saveTxn(tx(l, TxType.expense, DateTime(2026, 11, 3), 10000));
    await l.saveTxn(tx(l, TxType.expense, DateTime(2026, 11, 20), 50000));
    l.goToday();
    expect(l.previousPeriodTotal(TxType.expense), 10000); // 11/6 까지만
    expect(l.daysElapsed, 6);
    expect(l.daysLeft, 26);
  });

  test('쓰고 있는 계좌는 지울 수 없어요', () async {
    final l = await emptyLedger(now);
    await l.saveTxn(tx(l, TxType.expense, DateTime(2026, 12, 2), 7000, acc: 'cash'));
    expect(await l.deleteAccount('cash'), isFalse);
    final a = l.newAccount('체크카드', AccountGroup.card, 30000);
    await l.saveAccount(a);
    expect(a.initial, -30000);
    expect(await l.deleteAccount(a.id), isTrue);
  });

  test('CSV 내보내기는 쉼표와 따옴표를 지켜요', () async {
    final l = await emptyLedger(now);
    final t = tx(l, TxType.expense, DateTime(2026, 12, 2), 7000).copyWith(memo: '김밥, "참치"');
    await l.saveTxn(t);
    expect(l.exportCsv().split('\n')[1], '2026-12-02,,지출,"식비",7000,"급여 통장",,"김밥, ""참치""",');
  });

  test('SQLite 저장소: 저장한 내용이 다시 열어도 남아요', () async {
    sqfliteFfiInit();
    final store = SqliteStore(fileName: inMemoryDatabasePath, factory: databaseFactoryFfi);
    final l = Ledger(store, clock: () => now);
    await l.load();
    expect(l.hasSample, isTrue);
    final count = l.txns.length;
    await l.addRecurring(tx(l, TxType.expense, DateTime(2026, 12, 1), 9900, c: '문화·여가'));
    await l.setBudget(1234000);

    final l2 = Ledger(store, clock: () => now);
    await l2.load(); // 같은 DB 를 다시 읽음
    expect(l2.txns.length, count + 1);
    expect(l2.budget, 1234000);
    expect(l2.recurring.length, 4);
    expect(l2.accounts.map((a) => a.name), ['현금', '급여 통장', '신용카드', '적금']);
    await store.close();
  });

  test('SQLite: 받은 알림 원문과 확인 여부도 저장돼요', () async {
    sqfliteFfiInit();
    final store = SqliteStore(fileName: inMemoryDatabasePath, factory: databaseFactoryFfi);
    final l = Ledger(store, clock: () => now);
    await l.load();
    await l.clearAll();
    await l.saveTxn(
      Txn(id: 'a', type: TxType.expense, date: now, amount: 3000, accountId: 'x', raw: '원문', checked: false),
    );
    final l2 = Ledger(store, clock: () => now);
    await l2.load();
    expect(l2.txns.single.raw, '원문');
    expect(l2.txns.single.checked, isFalse);
    // 서버(JSON)로 오가도 그대로
    final back = Txn.fromMap(l2.txns.single.toMap());
    expect((back.raw, back.checked), ('원문', false));
    // 예전 기록(필드 없음)은 확인된 것으로
    final old = Map<String, Object?>.of(back.toMap())
      ..remove('raw')
      ..remove('checked');
    expect(Txn.fromMap(old).checked, isTrue);
    await store.close();
  });

  test('SQLite: 결제 시각도 저장되고, 예전(v3) DB 도 업그레이드돼요', () async {
    sqfliteFfiInit();
    final dir = await Directory.systemTemp.createTemp('gagyebu');
    final path = '${dir.path}/old.db';
    // 시각 칸이 없던 예전 DB 를 흉내
    final old = await databaseFactoryFfi.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 3,
        onCreate: (db, v) async {
          await db.execute('''CREATE TABLE txns(
            id TEXT PRIMARY KEY, type INTEGER NOT NULL, date TEXT NOT NULL, amount INTEGER NOT NULL,
            category TEXT, account TEXT NOT NULL, to_account TEXT, memo TEXT, created INTEGER, recur_id TEXT, author TEXT,
            raw TEXT, checked INTEGER)''');
          await db.execute('''CREATE TABLE accounts(
            id TEXT PRIMARY KEY, name TEXT NOT NULL, grp INTEGER NOT NULL, initial INTEGER NOT NULL, sort INTEGER)''');
          await db.execute('''CREATE TABLE recurring(
            id TEXT PRIMARY KEY, type INTEGER NOT NULL, amount INTEGER NOT NULL, category TEXT,
            account TEXT NOT NULL, to_account TEXT, memo TEXT, day INTEGER NOT NULL, next TEXT NOT NULL)''');
          await db.execute('CREATE TABLE settings(key TEXT PRIMARY KEY, value TEXT)');
          await db.insert('settings', {'key': 'initialized', 'value': '1'});
          await db.insert('txns', {'id': 'old', 'type': 1, 'date': '2026-12-01', 'amount': 1000, 'account': 'x'});
        },
      ),
    );
    await old.close();

    final store = SqliteStore(fileName: path, factory: databaseFactoryFfi);
    final l = Ledger(store, clock: () => now);
    await l.load();
    expect(l.txnById('old')!.time, '');
    await l.saveTxn(Txn(id: 'n', type: TxType.expense, date: now, amount: 3000, accountId: 'x', time: '14:05'));
    final l2 = Ledger(store, clock: () => now);
    await l2.load();
    expect(l2.txnById('n')!.time, '14:05');
    expect(Txn.fromMap(l2.txnById('n')!.toMap()).time, '14:05');
    await dir.delete(recursive: true);
  });

  group('통계 기간', () {
    Future<Ledger> at(DateTime today, List<(DateTime, int)> spent) async {
      final l = Ledger(MemoryStore(), clock: () => today);
      await l.load(runRecurringNow: false);
      await l.clearAll();
      for (final (d, n) in spent) {
        await l.saveTxn(Txn(id: l.newId(), type: TxType.expense, date: d, amount: n, accountId: l.accounts.first.id));
      }
      l.goToday();
      return l;
    }

    int sum(Ledger l) => Ledger.total(l.statTxns, TxType.expense);

    test('주간은 월~일 (해를 넘어도), 지난주 같은 요일까지와 비교', () async {
      final l = await at(DateTime(2026, 12, 30), [
        (DateTime(2026, 12, 27), 1), // 지난주 일요일
        (DateTime(2026, 12, 28), 10),
        (DateTime(2026, 12, 30), 20),
        (DateTime(2027, 1, 3), 40), // 이번 주 일요일
        (DateTime(2027, 1, 4), 80),
        (DateTime(2026, 12, 21), 100),
        (DateTime(2026, 12, 23), 200),
        (DateTime(2026, 12, 24), 400), // 지난주 목요일: 비교에서 빠져요
      ]);
      expect(l.statPeriod, StatPeriod.month);
      l.setStatPeriod(StatPeriod.week);
      expect(l.statRange, (DateTime(2026, 12, 28), DateTime(2027, 1, 3)));
      expect((sum(l), l.statDays, l.statPreviousTotal(TxType.expense)), (70, 3, 300));
      l.moveStat(-1);
      expect(l.statRange, (DateTime(2026, 12, 21), DateTime(2026, 12, 27)));
      expect((sum(l), l.statDays, l.isCurrentStat), (701, 7, false));
      l.statToday();
      expect(l.isCurrentStat, isTrue);
    });

    test('연간은 작년 같은 날짜까지와 비교', () async {
      final l = await at(DateTime(2026, 3, 10), [
        (DateTime(2026, 1, 1), 10),
        (DateTime(2026, 3, 10), 20),
        (DateTime(2025, 3, 10), 100),
        (DateTime(2025, 3, 11), 200),
        (DateTime(2025, 12, 31), 400),
      ]);
      l.setStatPeriod(StatPeriod.year);
      expect((sum(l), l.statDays, l.statPreviousTotal(TxType.expense)), (30, 69, 100));
      l.moveStat(-1);
      expect((sum(l), l.statDays), (700, 365));
    });

    test('윤년 2월 29일의 작년 비교는 2월 28일까지', () async {
      final l = await at(DateTime(2028, 2, 29), [(DateTime(2027, 2, 28), 10), (DateTime(2027, 3, 1), 20)]);
      l.setStatPeriod(StatPeriod.year);
      expect(l.statPreviousTotal(TxType.expense), 10);
    });

    test('기간을 바꿔도 보던 때를 이어서 보고, 주간·연간에서 움직여도 일일 탭의 달은 그대로', () async {
      final l = await at(DateTime(2026, 12, 30), []);
      l.setStatPeriod(StatPeriod.year);
      l.moveStat(-1);
      expect(l.month, DateTime(2026, 12));
      l.setStatPeriod(StatPeriod.month);
      expect(l.month, DateTime(2025, 1));
      l.setStatPeriod(StatPeriod.week);
      expect(l.statRange.$1, DateTime(2024, 12, 30)); // 1월 1일이 든 주
      l.setStatPeriod(StatPeriod.month);
      expect(l.month, DateTime(2025, 1)); // 걸친 주는 날이 많은 달
    });
  });

  group('카드·결제 앱·현금은 다시 0부터', () {
    var today = DateTime(2027, 1, 2);
    Future<Ledger> start() async {
      final l = Ledger(MemoryStore(), clock: () => today);
      await l.load(runRecurringNow: false);
      await l.clearAll();
      return l;
    }

    Future<Account> add(
      Ledger l,
      String name,
      AccountGroup g, {
      int initial = 0,
      int payDay = 0,
      int billStart = 1,
    }) async {
      final a = l.newAccount(name, g, 0).copyWith(initial: initial, payDay: payDay, billStart: billStart);
      await l.saveAccount(a);
      return a;
    }

    Future<void> spend(Ledger l, Account a, int n, DateTime d) =>
        l.saveTxn(Txn(id: l.newId(), type: TxType.expense, date: d, amount: n, accountId: a.id));

    test('결제일을 정한 카드: 이용 기간이 새로 시작하는 날 0부터, 부채는 아직 안 나간 카드값 전체', () async {
      today = DateTime(2027, 1, 17);
      final l = await start();
      final c = await add(l, '가짜카드', AccountGroup.card, payDay: 1, billStart: 18);
      await spend(l, c, 10, DateTime(2026, 12, 17)); // 1/1 에 나감
      await spend(l, c, 200, DateTime(2026, 12, 18)); // 2/1 에 나갈 것
      await spend(l, c, 40, DateTime(2027, 1, 17)); // 2/1 에 나갈 것
      (DateTime?, int?, int, int) at() =>
          (l.spendStart(c), l.spendOf(c), l.cardBills.single.amount, l.netWorth().debts);
      expect(at(), (DateTime(2026, 12, 18), 240, 240, 240));
      today = DateTime(2027, 1, 18);
      expect(at(), (DateTime(2027, 1, 18), 0, 240, 240));
      await spend(l, c, 3000, DateTime(2027, 1, 18)); // 3/1 에 나갈 것
      expect(at(), (DateTime(2027, 1, 18), 3000, 240, 3240));
      today = DateTime(2027, 2, 1); // 결제일 당일은 아직, 1일이라고 초기화되지 않아요
      expect(at(), (DateTime(2027, 1, 18), 3000, 240, 3240));
      today = DateTime(2027, 2, 2);
      expect(at(), (DateTime(2027, 1, 18), 3000, 3000, 3000));
    });

    test('이용 기간이 1일 시작이면 매월 1일에 0부터', () async {
      today = DateTime(2027, 1, 2);
      final l = await start();
      final c = await add(l, '가짜카드', AccountGroup.card, payDay: 14);
      await spend(l, c, 20000, DateTime(2026, 12, 20)); // 1/14 에 나갈 것
      await spend(l, c, 300, DateTime(2027, 1, 1)); // 2/14 에 나갈 것
      expect((l.spendOf(c), l.cardBills.single.amount, l.netWorth().debts), (300, 20000, 20300));
      today = DateTime(2027, 1, 15);
      expect((l.spendOf(c), l.cardBills.single.amount, l.netWorth().debts), (300, 300, 300));
    });

    test('결제일 없는 카드·토스·카카오페이·현금은 이번 달 것만, 통장은 그대로 잔액', () async {
      today = DateTime(2027, 1, 2);
      final l = await start();
      final all = [
        await add(l, '무결제일카드', AccountGroup.card),
        await add(l, '토스', AccountGroup.bank),
        await add(l, '카카오페이', AccountGroup.bank),
        await add(l, '지갑돈', AccountGroup.cash),
      ];
      for (final a in all) {
        await spend(l, a, 5000, DateTime(2026, 12, 31));
        await spend(l, a, 700, DateTime(2027, 1, 1));
        expect((a.name, l.spendOf(a)), (a.name, 700));
      }
      final bank = await add(l, '토스뱅크', AccountGroup.bank, initial: 10000);
      final wallet = await add(l, '잔액현금', AccountGroup.cash, initial: 3000);
      await spend(l, bank, 4000, DateTime(2026, 12, 31));
      expect((l.spendOf(bank), l.spendOf(wallet)), (null, null));
      // 부채는 카드만 (현금·결제 앱은 이미 나간 돈)
      expect(l.netWorth(), (assets: 6000 + 3000, debts: 700));
      today = DateTime(2027, 2, 1);
      expect([for (final a in all) l.spendOf(a)], [0, 0, 0, 0]);
    });
  });
}
