import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart' hide Category;
import 'package:flutter/painting.dart' show Color;

import '../data/sample.dart';
import '../data/store.dart';
import '../models/models.dart';
import '../sync/remote.dart';

class CategorySum {
  CategorySum(this.name, this.amount, this.color);
  final String name;
  final int amount;
  final Color color;
}

/// 통계 탭에서 보는 기간.
enum StatPeriod {
  week('주간'),
  month('월간'),
  year('연간');

  const StatPeriod(this.label);
  final String label;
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

  static const catMemPrefix = 'catmem:';

  /// 가게별로 마지막에 고른 분류. 키: ‘e:가게’(지출) / ‘i:가게’(수입). 가족과 같이 써요.
  Map<String, String> catMemory = {};
  bool hasSample = false;
  bool ready = false;

  /// 로컬에서 기록이 바뀔 때마다 불려요 (동기화가 보낼 목록에 넣음). kind: txn, account, recurring, setting
  void Function(String kind, String id)? onLocalChange;

  /// 가족과 같이 쓰는 중이면 내 이름 (새 내역에 기록돼요).
  String author = '';

  /// 가족 가계부에 들어가 있는지.
  bool shared = false;

  /// 나만 보기·조용히 기록하기는 설치형 앱에만 있어요. 숨긴 내역은 기기에만 있는데,
  /// 웹앱은 브라우저가 저장한 내용을 지울 수 있어서요. (테스트에서 바꿔요)
  static bool canHide = !kIsWeb;

  /// 조용히 기록하기: 켜 둔 동안 이 기기가 기록하는 내역은 모두 ‘나만 보기’ (가족과 쓸 때만).
  bool quiet = false;
  static const quietKey = 'quiet.on';

  Future<void> setQuiet(bool on) async {
    quiet = on;
    await store.setSetting(quietKey, on ? '1' : '0');
    notifyListeners();
  }

  void _touch(String kind, String id) => onLocalChange?.call(kind, id);

  /// 동기화 상태가 바뀌었을 때 화면을 다시 그리게 해요.
  void refresh() => notifyListeners();

  late DateTime month; // 보고 있는 달의 1일
  late DateTime selectedDay;

  DateTime get today => dateOnly(_clock());

  String newId() => '${_clock().microsecondsSinceEpoch.toRadixString(36)}${_rand.nextInt(1 << 30).toRadixString(36)}';

  Future<void> load({bool runRecurringNow = true}) async {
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
    catMemory = await _loadCatMemory();
    await _loadCustomCats();
    hasSample = await store.getSetting('sample') == '1';
    pendingCancels = await _loadCancels();
    quiet = canHide && await store.getSetting(quietKey) == '1';
    month = DateTime(today.year, today.month);
    selectedDay = today;
    if (runRecurringNow) await runRecurring();
    _sort();
    ready = true;
    notifyListeners();
  }

