import '../models/models.dart';

enum PayKind { expense, income, cancel }

/// 카드 결제·은행 입출금 알림을 읽은 결과.
class ParsedPayment {
  ParsedPayment({
    required this.kind,
    required this.amount,
    required this.merchant,
    required this.time,
    required this.source,
    this.cardDigits,
    this.installment,
    this.cardName,
    this.posted = false,
    required this.raw,
  });

  final PayKind kind;
  final int amount;

  /// 가게 이름 (입금이면 보낸 사람).
  final String merchant;
  final DateTime time;

  /// 카드사·은행 이름 (예: 신한카드, 카카오뱅크). 모르면 빈 문자열.
  final String source;
  final String? cardDigits;

  /// 할부 개월 수 (일시불이면 null).
  final int? installment;

  /// 카드 상품 이름 (예: 토스 알림의 ‘카드 이름 · 가게’ 앞쪽). 모르면 null.
  final String? cardName;

  /// 결제 순간이 아니라 나중에 오는 알림: ‘매출접수’, 그리고 시각 없이 ‘12월07일 기준’ 만 있는 취소.
  /// 이미 다른 알림으로 처리한 것일 수 있어서 같은 결제·취소를 먼저 찾아봐요.
  final bool posted;

  /// 어느 카드인지 알려 주는 단서: 마스킹 번호(1*2*, 1234) 또는 카드 상품 이름.
  String get cardHint => cardDigits ?? cardName ?? '';
  final String raw;

  /// 같은 결제가 문자와 앱 알림으로 두 번 와도 하나로 보기 위한 열쇠.
  /// 매출접수는 여러 건이 한꺼번에 올 수 있어서 가게 이름과 카드까지 봐요.
  String get dedupeKey =>
      '${kind.name}|$amount|${time.year}-${time.month}-${time.day} ${time.hour}:${time.minute}'
      '${posted ? '|posted|$merchant|$source|$cardHint' : ''}';

  @override
  String toString() => '$kind $amount "$merchant" $time $source';
}

/// 카드사·은행 이름. 앞에 있을수록 먼저 찾아요 (예: ‘KB국민’ 이 ‘국민’ 보다 먼저).
const _sources = [
  ('카카오뱅크', '카카오뱅크'),
  ('카카오페이', '카카오페이'),
  ('토스뱅크', '토스뱅크'),
  ('토스', '토스'),
  ('KB국민', 'KB국민카드'),
  ('국민카드', 'KB국민카드'),
  ('KB', 'KB국민카드'),
  ('신한', '신한카드'),
  ('롯데', '롯데카드'),
  ('우리', '우리카드'),
  ('하나', '하나카드'),
  ('NH', 'NH농협카드'),
  ('농협', 'NH농협카드'),
  ('삼성', '삼성카드'),
  ('현대', '현대카드'),
  ('BC', 'BC카드'),
  ('비씨', 'BC카드'),
  ('IBK', 'IBK기업'),
  ('기업', 'IBK기업'),
  ('씨티', '씨티카드'),
];

final _amountRe = RegExp(r'(\d{1,3}(?:,\d{3})+|\d+)\s*원');
final _timeRe = RegExp(r'(\d{1,2})[/.\-월]\s?(\d{1,2})일?\s*(\d{1,2}):(\d{2})');
final _digitsRe = RegExp(r'\((\d{4})\)|(\d)\*(\d)\*|\*(\d{3,4})\b|(\d{4})\s*(?=승인|결제|사용)');
final _postedRe = RegExp(r'매출\s*(취소\s*)?접수');
final _postedDateRe = RegExp(r'\(?\s*(\d{1,2})월\s*(\d{1,2})일\s*기준\s*\)?');

/// 한 줄이 통째로 ‘12월07일 기준’.
final _dateLineRe = RegExp(r'^\s*\(?\s*\d{1,2}월\s*\d{1,2}일\s*기준\s*\)?\s*$', multiLine: true);

