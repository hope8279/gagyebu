import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart' show Color;

import '../data/sample.dart';
import '../data/store.dart';
import '../models/models.dart';

class CategorySum {
  CategorySum(this.name, this.amount, this.color);
  final String name;
  final int amount;
  final Color color;
}

/// 앱 전체 상태. 모든 기록을 메모리에 들고 있고, 바뀔 때마다 저장소에 바로 써요.
class Ledger extends ChangeNotifier {
  Ledger(this.store, {DateTime Function()? clock}) : _clock = clock ?? DateTime.now;

  final LedgerStore store;
  final DateTime Function() _clock;
  final _rand = Random();

  List<Txn> txns = [];
  List<Account> accounts = [];
  List<Recurring> recurring = [];
  int budget = 0;
  bool hasSample = false;
  bool ready = false;

  late DateTime month; // 보고 있는 달의 1일
  late DateTime selectedDay;

  DateTime get today => dateOnly(_clock());

  String newId() => '${_clock().microsecondsSinceEpoch.toRadixString(36)}${_rand.nextInt(1 << 30).toRadixString(36)}';

  Future<void> load() async {
    await store.open();
    final firstRun = await store.getSetting('initialized') == null;
    if (firstRun) {
      await _fillSample();
      await store.setSetting('initialized', '1');
      await store.setSetting('budget', '1800000');
    }
    txns = await store.loadTxns();
    accounts = (await store.loadAccounts())..sort((a, b) => a.sort.compareTo(b.sort));
    recurring = await store.loadRecurring();
    budget = int.tryParse(await store.getSetting('budget') ?? '') ?? 0;
    hasSample = await store.getSetting('sample') == '1';
    month = DateTime(today.year, today.month);
    selectedDay = today;
    await runRecurring();
    _sort();
    ready = true;
    notifyListeners();
  }

  void _sort() => txns.sort((a, b) {
    final c = a.date.compareTo(b.date);
    return c != 0 ? c : a.createdAt.compareTo(b.createdAt);
  });

  // ---------- 달 이동 ----------
  void moveMonth(int delta) {
    month = DateTime(month.year, month.month + delta);
    selectedDay = month.year == today.year && month.month == today.month ? today : month;
    notifyListeners();
  }

  void goToday() {
    month = DateTime(today.year, today.month);
    selectedDay = today;
    notifyListeners();
  }

  void selectDay(DateTime d) {
    selectedDay = dateOnly(d);
    notifyListeners();
  }

  bool get isCurrentMonth => month.year == today.year && month.month == today.month;

  // ---------- 조회 ----------
  List<Txn> txnsIn(DateTime m) => txns.where((t) => t.date.year == m.year && t.date.month == m.month).toList();

  static int total(Iterable<Txn> l, TxType t) => l.where((x) => x.type == t).fold(0, (a, x) => a + x.amount);

  int get monthIncome => total(txnsIn(month), TxType.income);
  int get monthExpense => total(txnsIn(month), TxType.expense);

  /// 날짜별로 묶은 이 달의 기록 (최근 날짜가 위, 같은 날 안에서는 최근 입력이 위).
  List<MapEntry<DateTime, List<Txn>>> monthByDay({String query = ''}) {
    final q = query.trim().toLowerCase();
    final map = <DateTime, List<Txn>>{};
    for (final t in txnsIn(month)) {
      if (q.isNotEmpty) {
        final hay = '${t.memo} ${t.category} ${accountName(t.accountId)} ${t.type.label}'.toLowerCase();
        if (!hay.contains(q)) continue;
      }
      (map[t.date] ??= []).add(t);
    }
    final days = map.keys.toList()..sort((a, b) => b.compareTo(a));
    return [for (final d in days) MapEntry(d, map[d]!.reversed.toList())];
  }

  List<Txn> onDay(DateTime d) => txns.where((t) => t.date == dateOnly(d)).toList().reversed.toList();

  List<CategorySum> byCategory(DateTime m, TxType type) {
    final sums = <String, int>{};
    for (final t in txnsIn(m)) {
      if (t.type == type) sums[t.category] = (sums[t.category] ?? 0) + t.amount;
    }
    final l = sums.entries.map((e) => CategorySum(e.key, e.value, categoryColor(type, e.key))).toList();
    l.sort((a, b) => b.amount.compareTo(a.amount));
    return l;
  }

