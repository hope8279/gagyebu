import 'package:material_ui/material_ui.dart';

/// 거래 종류: 수입, 지출, 이체.
enum TxType {
  income('수입'),
  expense('지출'),
  transfer('이체');

  const TxType(this.label);
  final String label;
}

/// 계좌 묶음. 카드는 부채로 계산돼요.
enum AccountGroup {
  cash('현금'),
  bank('은행'),
  card('카드'),
  saving('저축'),
  invest('투자');

  const AccountGroup(this.label);
  final String label;
}

/// 날짜만 다루기 위한 도우미 (시간은 버림).
DateTime dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

/// ‘14:05’ 처럼 시:분.
String hhmm(DateTime d) => '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

String dateKey(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

DateTime parseDateKey(String s) =>
    DateTime(int.parse(s.substring(0, 4)), int.parse(s.substring(5, 7)), int.parse(s.substring(8, 10)));

class Txn {
  Txn({
    required this.id,
    required this.type,
    required DateTime date,
    required this.amount,
    this.category = '',
    required this.accountId,
    this.toAccountId,
    this.memo = '',
    int? createdAt,
    this.recurId,
    this.author = '',
    this.raw = '',
    this.checked = true,
    this.time = '',
    this.cancelled = false,
    this.refunded = 0,
    this.card = '',
    this.hidden = false,
  }) : date = dateOnly(date),
       createdAt = createdAt ?? DateTime.now().millisecondsSinceEpoch;

  final String id;
  final TxType type;
  final DateTime date;
  final int amount;
  final String category;
  final String accountId;
  final String? toAccountId;
  final String memo;
  final int createdAt;
  final String? recurId;

  /// 가족과 같이 쓸 때 누가 적었는지 (이름).
  final String author;

  /// 자동 기록된 원래 결제 문자·알림 (직접 적은 내역은 빈 문자열).
  final String raw;

  /// 자동 기록된 내역을 사람이 확인했는지. 직접 적은 내역은 항상 true.
  final bool checked;

  /// 결제 시각 ‘HH:mm’ (모르면 빈 문자열).
  final String time;

  /// 결제가 취소됐어요: 목록에는 줄을 그어 남기고, 합계·통계·잔액에서는 빼요.
  final bool cancelled;

  /// 부분 취소된 금액 (합계에는 [net] 만 들어가요).
  final int refunded;

  /// 어느 카드로 냈는지 알려 주는 단서 (알림의 마스킹 번호나 카드 상품 이름). 모르면 빈 문자열.
  /// 나중에 같은 카드사 카드를 여러 장 쓰게 되면 카드별로 나누는 데 써요.
  final String card;

  /// 나만 보기: 가족 가계부에 올리지 않고 이 기기에만 둬요.
  final bool hidden;

  /// 실제로 쓴 금액: 취소됐으면 0, 부분 취소됐으면 그만큼 뺀 금액.
  int get net => cancelled ? 0 : (amount - refunded).clamp(0, amount);

  Txn copyWith({
    TxType? type,
    DateTime? date,
    int? amount,
    String? category,
    String? accountId,
    String? toAccountId,
    String? memo,
    bool? checked,
    String? time,
    String? raw,
    bool? cancelled,
    int? refunded,
    String? card,
    bool? hidden,
  }) => Txn(
    id: id,
    type: type ?? this.type,
    date: date ?? this.date,
    amount: amount ?? this.amount,
    category: category ?? this.category,
    accountId: accountId ?? this.accountId,
    toAccountId: toAccountId ?? this.toAccountId,
    memo: memo ?? this.memo,
    createdAt: createdAt,
    recurId: recurId,
    author: author,
    raw: raw ?? this.raw,
    checked: checked ?? this.checked,
    time: time ?? this.time,
    cancelled: cancelled ?? this.cancelled,
    refunded: refunded ?? this.refunded,
    card: card ?? this.card,
    hidden: hidden ?? this.hidden,
  );

  Map<String, Object?> toMap() => {
    'id': id,
    'type': type.index,
    'date': dateKey(date),
    'amount': amount,
    'category': category,
    'account': accountId,
    'to_account': toAccountId,
    'memo': memo,
    'created': createdAt,
    'recur_id': recurId,
    'author': author,
    'raw': raw,
    'checked': checked ? 1 : 0,
    'time': time,
    'cancelled': cancelled ? 1 : 0,
    'refunded': refunded,
    'card': card,
    'hidden': hidden ? 1 : 0,
  };

  factory Txn.fromMap(Map<String, Object?> m) => Txn(
    id: m['id'] as String,
    type: TxType.values[m['type'] as int],
    date: parseDateKey(m['date'] as String),
    amount: m['amount'] as int,
    category: (m['category'] as String?) ?? '',
    accountId: m['account'] as String,
    toAccountId: m['to_account'] as String?,
    memo: (m['memo'] as String?) ?? '',
    createdAt: m['created'] as int?,
    recurId: m['recur_id'] as String?,
    author: (m['author'] as String?) ?? '',
    raw: (m['raw'] as String?) ?? '',
    checked: m['checked'] != 0 && m['checked'] != false,
    time: (m['time'] as String?) ?? '',
    cancelled: m['cancelled'] == 1 || m['cancelled'] == true,
    refunded: (m['refunded'] as num?)?.toInt() ?? 0,
    card: (m['card'] as String?) ?? '',
    hidden: m['hidden'] == 1 || m['hidden'] == true,
  );
}

class Account {
  Account({
    required this.id,
    required this.name,
    required this.group,
    this.initial = 0,
    this.sort = 0,
    this.perfMin = 0,
    this.perfCap = 0,
    this.perfStart = 1,
    this.payDay = 0,
    this.billStart = 1,
  });

  final String id;
  final String name;
  final AccountGroup group;

  /// 앱을 쓰기 시작할 때의 잔액. 카드는 갚아야 할 금액을 음수로 둬요.
  final int initial;
  final int sort;

  /// 카드 실적: 다음 달 혜택을 받으려면 이 기간에 최소 얼마를 써야 하는지 (0 이면 안 씀).
  final int perfMin;

  /// 카드 혜택 한도: 사용 금액 이만큼까지만 혜택이 적용돼요 (0 이면 안 씀).
  final int perfCap;

  /// 실적 기간이 시작하는 날 (1 이면 매월 1일~말일, 14 면 14일~다음 달 13일).
  final int perfStart;

  /// 카드 결제일 (매월 며칠에 카드값이 나가는지, 0 이면 안 씀).
  final int payDay;

  /// 카드 이용 기간이 시작하는 날 (1 이면 1일~말일 사용분, 18 이면 18일~다음 달 17일 사용분).
  final int billStart;

  bool get hasPerf => perfMin > 0 || perfCap > 0;
  bool get hasBill => payDay > 0;

  Account copyWith({
    String? name,
    AccountGroup? group,
    int? initial,
    int? perfMin,
    int? perfCap,
    int? perfStart,
    int? payDay,
    int? billStart,
  }) => Account(
    id: id,
    name: name ?? this.name,
    group: group ?? this.group,
    initial: initial ?? this.initial,
    sort: sort,
    perfMin: perfMin ?? this.perfMin,
    perfCap: perfCap ?? this.perfCap,
    perfStart: perfStart ?? this.perfStart,
    payDay: payDay ?? this.payDay,
    billStart: billStart ?? this.billStart,
  );

  Map<String, Object?> toMap() => {
    'id': id,
    'name': name,
    'grp': group.index,
    'initial': initial,
    'sort': sort,
    'perf_min': perfMin,
    'perf_cap': perfCap,
    'perf_start': perfStart,
    'pay_day': payDay,
    'bill_start': billStart,
  };

  factory Account.fromMap(Map<String, Object?> m) => Account(
    id: m['id'] as String,
    name: m['name'] as String,
    group: AccountGroup.values[m['grp'] as int],
    initial: m['initial'] as int,
    sort: (m['sort'] as int?) ?? 0,
    perfMin: (m['perf_min'] as num?)?.toInt() ?? 0,
    perfCap: (m['perf_cap'] as num?)?.toInt() ?? 0,
    perfStart: ((m['perf_start'] as num?)?.toInt() ?? 1).clamp(1, 28),
    payDay: ((m['pay_day'] as num?)?.toInt() ?? 0).clamp(0, 28),
    billStart: ((m['bill_start'] as num?)?.toInt() ?? 1).clamp(1, 28),
  );
}

/// 매월 같은 날 자동으로 들어가는 거래 (월세, 구독료, 급여 등).
class Recurring {
  Recurring({
    required this.id,
    required this.type,
    required this.amount,
    this.category = '',
    required this.accountId,
    this.toAccountId,
    this.memo = '',
    required this.day,
    required this.next,
  });

  final String id;
  final TxType type;
  final int amount;
  final String category;
  final String accountId;
  final String? toAccountId;
  final String memo;

  /// 매월 며칠 (1~31). 그 달에 없는 날이면 말일에 들어가요.
  final int day;

  /// 다음에 만들어질 날짜.
  final DateTime next;

  Recurring withNext(DateTime n) => Recurring(
    id: id,
    type: type,
    amount: amount,
    category: category,
    accountId: accountId,
    toAccountId: toAccountId,
    memo: memo,
    day: day,
    next: n,
  );

  Map<String, Object?> toMap() => {
    'id': id,
    'type': type.index,
    'amount': amount,
    'category': category,
    'account': accountId,
    'to_account': toAccountId,
    'memo': memo,
    'day': day,
    'next': dateKey(next),
  };

  factory Recurring.fromMap(Map<String, Object?> m) => Recurring(
    id: m['id'] as String,
    type: TxType.values[m['type'] as int],
    amount: m['amount'] as int,
    category: (m['category'] as String?) ?? '',
    accountId: m['account'] as String,
    toAccountId: m['to_account'] as String?,
    memo: (m['memo'] as String?) ?? '',
    day: m['day'] as int,
    next: parseDateKey(m['next'] as String),
  );
}

/// 해당 연·월의 [day]일. 그 달에 없는 날이면 말일.
DateTime clampedDay(int year, int month, int day) {
  final last = DateTime(year, month + 1, 0).day;
  return DateTime(year, month, day > last ? last : day);
}

class Category {
  const Category(this.name, this.color);
  final String name;
  final Color color;
}

const expenseCategories = [
  Category('식비', Color(0xFFE0663A)),
  Category('카페·간식', Color(0xFFB07A48)),
  Category('교통', Color(0xFF2B6CD4)),
  Category('주거·통신', Color(0xFF6B5BD6)),
  Category('생활용품', Color(0xFF1AA39A)),
  Category('쇼핑', Color(0xFFD64F8C)),
  Category('문화·여가', Color(0xFFD99A00)),
  Category('의료·건강', Color(0xFF3C9D4A)),
  Category('경조사', Color(0xFF8C6D5A)),
  Category('기타', Color(0xFF8A9096)),
];

const incomeCategories = [
  Category('급여', Color(0xFF00A862)),
  Category('부수입', Color(0xFF2B6CD4)),
  Category('용돈', Color(0xFFD99A00)),
  Category('이자', Color(0xFF6B5BD6)),
  Category('기타', Color(0xFF8A9096)),
];

const transferColor = Color(0xFF8A9096);

/// 직접 추가한 분류 (가족과 같이 써요). [Ledger] 가 채워요.
final customCategories = <TxType, List<Category>>{TxType.expense: [], TxType.income: []};

/// 직접 추가한 분류에 차례로 쓰는 색.
const customPalette = [
  Color(0xFF0091C2),
  Color(0xFFC2185B),
  Color(0xFF7CB342),
  Color(0xFF8E24AA),
  Color(0xFFF4511E),
  Color(0xFF00897B),
  Color(0xFF5D4037),
  Color(0xFF3949AB),
];

/// 기본 분류 + 직접 추가한 분류 (‘기타’는 늘 맨 끝).
List<Category> categoriesFor(TxType t) {
  final base = switch (t) {
    TxType.income => incomeCategories,
    TxType.expense => expenseCategories,
    TxType.transfer => const <Category>[],
  };
  final extra = customCategories[t] ?? const [];
  if (base.isEmpty || extra.isEmpty) return base;
  return [...base.take(base.length - 1), ...extra, base.last];
}

Color categoryColor(TxType t, String name) {
  for (final c in categoriesFor(t)) {
    if (c.name == name) return c.color;
  }
  return transferColor;
}

/// 원래 결제를 앱이 정하지 못한 취소 알림 (사용자가 골라요). 이 폰에만 저장해요.
class PendingCancel {
  PendingCancel({
    required this.id,
    required this.amount,
    required this.merchant,
    required this.day,
    required this.raw,
    this.accountId,
    this.done = false,
  });
  final String id;
  final int amount;
  final String merchant;

  /// 취소 알림의 날짜.
  final DateTime day;
  final String raw;

  /// 알림에서 알아낸 카드 계좌 (모르면 null).
  final String? accountId;

  /// 골랐거나 무시했어요 (같은 알림이 또 오면 다시 묻지 않으려고 남겨 둬요).
  final bool done;

  PendingCancel finish() =>
      PendingCancel(id: id, amount: amount, merchant: merchant, day: day, raw: raw, accountId: accountId, done: true);

  Map<String, Object?> toMap() => {
    'id': id,
    'amount': amount,
    'merchant': merchant,
    'day': day.toIso8601String(),
    'raw': raw,
    'account': accountId,
    'done': done,
  };

  factory PendingCancel.fromMap(Map<String, Object?> m) => PendingCancel(
    id: m['id'] as String,
    amount: (m['amount'] as num).toInt(),
    merchant: (m['merchant'] as String?) ?? '',
    day: DateTime.parse(m['day'] as String),
    raw: (m['raw'] as String?) ?? '',
    accountId: m['account'] as String?,
    done: m['done'] == true,
  );
}