/// ‘[ 취소완료 ]’, ‘[승인완료]’ 처럼 알림 종류만 적힌 대괄호 안 글.
final _statusRe = RegExp(r'^\s*(전체|부분)?\s*((승인|취소|결제|사용|이용|매출|접수|완료|안내|거절)\s*)+$');
final _installRe = RegExp(r'(\d{1,2})\s*개월');

/// 금액 바로 앞에 이런 말이 있으면 결제 금액이 아니에요 (누적, 잔액 등).
const _notAmountBefore = ['누적', '잔액', '한도', '잔여', '포인트', '적립', '가능'];

const _noise = ['[Web발신]', '[web발신]', '(광고)'];

/// 문자·알림 한 건을 읽어요. 결제나 입출금이 아니면 null.
///
/// [app] 은 알림을 보낸 앱 이름이나 패키지 (예: ‘하나Pay’, com.hanaskcard...).
/// 문자 안에 카드사 이름이 없을 때 어느 카드인지 알아내는 데 써요.
/// ‘₩12,500’, ‘12,500 KRW’, ‘KRW 12,500’ 같은 표기를 ‘12,500원’으로 (삼성페이 등).
String normalizeWon(String s) => s
    .replaceAllMapped(RegExp(r'(?:₩|￦|KRW)\s*(\d[\d,]*)'), (m) => '${m[1]}원')
    .replaceAllMapped(RegExp(r'(\d[\d,]*)\s*KRW'), (m) => '${m[1]}원');