  /// 지난달 같은 기간(이번 달이면 오늘 날짜까지)의 합계.
  int previousPeriodTotal(TxType type) {
    final prev = DateTime(month.year, month.month - 1);
    final limit = isCurrentMonth ? today.day : 31;
    return total(txnsIn(prev).where((t) => t.date.day <= limit), type);
  }

  /// 이 달에서 지난 날 수 (하루 평균 계산용).
  int get daysElapsed => isCurrentMonth ? today.day : DateTime(month.year, month.month + 1, 0).day;

  int get daysLeft => isCurrentMonth ? DateTime(month.year, month.month + 1, 0).day - today.day + 1 : 0;

  Map<String, int> balances() {
    final b = {for (final a in accounts) a.id: a.initial};
    for (final t in txns) {
      switch (t.type) {
        case TxType.income:
          if (b.containsKey(t.accountId)) b[t.accountId] = b[t.accountId]! + t.amount;
        case TxType.expense:
          if (b.containsKey(t.accountId)) b[t.accountId] = b[t.accountId]! - t.amount;
        case TxType.transfer:
          if (b.containsKey(t.accountId)) b[t.accountId] = b[t.accountId]! - t.amount;
          final to = t.toAccountId;
          if (to != null && b.containsKey(to)) b[to] = b[to]! + t.amount;
      }
    }
    return b;
  }

  ({int assets, int debts}) netWorth() {
    var a = 0, d = 0;
    for (final v in balances().values) {
      if (v >= 0) {
        a += v;
      } else {
        d -= v;
      }
    }
    return (assets: a, debts: d);
  }

  String accountName(String? id) {
    for (final a in accounts) {
      if (a.id == id) return a.name;
    }
    return '삭제된 계좌';
  }

  bool accountInUse(String id) =>
      txns.any((t) => t.accountId == id || t.toAccountId == id) ||
      recurring.any((r) => r.accountId == id || r.toAccountId == id);

  // ---------- 거래 ----------
  Future<void> saveTxn(Txn t) async {
    final i = txns.indexWhere((x) => x.id == t.id);
    if (i >= 0) {
      txns[i] = t;
    } else {
      txns.add(t);
    }
    _sort();
    await store.saveTxn(t);
    month = DateTime(t.date.year, t.date.month);
    selectedDay = t.date;
    notifyListeners();
  }

  /// 지우고, 되돌리기에 쓸 수 있도록 지운 기록을 돌려줘요.
  Future<Txn?> deleteTxn(String id) async {
    final i = txns.indexWhere((x) => x.id == id);
    if (i < 0) return null;
    final t = txns.removeAt(i);
    await store.deleteTxn(id);
    notifyListeners();
    return t;
  }

  Future<void> restoreTxn(Txn t) async {
    txns.add(t);
    _sort();
    await store.saveTxn(t);
    notifyListeners();
  }

  // ---------- 반복 거래 ----------
  /// [from] 날짜부터 매월 [day]일에 들어가는 반복 거래를 만들어요. 오늘까지 지난 날짜분은 바로 기록돼요.
  Future<void> addRecurring(Txn template) async {
    final r = Recurring(
      id: newId(),
      type: template.type,
      amount: template.amount,
      category: template.category,
      accountId: template.accountId,
      toAccountId: template.toAccountId,
      memo: template.memo,
      day: template.date.day,
      next: template.date,
    );
    recurring.add(r);
    await store.saveRecurring(r);
    await runRecurring();
    notifyListeners();
  }

  Future<void> deleteRecurring(String id) async {
    recurring.removeWhere((r) => r.id == id);
    await store.deleteRecurring(id);
    notifyListeners();
  }