  void _sort() => txns.sort((a, b) {
    var c = a.date.compareTo(b.date);
    if (c == 0) c = a.time.compareTo(b.time); // 시각을 모르는 내역은 그날 맨 앞(목록에선 맨 아래)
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

  // ---------- 통계 기간 ----------
  /// 통계 탭에서 보는 기간. 월간이면 [month] 를 그대로 써요 (일일·달력 탭과 같은 달).
  StatPeriod statPeriod = StatPeriod.month;

  /// 주간·연간에서 보고 있는 주(월요일)나 해(1월 1일).
  DateTime _statStart = DateTime(2000);

  static DateTime _monday(DateTime d) => DateTime(d.year, d.month, d.day - (d.weekday - 1));

  /// 보고 있는 기간의 첫날과 마지막 날.
  (DateTime, DateTime) get statRange => switch (statPeriod) {
    StatPeriod.week => (_statStart, DateTime(_statStart.year, _statStart.month, _statStart.day + 6)),
    StatPeriod.month => (month, DateTime(month.year, month.month + 1, 0)),
    StatPeriod.year => (_statStart, DateTime(_statStart.year, 12, 31)),
  };

  bool get isCurrentStat {
    final (from, to) = statRange;
    return !today.isBefore(from) && !today.isAfter(to);
  }

  /// 기간을 바꿔도 보던 때를 이어서 봐요 (지금을 보고 있었으면 지금, 아니면 보던 기간 안에서).
  void setStatPeriod(StatPeriod p) {
    if (p == statPeriod) return;
    final (from, _) = statRange;
    final at = isCurrentStat
        ? today
        // 한 주가 두 달·두 해에 걸치면 날이 더 많은 쪽 (목요일)
        : (statPeriod == StatPeriod.week ? DateTime(from.year, from.month, from.day + 3) : from);
    statPeriod = p;
    _showStat(at);
  }

  void moveStat(int delta) {
    final (from, _) = statRange;
    switch (statPeriod) {
      case StatPeriod.week:
        _showStat(DateTime(from.year, from.month, from.day + 7 * delta));
      case StatPeriod.month:
        moveMonth(delta);
      case StatPeriod.year:
        _showStat(DateTime(from.year + delta));
    }
  }

  void statToday() => statPeriod == StatPeriod.month ? goToday() : _showStat(today);

  void _showStat(DateTime at) {
    switch (statPeriod) {
      case StatPeriod.week:
        _statStart = _monday(at);
      case StatPeriod.month:
        month = DateTime(at.year, at.month);
        selectedDay = isCurrentMonth ? today : month;
      case StatPeriod.year:
        _statStart = DateTime(at.year);
    }
    notifyListeners();
  }

  List<Txn> _between(DateTime from, DateTime to) => [
    for (final t in txns)
      if (!t.date.isBefore(from) && !t.date.isAfter(to)) t,
  ];

  /// 보고 있는 기간의 내역.
  List<Txn> get statTxns {
    final (from, to) = statRange;
    return _between(from, to);
  }

  /// 바로 앞 기간의 합계. 지금 기간이면 오늘까지와 같은 만큼만 (지난주 같은 요일, 작년 같은 날짜까지).
  int statPreviousTotal(TxType type) {
    final (from, _) = statRange;
    switch (statPeriod) {
      case StatPeriod.week:
        final last = isCurrentStat ? today : DateTime(from.year, from.month, from.day + 6);
        return total(
          _between(DateTime(from.year, from.month, from.day - 7), DateTime(last.year, last.month, last.day - 7)),
          type,
        );
      case StatPeriod.month:
        return previousPeriodTotal(type);
      case StatPeriod.year:
        final to = isCurrentStat
            // 2월 29일이면 작년은 2월 28일까지
            ? DateTime(today.year - 1, today.month, today.month == 2 && today.day == 29 ? 28 : today.day)
            : DateTime(from.year - 1, 12, 31);
        return total(_between(DateTime(from.year - 1), to), type);
    }
  }

  /// 보고 있는 기간에서 지난 날 수 (하루 평균 계산용).
  int get statDays {
    final (from, to) = statRange;
    final last = isCurrentStat ? today : to;
    return DateTime.utc(
          last.year,
          last.month,
          last.day,
        ).difference(DateTime.utc(from.year, from.month, from.day)).inDays +
        1;
  }

  bool get isCurrentMonth => month.year == today.year && month.month == today.month;

  // ---------- 조회 ----------
  List<Txn> txnsIn(DateTime m) => txns.where((t) => t.date.year == m.year && t.date.month == m.month).toList();

  /// 합계 (취소된 결제는 빼고, 부분 취소는 남은 금액만).
  static int total(Iterable<Txn> l, TxType t) => l.where((x) => x.type == t).fold(0, (a, x) => a + x.net);

  int get monthIncome => total(txnsIn(month), TxType.income);
  int get monthExpense => total(txnsIn(month), TxType.expense);

  /// 결제 알림으로 자동 기록됐지만 아직 확인 안 한 내역 (오래된 것부터).
  /// 가족 가계부면 내 폰이 기록한 것만 (가족 것은 가족이 확인해요).
  List<Txn> get toReview => [
    for (final t in txns)
      if (!t.checked && !t.cancelled && (!shared || t.author == author)) t,
  ]..sort((a, b) => a.date != b.date ? a.date.compareTo(b.date) : a.createdAt.compareTo(b.createdAt));

  /// ‘모두 확인’: 확인 전 자동 기록을 한꺼번에 확인한 것으로 (내용은 그대로).
  Future<int> checkAll() async {
    final list = toReview;
    for (final t in list) {
      await saveTxn(t.copyWith(checked: true));
    }
    if (list.isNotEmpty) goToday();
    return list.length;
  }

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

  List<CategorySum> byCategory(DateTime m, TxType type) => categorySums(txnsIn(m), type);

  static List<CategorySum> categorySums(Iterable<Txn> list, TxType type) {
    final sums = <String, int>{};
    for (final t in list) {
      if (t.type == type && t.net > 0) sums[t.category] = (sums[t.category] ?? 0) + t.net;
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
      if (t.cancelled) continue;
      switch (t.type) {
        case TxType.income:
          if (b.containsKey(t.accountId)) b[t.accountId] = b[t.accountId]! + t.net;
        case TxType.expense:
          if (b.containsKey(t.accountId)) b[t.accountId] = b[t.accountId]! - t.net;
        case TxType.transfer:
          if (b.containsKey(t.accountId)) b[t.accountId] = b[t.accountId]! - t.amount;
          final to = t.toAccountId;
          if (to != null && b.containsKey(to)) b[to] = b[to]! + t.amount;
      }
    }
    return b;
  }

  // ---------- 카드 실적 ----------
  /// 오늘이 들어 있는 실적 기간 (시작일 [startDay], 끝은 다음 기간 시작 전날).
  static (DateTime, DateTime) perfPeriod(int startDay, DateTime today) {
    final d = startDay.clamp(1, 28);
    final start = today.day >= d ? DateTime(today.year, today.month, d) : DateTime(today.year, today.month - 1, d);
    final end = DateTime(start.year, start.month + 1, d).subtract(const Duration(days: 1));
    return (start, end);
  }

  /// 이 카드의 이번 실적 기간 사용 금액 (취소는 빼고, 부분 취소는 남은 금액만).
  /// [family] 면 나만 보기 내역을 빼고 (가족에게 보내는 알림용).
  CardPerf perfOf(Account a, {bool family = false}) {
    final (start, end) = perfPeriod(a.perfStart, today);
    var spent = 0;
    for (final t in txns) {
      if (family && t.hidden) continue;
      if (t.type == TxType.expense && t.accountId == a.id && !t.date.isBefore(start) && !t.date.isAfter(end)) {
        spent += t.net;
      }
    }
    return CardPerf(a, start, end, spent, end.difference(today).inDays + 1);
  }

  /// 실적·한도를 정해 둔 카드들.
  List<CardPerf> cardPerfs({bool family = false}) => [
    for (final a in accounts)
      if (a.hasPerf) perfOf(a, family: family),
  ];

  // ---------- 카드 결제 예정 ----------
  /// 오늘이거나 그 뒤의 가장 가까운 결제일.
  static DateTime nextPayDate(int payDay, DateTime today) {
    final d = payDay.clamp(1, 28);
    final t = dateOnly(today);
    final p = DateTime(t.year, t.month, d);
    return p.isBefore(t) ? DateTime(t.year, t.month + 1, d) : p;
  }

  /// [payDate] 에 나가는 카드값의 이용 기간: 시작일 [startDay] 로 나뉜 기간 중
  /// 결제일 10일 전까지 끝난 가장 최근 기간 (카드사 대부분이 결제일 2주쯤 전에 마감해요).
  /// 예: 14일 결제·1일 시작 → 전월 1일~말일, 1일 결제·18일 시작 → 전전월 18일~전월 17일.
  static (DateTime, DateTime) billPeriod(int startDay, DateTime payDate) {
    final limit = dateOnly(payDate).subtract(const Duration(days: 10));
    var (s, e) = perfPeriod(startDay, limit);
    if (e.isAfter(limit)) (s, e) = perfPeriod(startDay, s.subtract(const Duration(days: 1)));
    return (s, e);
  }

  /// 이 카드로 기간 안에 쓴 금액 (취소는 빼고, 부분 취소는 남은 금액만).
  int spentOn(String accountId, DateTime start, DateTime end, {bool family = false}) {
    var sum = 0;
    for (final t in txns) {
      if (family && t.hidden) continue;
      if (t.type == TxType.expense && t.accountId == accountId && !t.date.isBefore(start) && !t.date.isAfter(end)) {
        sum += t.net;
      }
    }
    return sum;
  }

  /// 이 카드의 다음 결제 예정 금액.
  CardBill billOf(Account a, {bool family = false}) {
    final pay = nextPayDate(a.payDay, today);
    final (start, end) = billPeriod(a.billStart, pay);
    return CardBill(a, pay, start, end, spentOn(a.id, start, end, family: family), inProgress: !end.isBefore(today));
  }

  /// 결제일을 정해 둔 카드들 (결제일이 가까운 순).
  List<CardBill> get cardBills => cardBillsFor();
  List<CardBill> cardBillsFor({bool family = false}) =>
      [
        for (final a in accounts)
          if (a.hasBill) billOf(a, family: family),
      ]..sort((x, y) {
        final c = x.payDate.compareTo(y.payDate);
        return c != 0 ? c : x.account.sort.compareTo(y.account.sort);
      });

  // ---------- 계좌별 흐름 ----------
  /// 이 계좌 잔액이 이 내역으로 얼마나 바뀌는지 (들어오면 +, 나가면 −).
  static int deltaFor(Txn t, String accountId) {
    if (t.cancelled) return 0;
    var d = 0;
    switch (t.type) {
      case TxType.income:
        if (t.accountId == accountId) d += t.net;
      case TxType.expense:
        if (t.accountId == accountId) d -= t.net;
      case TxType.transfer:
        if (t.accountId == accountId) d -= t.amount;
        if (t.toAccountId == accountId) d += t.amount;
    }
    return d;
  }

  /// 이 계좌의 내역을 오래된 순으로, 내역마다 그 뒤 잔액과 함께.
  List<AccountEntry> accountHistory(String accountId) {
    final a = accountById(accountId);
    final list =
        [
          for (final t in txns)
            if (t.accountId == accountId || t.toAccountId == accountId) t,
        ]..sort((x, y) {
          var c = x.date.compareTo(y.date);
          if (c != 0) return c;
          c = x.time.compareTo(y.time);
          return c != 0 ? c : x.createdAt.compareTo(y.createdAt);
        });
    var bal = a?.initial ?? 0;
    return [for (final t in list) AccountEntry(t, deltaFor(t, accountId), bal += deltaFor(t, accountId))];
  }

  // ---------- 쓴 금액으로 보여 주는 계좌 (다시 0부터 시작) ----------
  /// 토스·카카오페이 같은 결제 앱 (토스뱅크 같은 은행은 아니에요).
  static bool isPayApp(Account a) {
    final n = a.name.replaceAll(RegExp(r'\s'), '').toLowerCase();
    return a.group == AccountGroup.bank &&
        (n == '토스' || n == '페이코' || n.endsWith('페이') || n.endsWith('pay') || n.endsWith('월렛'));
  }

  /// 쌓인 총액 대신 보여 줄 금액. 잔액을 보는 계좌(통장·저축 등)면 null.
  /// - 결제일을 정한 카드: 아직 안 나간 카드값. 결제일이 지나면 그때 나간 이용 기간만큼 빠져요.
  /// - 결제일이 없는 카드, 결제 앱, 현금: 이번 달에 쓴 금액 (매월 1일에 다시 0).
  ///   현금·결제 앱에 ‘시작할 때 잔액’을 적어 뒀으면 잔액을 맞춰 쓰는 것이라 그대로 잔액으로 봐요.
  AccountSpend? spendOf(Account a) {
    if (a.group == AccountGroup.card && a.hasBill) {
      // 다음 결제일에 나갈 이용 기간의 첫날부터가 아직 안 나간 사용분
      final (from, _) = billPeriod(a.billStart, nextPayDate(a.payDay, today));
      return AccountSpend(spentOn(a.id, from, DateTime(9999)), unpaid: true);
    }
    final monthly = a.group == AccountGroup.card || ((a.group == AccountGroup.cash || isPayApp(a)) && a.initial <= 0);
    if (!monthly) return null;
    return AccountSpend(
      spentOn(a.id, DateTime(today.year, today.month), DateTime(today.year, today.month + 1, 0)),
      unpaid: false,
    );
  }

  /// 자산은 통장·저축 등의 잔액, 부채는 카드값과 마이너스 통장.
  /// 현금·결제 앱으로 쓴 돈은 이미 나간 돈이라 부채에 넣지 않아요.
  ({int assets, int debts}) netWorth() {
    final bal = balances();
    var a = 0, d = 0;
    for (final acc in accounts) {
      final spend = spendOf(acc);
      if (spend != null) {
        if (acc.group == AccountGroup.card) d += spend.amount;
        continue;
      }
      final v = bal[acc.id] ?? 0;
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

  Txn? txnById(String id) => _find(txns, (t) => t.id == id);
  Account? accountById(String id) => _find(accounts, (a) => a.id == id);
  Recurring? recurringById(String id) => _find(recurring, (r) => r.id == id);
  static T? _find<T>(List<T> l, bool Function(T) f) {
    for (final x in l) {
      if (f(x)) return x;
    }
    return null;
  }

  bool accountInUse(String id) =>
      txns.any((t) => t.accountId == id || t.toAccountId == id) ||
      recurring.any((r) => r.accountId == id || r.toAccountId == id);

  // ---------- 거래 ----------
  Future<void> saveTxn(Txn t) async {
    final i = txns.indexWhere((x) => x.id == t.id);
    // 나만 보기: 가족에게 보내지 않아요. 이미 올라간 내역을 숨기면 가족 쪽에서 지우라고 알려요 ([localData] 가 null)
    final secret = t.hidden && (i < 0 || txns[i].hidden);
    if (i >= 0) {
      txns[i] = t;
    } else {
      txns.add(t);
    }
    _sort();
    await store.saveTxn(t);
    if (!secret) _touch('txn', t.id);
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
    if (!t.hidden) _touch('txn', id);
    notifyListeners();
    return t;
  }

  // ---------- 원래 결제를 못 정한 취소 알림 ----------
  static const _cancelsKey = 'cancel.pending';
  List<PendingCancel> pendingCancels = [];
  List<PendingCancel> get openCancels => [
    for (final c in pendingCancels)
      if (!c.done) c,
  ];

  Future<List<PendingCancel>> _loadCancels() async {
    try {
      final s = await store.getSetting(_cancelsKey);
      if (s == null || s.isEmpty) return [];
      return [for (final m in jsonDecode(s) as List) PendingCancel.fromMap((m as Map).cast())];
    } catch (_) {
      return [];
    }
  }

  Future<void> _saveCancels() async {
    if (pendingCancels.length > 50) pendingCancels.removeRange(0, pendingCancels.length - 50);
    await store.setSetting(_cancelsKey, jsonEncode([for (final c in pendingCancels) c.toMap()]));
  }

  Future<void> addCancel(PendingCancel c) async {
    pendingCancels.add(c);
    await _saveCancels();
    notifyListeners();
  }

  Future<void> finishCancel(String id) async {
    pendingCancels = [for (final c in pendingCancels) c.id == id ? c.finish() : c];
    await _saveCancels();
    notifyListeners();
  }

  /// 밀어서 삭제: 바로 지우지 않고 잠깐 기다려요. 화면이 바뀌거나 스크롤해도 여기서 이어서 세요.
  static const deleteDelay = Duration(seconds: 3);
  final Map<String, Timer> _deleting = {};

  bool isDeleting(String id) => _deleting.containsKey(id);

  void scheduleDelete(String id) {
    if (_deleting.containsKey(id)) return;
    _deleting[id] = Timer(deleteDelay, () {
      _deleting.remove(id);
      deleteTxn(id);
    });
    notifyListeners();
  }

  /// [취소]: 원래대로.
  void cancelDelete(String id) {
    final t = _deleting.remove(id);
    if (t == null) return;
    t.cancel();
    notifyListeners();
  }

  @override
  void dispose() {
    for (final t in _deleting.values) {
      t.cancel();
    }
    super.dispose();
  }

  Future<void> restoreTxn(Txn t) async {
    txns.add(t);
    _sort();
    await store.saveTxn(t);
    if (!t.hidden) _touch('txn', t.id);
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
    _touch('recurring', r.id);
    await runRecurring();
    notifyListeners();
  }

  Future<void> deleteRecurring(String id) async {
    recurring.removeWhere((r) => r.id == id);
    await store.deleteRecurring(id);
    _touch('recurring', id);
    notifyListeners();
  }

  /// 날짜가 된 반복 거래를 기록으로 만들어요. 앱을 열 때마다 불려요.
  Future<int> runRecurring() async {
    var made = 0;
    for (var i = 0; i < recurring.length; i++) {
      var r = recurring[i];
      var guard = 0;
      while (!r.next.isAfter(today) && guard++ < 120) {
        // 같은 반복·같은 날짜는 어느 기기에서 만들어도 같은 id → 가족 기기끼리 겹치지 않아요.
        final id = '${r.id}-${dateKey(r.next)}';
        if (txnById(id) != null) {
          r = r.withNext(clampedDay(r.next.year, r.next.month + 1, r.day));
          continue;
        }
        final t = Txn(
          id: id,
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
        _touch('txn', t.id);
        made++;
        r = r.withNext(clampedDay(r.next.year, r.next.month + 1, r.day));
      }
      if (!identical(r, recurring[i])) {
        recurring[i] = r;
        await store.saveRecurring(r);
        _touch('recurring', r.id);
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
    _touch('account', a.id);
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
    _touch('account', id);
    notifyListeners();
    return true;
  }

  // ---------- 설정 ----------
  Future<void> setBudget(int v) async {
    budget = v;
    await store.setSetting('budget', '$v');
    _touch('setting', 'budget');
    notifyListeners();
  }

  // ---------- 동기화 ----------
  /// 이 기기의 기록을 서버 형식으로 (지워졌으면 null).
  Map<String, Object?>? localData(String kind, String id) => switch (kind) {
    'txn' => txnById(id)?.hidden == true ? null : txnById(id)?.toMap(),
    'account' => accountById(id)?.toMap(),
    'recurring' => recurringById(id)?.toMap(),
    'setting' when id == 'budget' => {'value': '$budget'},
    'setting' when id == 'categories' => _customCatsJson(),
    // 서버는 txn·account·recurring·setting 만 받아요 → 분류 기억은 setting 의 ‘catmem:가게’ 로
    'setting' when id.startsWith(catMemPrefix) =>
      catMemory[id.substring(catMemPrefix.length)] == null
          ? null
          : {'category': catMemory[id.substring(catMemPrefix.length)]},
    _ => null,
  };

  /// 지금 가진 모든 기록의 (kind, id) 목록. 새 가족 가계부에 처음 올릴 때 써요.
  List<(String, String)> allKeys() => [
    for (final a in accounts) ('account', a.id),
    for (final t in txns)
      if (!t.hidden) ('txn', t.id),
    for (final r in recurring) ('recurring', r.id),
    ('setting', 'budget'),
    if (customCategories.values.any((l) => l.isNotEmpty)) ('setting', 'categories'),
    for (final k in catMemory.keys) ('setting', '$catMemPrefix$k'),
  ];

  /// 서버에서 받은 기록을 반영해요. 여기서 바뀐 건 다시 서버로 보내지 않아요.
  Future<void> applyRemote(List<RemoteRecord> rows) async {
    if (rows.isEmpty) return;
    for (final r in rows) {
      final data = r.data;
      switch (r.kind) {
        case 'txn' when txnById(r.id)?.hidden == true:
          // 내가 숨긴 내역: 서버의 ‘지움’은 내가 보낸 것이라 그대로 두고, 가족이 고쳐서 다시 생겼으면 또 내려요
          if (!r.deleted && data != null) _touch('txn', r.id);
        case 'txn':
          txns.removeWhere((t) => t.id == r.id);
          if (r.deleted || data == null) {
            await store.deleteTxn(r.id);
          } else {
            final t = Txn.fromMap(data);
            txns.add(t);
            await store.saveTxn(t);
          }
        case 'account':
          final i = accounts.indexWhere((a) => a.id == r.id);
          if (r.deleted || data == null) {
            if (i >= 0) accounts.removeAt(i);
            await store.deleteAccount(r.id);
          } else {
            final a = Account.fromMap(data);
            if (i >= 0) {
              accounts[i] = a;
            } else {
              accounts.add(a);
            }
            await store.saveAccount(a);
          }
        case 'recurring':
          recurring.removeWhere((x) => x.id == r.id);
          if (r.deleted || data == null) {
            await store.deleteRecurring(r.id);
          } else {
            final x = Recurring.fromMap(data);
            recurring.add(x);
            await store.saveRecurring(x);
          }
        case 'setting' when r.id.startsWith(catMemPrefix):
          final k = r.id.substring(catMemPrefix.length);
          final c = data?['category'] as String?;
          if (r.deleted || c == null) {
            catMemory.remove(k);
          } else {
            catMemory[k] = c;
          }
          await _saveCatMemory();
        case 'setting' when r.id == 'categories':
          _setCustomCats(r.deleted ? null : data);
          await store.setSetting('categories', jsonEncode(_customCatsJson()));
        case 'setting':
          if (r.id == 'budget' && data != null) {
            budget = int.tryParse('${data['value']}') ?? budget;
            await store.setSetting('budget', '$budget');
          }
      }
    }
    accounts.sort((a, b) => a.sort.compareTo(b.sort));
    _sort();
    notifyListeners();
  }

  /// 저장소에서 다시 읽어요 (앱이 꺼져 있는 동안 백그라운드에서 기록된 것 반영).
  Future<void> reloadFromStore() async {
    txns = await store.loadTxns();
    accounts = (await store.loadAccounts())..sort((a, b) => a.sort.compareTo(b.sort));
    recurring = await store.loadRecurring();
    budget = int.tryParse(await store.getSetting('budget') ?? '') ?? budget;
    catMemory = await _loadCatMemory();
    await _loadCustomCats();
    pendingCancels = await _loadCancels();
    quiet = canHide && await store.getSetting(quietKey) == '1';
    _sort();
    notifyListeners();
  }

  // ---------- 직접 추가한 분류 ----------
  Map<String, Object?> _customCatsJson() => {
    for (final t in [TxType.expense, TxType.income])
      t.name: [
        for (final c in customCategories[t]!) {'name': c.name, 'color': c.color.toARGB32()},
      ],
  };

  void _setCustomCats(Map<String, Object?>? data) {
    for (final t in [TxType.expense, TxType.income]) {
      final list = (data?[t.name] as List?) ?? const [];
      customCategories[t] = [
        for (final m in list.cast<Map>())
          Category('${m['name']}', Color((m['color'] as num?)?.toInt() ?? customPalette.first.toARGB32())),
      ];
    }
  }

  Future<void> _loadCustomCats() async {
    try {
      final s = await store.getSetting('categories');
      _setCustomCats(s == null || s.isEmpty ? null : (jsonDecode(s) as Map).cast<String, Object?>());
    } catch (_) {
      _setCustomCats(null);
    }
  }

  Future<void> _saveCustomCats() async {
    await store.setSetting('categories', jsonEncode(_customCatsJson()));
    _touch('setting', 'categories');
    notifyListeners();
  }

  /// 분류를 추가해요. 이미 있는 이름이면 false.
  Future<bool> addCategory(TxType type, String name) async {
    final n = name.trim();
    if (n.isEmpty || type == TxType.transfer || categoriesFor(type).any((c) => c.name == n)) return false;
    final list = customCategories[type]!;
    list.add(Category(n, customPalette[list.length % customPalette.length]));
    await _saveCustomCats();
    return true;
  }

  /// 직접 추가한 분류를 지워요. 이미 이 분류로 적은 내역은 그대로 남아요.
  Future<void> removeCategory(TxType type, String name) async {
    customCategories[type]!.removeWhere((c) => c.name == name);
    await _saveCustomCats();
  }

  bool isCustomCategory(TxType type, String name) => customCategories[type]?.any((c) => c.name == name) ?? false;

  // ---------- 가게별 분류 기억 ----------
  Future<Map<String, String>> _loadCatMemory() async {
    try {
      return (jsonDecode(await store.getSetting('catMemory') ?? '{}') as Map).cast<String, String>();
    } catch (_) {
      return {};
    }
  }

  Future<void> _saveCatMemory() => store.setSetting('catMemory', jsonEncode(catMemory));

  /// 같은 가게로 보는 이름: 할부 꼬리표·띄어쓰기·대소문자를 무시해요.
  static String merchantKey(TxType type, String memo) {
    if (type == TxType.transfer) return '';
    final m = memo.replaceAll(RegExp(r'\(\d+개월\)'), '').replaceAll(RegExp(r'\s+'), '').toLowerCase();
    return m.isEmpty ? '' : '${type == TxType.income ? 'i' : 'e'}:$m';
  }

  /// 이 가게에 전에 고른 분류 (없으면 null).
  String? rememberedCategory(TxType type, String memo) {
    final k = merchantKey(type, memo);
    return k.isEmpty ? null : catMemory[k];
  }

  /// 사용자가 저장한 분류를 기억해요 (다음 결제부터 자동으로 이 분류).
  Future<void> rememberCategory(TxType type, String memo, String category) async {
    final k = merchantKey(type, memo);
    if (k.isEmpty || category.isEmpty || catMemory[k] == category) return;
    catMemory[k] = category;
    await _saveCatMemory();
    _touch('setting', '$catMemPrefix$k');
  }

  /// 가족 가계부에 참여할 때: 이 기기의 기록을 비우고 서버 것을 받을 준비.
  Future<void> wipeForJoin() async {
    await store.replaceAll(txns: [], accounts: [], recurring: []);
    await store.setSetting('sample', '0');
    budget = 0;
    await store.setSetting('budget', '0');
    catMemory = {};
    await _saveCatMemory();
    _setCustomCats(null);
    await store.setSetting('categories', '');
    await _reload(sample: false);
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
    pendingCancels = [];
    await _saveCancels();
    _sort();
    goToday();
  }

  // ---------- 내보내기 ----------
  String exportCsv() {
    String q(String s) => '"${s.replaceAll('"', '""')}"';
    final rows = ['날짜,시간,구분,분류,금액,계좌,받는 곳,메모,취소'];
    for (final t in txns) {
      rows.add(
        [
          dateKey(t.date),
          t.time,
          t.type.label,
          q(t.category),
          t.amount,
          q(accountName(t.accountId)),
          t.toAccountId == null ? '' : q(accountName(t.toAccountId)),
          q(t.memo),
          t.cancelled ? '취소됨' : (t.refunded > 0 ? '부분 취소 ${t.refunded}' : ''),
        ].join(','),
      );
    }
    return rows.join('\n');
  }
}

/// 카드 한 장의 이번 실적 기간 현황.
/// 다시 0부터 시작하는 계좌에 보여 줄 쓴 금액.
class AccountSpend {
  AccountSpend(this.amount, {required this.unpaid});
  final int amount;

  /// true 면 아직 안 나간 카드값, false 면 이번 달에 쓴 금액.
  final bool unpaid;

  String get label => unpaid ? '아직 안 나간 금액' : '이번 달 쓴 금액';
}

/// 카드 결제 예정: [payDate] 에 [start]~[end] 사용분 [amount] 원.
class CardBill {
  CardBill(this.account, this.payDate, this.start, this.end, this.amount, {required this.inProgress});
  final Account account;
  final DateTime payDate, start, end;
  final int amount;

  /// 이용 기간이 아직 안 끝났어요 (지금까지 사용분).
  final bool inProgress;
}

/// 계좌 내역 한 줄: 잔액 변화 [delta] 와 그 뒤 잔액 [balance].
class AccountEntry {
  AccountEntry(this.txn, this.delta, this.balance);
  final Txn txn;
  final int delta;
  final int balance;
}

class CardPerf {
  CardPerf(this.account, this.start, this.end, this.spent, this.daysLeft);
  final Account account;
  final DateTime start, end;
  final int spent;

  /// 오늘을 포함해 기간이 끝날 때까지 남은 날 수.
  final int daysLeft;

  int get min => account.perfMin;
  int get cap => account.perfCap;
  bool get met => min > 0 && spent >= min;
  int get remaining => min > 0 && spent < min ? min - spent : 0;
  bool get capReached => cap > 0 && spent >= cap;
}