ParsedPayment? parsePayment(String text, {required DateTime now, String app = ''}) {
  var t = text;
  for (final n in _noise) {
    t = t.replaceAll(n, ' ');
  }
  t = normalizeWon(t.replaceAll('\r', '')).trim();
  if (t.isEmpty || t.contains('(광고)')) return null;

  // 종류
  final posted = _postedRe.hasMatch(t) || (t.contains('취소') && _dateLineRe.hasMatch(t) && !_timeRe.hasMatch(t));
  final PayKind kind;
  if (RegExp(r'취소').hasMatch(t)) {
    kind = PayKind.cancel;
  } else if (RegExp(r'입금|받았|들어왔').hasMatch(t) && !t.contains('입금예정')) {
    kind = PayKind.income;
  } else if (posted || RegExp(r'승인|결제|사용|출금|이체|지급').hasMatch(t)) {
    kind = PayKind.expense;
  } else {
    return null;
  }
  // 결제 예정·청구 안내·한도 안내 같은 건 실제 결제가 아니에요
  if (RegExp(r'결제\s*예정|청구|납부\s*안내|명세서|한도\s*(상향|안내)|인증번호').hasMatch(t)) return null;

  // 금액
  int? amount;
  for (final m in _amountRe.allMatches(t)) {
    var before = t.substring(m.start < 12 ? 0 : m.start - 12, m.start);
    final sep = before.lastIndexOf(RegExp(r'[/|｜\n]'));
    if (sep >= 0) before = before.substring(sep + 1);
    if (_notAmountBefore.any(before.contains)) continue;
    // ‘451원 적립’, ‘300원 캐시백’ 처럼 받은 혜택은 결제 금액이 아니에요
    // 단, ‘9,000원 캐시백적립 900원’ 처럼 혜택 말 뒤에 금액이 또 오면 그 말은 뒤 금액의 이름이에요
    final after = t.substring(m.end, m.end + 14 > t.length ? t.length : m.end + 14);
    if (RegExp(r'^\s*(적립|캐시백|포인트|리워드|페이백)').hasMatch(after) &&
        !RegExp(r'^\s*(적립|캐시백|포인트|리워드|페이백)+\s*\d').hasMatch(after)) {
      continue;
    }
    amount = int.tryParse(m.group(1)!.replaceAll(',', ''));
    if (amount != null && amount > 0) break;
  }
  if (amount == null || amount <= 0) return null;

  // 날짜·시각 (연도는 없으니 가장 가까운 과거로)
  var time = now;
  final tm = _timeRe.firstMatch(t);
  if (tm != null) {
    final mo = int.parse(tm.group(1)!), d = int.parse(tm.group(2)!);
    final h = int.parse(tm.group(3)!), mi = int.parse(tm.group(4)!);
    if (mo >= 1 && mo <= 12 && d >= 1 && d <= 31) {
      var y = now.year;
      if (DateTime(y, mo, d).isAfter(now.add(const Duration(days: 1)))) y--;
      time = DateTime(y, mo, d, h, mi);
    }
  }
  // 매출접수: ‘(12월07일기준)’ 은 날짜만 있어서 시각은 알림이 온 때로
  final pd = posted && tm == null ? _postedDateRe.firstMatch(t) : null;
  if (pd != null) {
    final mo = int.parse(pd.group(1)!), d = int.parse(pd.group(2)!);
    if (mo >= 1 && mo <= 12 && d >= 1 && d <= 31) {
      var y = now.year;
      if (DateTime(y, mo, d).isAfter(now.add(const Duration(days: 1)))) y--;
      time = DateTime(y, mo, d, now.hour, now.minute);
    }
  }

  // 카드사·은행
  var source = '';
  for (final (key, name) in _sources) {
    // ‘삼성’만으로는 삼성카드인지 몰라요 (삼성스토어 같은 가게 이름). ‘삼성카드’, ‘삼성1234승인’ 일 때만
    if (key == '삼성' && !RegExp(r'삼성(카드|\s?\d)').hasMatch(t)) continue;
    if (t.contains(key)) {
      source = name;
      break;
    }
  }

  if (source.isEmpty && app.isNotEmpty) source = sourceFromApp(app);

  String? digits;
  final dm = _digitsRe.firstMatch(t);
  if (dm != null) {
    digits = dm.group(1) ?? (dm.group(2) != null ? '${dm.group(2)}*${dm.group(3)}*' : (dm.group(4) ?? dm.group(5)));
  }

  int? installment;
  final im = _installRe.firstMatch(t);
  if (im != null) installment = int.parse(im.group(1)!);

  // 토스 알림: ‘카드 이름 · 가게(일시불)’ → 앞은 카드, 뒤는 가게 (다른 앱 알림에는 쓰지 않아요)
  String? merchant, cardName;
  if (_isToss(app)) {
    for (final line in t.split('\n')) {
      if (_amountRe.hasMatch(line)) continue;
      final parts = line.split(RegExp(r'\s*[·•]\s*'));
      if (parts.length < 2) continue;
      final m = _clean(parts.last);
      if (m.isEmpty) continue;
      merchant = m;
      final c = parts.first.trim();
      if (c.isNotEmpty) cardName = c;
      break;
    }
  }

  // ‘12월07일 기준’ 줄은 가게가 아니에요. 매출접수의 가게 뒤 ‘-123456’ 은 고객번호예요
  if (posted) {
    merchant ??= _merchant(t.replaceAll(_postedDateRe, ' '), tm).replaceAll(RegExp(r'\s*-\s*\d+$'), '').trim();
  }
  merchant ??= _merchant(t.replaceAll(_dateLineRe, ' '), tm);

  return ParsedPayment(
    kind: kind,
    amount: amount,
    merchant: _once(merchant),
    time: time,
    source: source,
    cardDigits: digits,
    installment: installment,
    cardName: cardName,
    posted: posted,
    raw: text,
  );
}

/// ‘동네몰-동네몰’ 처럼 같은 이름이 두 번이면 하나만.
String _once(String m) {
  final p = RegExp(r'^(.+?)\s*-\s*(.+)$').firstMatch(m);
  return p != null && p.group(1)!.trim() == p.group(2)!.trim() ? p.group(1)!.trim() : m;
}

bool _isToss(String app) {
  final a = app.toLowerCase();
  return a.contains('toss') || app.contains('토스');
}