  /// 날짜가 된 반복 거래를 기록으로 만들어요. 앱을 열 때마다 불려요.
  Future<int> runRecurring() async {
    var made = 0;
    for (var i = 0; i < recurring.length; i++) {
      var r = recurring[i];
      var guard = 0;
      while (!r.next.isAfter(today) && guard++ < 120) {
        final t = Txn(
          id: newId(),
          type: r.type,
          date: r.next,
          amount: r.amount,
          category: r.category,
          accountId: r.accountId,
          toAccountId: r.toAccountId,
          memo: r.memo,
          recurId: r.id,
        );
        txns.add(t);
        await store.saveTxn(t);
        made++;
        r = r.withNext(clampedDay(r.next.year, r.next.month + 1, r.day));
      }
      if (!identical(r, recurring[i])) {
        recurring[i] = r;
        await store.saveRecurring(r);
      }
    }
    if (made > 0) _sort();
    return made;
  }

  // ---------- 계좌 ----------
  Future<void> saveAccount(Account a) async {
    final i = accounts.indexWhere((x) => x.id == a.id);
    if (i >= 0) {
      accounts[i] = a;
    } else {
      accounts.add(a);
    }
    await store.saveAccount(a);
    notifyListeners();
  }

  Account newAccount(String name, AccountGroup g, int balance) => Account(
    id: newId(),
    name: name,
    group: g,
    initial: g == AccountGroup.card ? -balance.abs() : balance,
    sort: accounts.isEmpty ? 0 : accounts.map((a) => a.sort).reduce(max) + 1,
  );

  Future<bool> deleteAccount(String id) async {
    if (accountInUse(id)) return false;
    accounts.removeWhere((a) => a.id == id);
    await store.deleteAccount(id);
    notifyListeners();
    return true;
  }

  // ---------- 설정 ----------
  Future<void> setBudget(int v) async {
    budget = v;
    await store.setSetting('budget', '$v');
    notifyListeners();
  }

  Future<void> _fillSample() async {
    final t = today;
    DateTime nextOf(int day) {
      final thisMonth = clampedDay(t.year, t.month, day);
      return thisMonth.isAfter(t) ? thisMonth : clampedDay(t.year, t.month + 1, day);
    }

    Recurring rec(String id, TxType type, int amount, String cat, String acc, String memo, int day, [String? to]) =>
        Recurring(
          id: id,
          type: type,
          amount: amount,
          category: cat,
          accountId: acc,
          toAccountId: to,
          memo: memo,
          day: day,
          next: nextOf(day),
        );

    await store.replaceAll(
      txns: sampleTxns(t),
      accounts: defaultAccounts(),
      recurring: [
        rec('r1', TxType.expense, 650000, '주거·통신', 'bank', '월세', 1),
        rec('r2', TxType.expense, 69000, '주거·통신', 'bank', '휴대폰 요금', 5),
        rec('r3', TxType.transfer, 300000, '', 'bank', '적금 자동이체', 10, 'save'),
      ],
    );
    await store.setSetting('sample', '1');
  }

  Future<void> loadSample() async {
    await _fillSample();
    await _reload(sample: true);
  }

  /// 예시 데이터를 지우고 빈 가계부로 시작해요. 기본 계좌는 남겨요(잔액 0).
  Future<void> clearAll() async {
    final keep = defaultAccounts().map((a) => a.copyWith(initial: 0)).toList();
    await store.replaceAll(txns: [], accounts: keep, recurring: []);
    await store.setSetting('sample', '0');
    await _reload(sample: false);
  }

  Future<void> _reload({required bool sample}) async {
    txns = await store.loadTxns();
    accounts = (await store.loadAccounts())..sort((a, b) => a.sort.compareTo(b.sort));
    recurring = await store.loadRecurring();
    hasSample = sample;
    _sort();
    goToday();
  }

  // ---------- 내보내기 ----------
  String exportCsv() {
    String q(String s) => '"${s.replaceAll('"', '""')}"';
    final rows = ['날짜,구분,분류,금액,계좌,받는 곳,메모'];
    for (final t in txns) {
      rows.add(
        [
          dateKey(t.date),
          t.type.label,
          q(t.category),
          t.amount,
          q(accountName(t.accountId)),
          t.toAccountId == null ? '' : q(accountName(t.toAccountId)),
          q(t.memo),
        ].join(','),
      );
    }
    return rows.join('\n');
  }
}