String _merchant(String t, RegExpMatch? tm) {
  // 0) ‘10월분 관리비 150,000원’ 처럼 금액 앞에 요금 이름
  final bill = RegExp(r'(\d{1,2}월분\s*[가-힣A-Za-z·]+(?: [가-힣A-Za-z·]+)?)\s*[\d,]+\s*원').firstMatch(t);
  if (bill != null) {
    final c = _clean(bill.group(1)!.replaceAll(RegExp(r'\s*금액$'), ''));
    if (c.isNotEmpty) return c;
  }
  String? pick;
  // 1) ‘| 가게’ 또는 ‘· 가게’ 형식 (은행 앱 알림)
  final bar = RegExp(r'[|｜]\s*([^|｜\n]+)$')
      .firstMatch(t.split('\n').firstWhere((l) => l.contains('|') || l.contains('｜'), orElse: () => ''));
  if (bar != null) pick = bar.group(1);
  // 1-2) ‘가게 / 신용(일시불) / 12.09 07:50 / 누적…’ 처럼 / 로 나뉜 알림
  if (pick == null) {
    for (final line in t.split('\n')) {
      if (!line.contains('/') || line.split('/').length < 3) continue;
      for (final part in line.split('/')) {
        final c = _clean(part);
        if (c.isEmpty || _amountRe.hasMatch(part) || _timeRe.hasMatch(part) || _isCardInfo(c)) continue;
        pick = c;
        break;
      }
      if (pick != null) break;
    }
  }
  // 2) 시각 바로 뒤 (카드사 문자 대부분)
  if (pick == null && tm != null) {
    final rest = t.substring(tm.end);
    for (final line in rest.split('\n')) {
      final c = _clean(line);
      if (c.isNotEmpty) {
        pick = c;
        break;
      }
    }
  }
  // 2-2) ‘[알뜰통신 요금 자동] 자동납부 …’ 처럼 대괄호 안에 가게·요금 이름
  if (pick == null || _clean(pick).isEmpty) {
    for (final m in RegExp(r'\[([^\]\n]{2,30})\]').allMatches(t)) {
      final inside = m.group(1)!;
      if (RegExp(r'[Ww]eb발신|광고|알림').hasMatch(inside) || _statusRe.hasMatch(inside) || _isCardInfo(inside)) continue;
      final c = _clean(inside.replaceAll(RegExp(r'\s*(자동이체|자동납부|자동)$'), ''));
      if (c.isNotEmpty) {
        pick = c;
        break;
      }
    }
  }
  // 3) ‘가게에서 12,000원’ 또는 ‘12,000원 결제 가게’
  if (pick == null || _clean(pick).isEmpty) {
    final at = RegExp(r'([^\s\n]+)에서\s').firstMatch(t);
    if (at != null) pick = at.group(1);
  }
  if (pick == null || _clean(pick).isEmpty) {
    final after = RegExp(r'원\s*(?:결제|승인|사용|출금|입금)?\s*([^\n]+)').firstMatch(t);
    if (after != null && !_payStatusRe.hasMatch(after.group(1)!)) pick = after.group(1);
  }
  // 4) 여러 줄이면 금액·시각·이름·누적·광고 문구가 아닌 줄
  if (pick == null || _clean(pick).isEmpty) {
    for (final line in t.split('\n').reversed) {
      final c = _clean(line);
      if (c.isNotEmpty &&
          !_amountRe.hasMatch(line) &&
          !_looksLikeHeader(line) &&
          !_isPromo(line) &&
          !_payStatusRe.hasMatch(line)) {
        pick = c;
        break;
      }
    }
  }
  return _clean(pick ?? '');
}

/// ‘카드 정상(승인)납부 완료.’, ‘납부되었습니다’ 처럼 결과만 적힌 줄.
final _payStatusRe = RegExp(r'^\s*(카드|자동|정상|승인|이체|[()\s])*납부[가\s]*(완료|되었|됐)');

/// ‘보너스 포인트 적립 가능’, ‘결제 혜택’ 같은 안내·광고 문구.
bool _isPromo(String s) => RegExp(r'적립|혜택|포인트|쿠폰|이벤트|가능|받으세요|확인하세요').hasMatch(s);

/// ‘신용(일시불,1*2*)’, ‘체크’, ‘하나카드’ 같은 카드 정보 조각.
bool _isCardInfo(String s) =>
    RegExp(r'신용|체크|일시불|할부|개월|\*|승인|결제|누적|잔액').hasMatch(s) || RegExp(r'(카드|뱅크|은행|페이|Pay)\s*$').hasMatch(s.trim());

bool _looksLikeHeader(String l) => RegExp(r'카드|뱅크|은행|승인|결제|님$|\*').hasMatch(l) || _timeRe.hasMatch(l);

String _clean(String s) {
  var c = s;
  // 누적·잔액 등 뒤쪽 정보는 버려요
  final cut = RegExp(r'(총?누적|잔액|잔여|한도|적립|포인트)').firstMatch(c);
  if (cut != null) c = c.substring(0, cut.start);
  // 회사 꼬리표: ‘(주)’, ‘㈜’, ‘주식회사’, 그리고 ‘가게_OO페이’ 처럼 붙은 결제 수단
  c = c
      .replaceAll(RegExp(r'\((주|유|사|재)\)|㈜|주식회사'), ' ')
      .replaceAllMapped(RegExp(r'([가-힣A-Za-z0-9)])_\S*(페이|[Pp]ay|PAY)(?=\s|/|$)'), (m) => m[1]!);
  c = c
      .replaceAll(RegExp(r'\(?일시불\)?|\(?\d{1,2}\s*개월\)?|체크카드|신용카드'), ' ')
      .replaceAll(RegExp(r'[\d,]+\s*원'), ' ')
      // ‘결제 완료’, ‘완료’ 같은 상태 말은 가게 이름이 아니에요 (삼성 월렛 ‘₩8,000 결제 완료’)
      .replaceAll(RegExp(r'^\s*((결제|승인|사용|출금|입금)\s*)?완료\s*'), '')
      .replaceAll(RegExp(r'^\s*(결제|승인|사용|출금|입금)\s*'), '')
      .replaceAll(RegExp(r'\s*(결제|승인|사용)\s*$'), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  c = c
      .replaceAll(RegExp(r'\((결제|승인|사용|출금|입금)\)'), ' ')
      .replaceAll(RegExp(r'^[\s/|｜·:,\-\]\[()]+|[\s/|｜·:,\-\[(]+$'), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  if (c.endsWith('님')) return '';
  // 글자가 하나도 없으면 (예: ‘/’) 가게 이름이 아니에요
  if (!RegExp(r'[가-힣A-Za-z]').hasMatch(c)) return '';
  return c;
}

/// 알림을 보낸 앱 이름·패키지로 카드사·은행을 짐작해요. 모르면 빈 문자열.
String sourceFromApp(String app) {
  // 삼성 월렛·삼성페이는 결제 수단일 뿐, 어느 카드인지 알려 주지 않아요 (네이버페이처럼)
  final low = app.toLowerCase();
  if (low.contains('spay') ||
      low.contains('wallet') ||
      low.contains('samsung pay') ||
      app.contains('월렛') ||
      app.contains('삼성페이')) {
    return '';
  }
  for (final (key, name) in _sources) {
    if (app.contains(key)) return name;
  }
  final a = app.toLowerCase();
  const pkgs = [
    ('kakaobank', '카카오뱅크'),
    ('kakaopay', '카카오페이'),
    ('tossbank', '토스뱅크'),
    ('toss', '토스'),
    ('kbcard', 'KB국민카드'),
    ('kbstar', 'KB국민카드'),
    ('kbpay', 'KB국민카드'),
    ('shinhan', '신한카드'),
    ('shcard', '신한카드'),
    ('lotte', '롯데카드'),
    ('woori', '우리카드'),
    ('hana', '하나카드'),
    ('nonghyup', 'NH농협카드'),
    ('nhallone', 'NH농협카드'),
    ('nh.', 'NH농협카드'),
    ('samsungcard', '삼성카드'),
    ('hyundaicard', '현대카드'),
    ('bccard', 'BC카드'),
  ];
  for (final (key, name) in pkgs) {
    if (a.contains(key)) return name;
  }
  return '';
}

/// 가게 이름으로 분류를 짐작해요. [history] 는 같은 가게의 지난 분류 (있으면 그걸 써요).
String guessCategory(String merchant, PayKind kind, {String? history}) {
  if (history != null) return history;
  if (kind == PayKind.income) return merchant.contains('이자') ? '이자' : (merchant.contains('급여') ? '급여' : '기타');
  final m = merchant.toUpperCase();
  bool any(List<String> ks) => ks.any((k) => m.contains(k.toUpperCase()));
  if (any([
    '스타벅스',
    '커피',
    '카페',
    '이디야',
    '투썸',
    '메가MGC',
    '빽다방',
    '컴포즈',
    '폴바셋',
    '할리스',
    '베이커리',
    '파리바게뜨',
    '뚜레쥬르',
    'GS25',
    'CU',
    '세븐일레븐',
    '이마트24',
    '편의점',
    '배스킨',
    '던킨',
  ])) {
    return '카페·간식';
  }
  if (any([
    '택시',
    '카카오T',
    '카카오모빌리티',
    '버스',
    '지하철',
    '코레일',
    'SRT',
    '티머니',
    '주유',
    '칼텍스',
    'S-OIL',
    'SK에너지',
    '오일',
    '주차',
    '하이패스',
    '고속도로',
  ])) {
    return '교통';
  }
  if (any(['하이마트', '전자랜드', '삼성스토어', '애플스토어'])) return '쇼핑';
  if (any([
    '배달의민족',
    '배민',
    '우아한형제들',
    '요기요',
    '쿠팡이츠',
    '식당',
    '김밥',
    '치킨',
    '피자',
    '맥도날드',
    '버거',
    '롯데리아',
    '서브웨이',
    '이마트',
    '홈플러스',
    '롯데마트',
    '마트',
    '컬리',
    '정육',
    '반찬',
    '국밥',
    '분식',
    '한식',
    '중식',
    '일식',
    '고기',
  ])) {
    return '식비';
  }
  if (any(['병원', '의원', '약국', '치과', '한의원', '안과', '피부과', '정형외과', '내과', '소아과'])) return '의료·건강';
  if (any([
    'CGV',
    '메가박스',
    '롯데시네마',
    '넷플릭스',
    'NETFLIX',
    '유튜브',
    'YOUTUBE',
    '멜론',
    '스포티파이',
    '티빙',
    '왓챠',
    '디즈니',
    '교보문고',
    '예스24',
    '알라딘',
    '노래',
    'PC방',
    '볼링',
    '헬스',
  ])) {
    return '문화·여가';
  }
  if (any(['SKT', 'SK텔레콤', 'KT', 'LG유플러스', 'U+', '관리비', '전기', '가스', '수도', '통신', '브로드밴드'])) return '주거·통신';
  if (any(['다이소', '올리브영', '생활', '세탁', '철물', '우체국', '택배'])) return '생활용품';
  if (any(['쿠팡', '네이버페이', '11번가', 'G마켓', '옥션', 'SSG', '무신사', '지그재그', '에이블리', '백화점', '아울렛', '유니클로', 'ZARA'])) {
    return '쇼핑';
  }
  return '기타';
}

/// 읽은 결제를 가계부 내역으로. [accountFor] 는 카드사 이름으로 계좌 id 를 찾아 줘요.
Txn paymentToTxn(
  ParsedPayment p, {
  required String id,
  required String accountId,
  required String category,
  String author = '',
  bool checked = true,
}) => Txn(
  id: id,
  type: p.kind == PayKind.income ? TxType.income : TxType.expense,
  date: p.time,
  amount: p.amount,
  category: category,
  accountId: accountId,
  memo: p.installment != null && p.installment! > 1 ? '${p.merchant} (${p.installment}개월)' : p.merchant,
  author: author,
  raw: cleanRaw(p.raw),
  checked: checked,
  time: hhmm(p.time),
  card: p.cardHint,
);

/// 보여 주기 좋게: [Web발신] 같은 꼬리표와 빈 줄을 빼요.
String cleanRaw(String s) =>
    s.replaceAll(RegExp(r'\[[Ww]eb발신\]'), '').split('\n').map((l) => l.trim()).where((l) => l.isNotEmpty).join('\n');
