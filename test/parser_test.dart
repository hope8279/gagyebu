import 'package:flutter_test/flutter_test.dart';
import 'package:gagyebu/capture/parser.dart';

/// 카드사·은행에서 흔히 오는 형식의 예시 문구 (이름·금액은 예시).
void main() {
  final now = DateTime(2026, 12, 7, 20, 0);
  ParsedPayment p(String s) => parsePayment(s, now: now)!;

  void expectPay(String msg, PayKind kind, int amount, String merchant, String source, {DateTime? time}) {
    final r = parsePayment(msg, now: now);
    expect(r, isNotNull, reason: msg);
    expect(r!.kind, kind, reason: msg);
    expect(r.amount, amount, reason: msg);
    expect(r.merchant, merchant, reason: msg);
    expect(r.source, source, reason: msg);
    if (time != null) expect(r.time, time, reason: msg);
  }

  group('카드 승인 문자', () {
    test('신한카드 (한 줄)', () {
      expectPay(
        '[Web발신]\n신한카드(1234)승인 홍*동 12,500원(일시불)12/07 12:34 스타벅스 누적1,234,567원',
        PayKind.expense,
        12500,
        '스타벅스',
        '신한카드',
        time: DateTime(2026, 12, 7, 12, 34),
      );
      expect(p('신한카드(1234)승인 홍*동 12,500원(일시불)12/07 12:34 스타벅스 누적1,234,567원').cardDigits, '1234');
    });

    test('KB국민카드 (여러 줄)', () {
      expectPay(
        '[Web발신]\nKB국민카드1234승인\n홍*동님\n45,000원 일시불\n12/06 19:02\n교촌치킨 역삼점\n누적 812,300원',
        PayKind.expense,
        45000,
        '교촌치킨 역삼점',
        'KB국민카드',
        time: DateTime(2026, 12, 6, 19, 2),
      );
    });

    test('롯데카드', () {
      expectPay(
        '[Web발신]\n롯데카드 승인\n홍*동님\n8,900원 일시불\n12/07 08:15\nGS25 선릉점\n누적 512,000원',
        PayKind.expense,
        8900,
        'GS25 선릉점',
        '롯데카드',
      );
    });

    test('우리카드', () {
      expectPay(
        '[Web발신]\n우리카드(5678)승인\n홍*동님\n23,000원 일시불\n12/05 13:20\n김밥천국\n누적123,000원',
        PayKind.expense,
        23000,
        '김밥천국',
        '우리카드',
      );
    });

    test('하나카드 (할부)', () {
      final r = p('[Web발신]\n하나카드(9012)승인 홍*동님 1,200,000원 3개월 12/03 15:40 하이마트 누적2,345,000원');
      expect(r.kind, PayKind.expense);
      expect(r.amount, 1200000);
      expect(r.merchant, '하이마트');
      expect(r.source, '하나카드');
      expect(r.installment, 3);
    });

    test('NH농협카드', () {
      expectPay(
        '[Web발신]\nNH카드3*4*승인\n홍*동\n15,800원 일시불\n12/07 11:05\n카카오T택시\n총누적 341,000원',
        PayKind.expense,
        15800,
        '카카오T택시',
        'NH농협카드',
      );
      expect(p('NH카드3*4*승인\n홍*동\n15,800원 일시불\n12/07 11:05\n카카오T택시').cardDigits, '3*4*');
    });

    test('승인 취소', () {
      expectPay('[Web발신]\n신한카드(1234)승인취소 홍*동 12,500원 12/07 13:00 스타벅스', PayKind.cancel, 12500, '스타벅스', '신한카드');
    });
  });

  group('은행·간편결제 앱 알림', () {
    test('카카오뱅크 체크카드', () {
      expectPay('카카오뱅크\n체크카드 결제 12,000원 | 맘스터치', PayKind.expense, 12000, '맘스터치', '카카오뱅크');
    });

    test('카카오뱅크 입금', () {
      expectPay('[카카오뱅크] 홍*동(1234) 12/07 09:00 입금 500,000원 김철수 잔액 1,234,000원', PayKind.income, 500000, '김철수', '카카오뱅크');
    });

    test('토스뱅크 체크카드', () {
      expectPay('토스뱅크\n체크카드 9,900원 결제 | 쿠팡', PayKind.expense, 9900, '쿠팡', '토스뱅크');
    });

    test('토스 결제 (가게에서)', () {
      expectPay('토스\n올리브영에서 32,400원 결제했어요', PayKind.expense, 32400, '올리브영', '토스');
    });

    test('토스 입금', () {
      final r = p('토스\n홍길동님이 50,000원을 보냈어요. 입금 완료');
      expect(r.kind, PayKind.income);
      expect(r.amount, 50000);
    });
  });

  group('결제가 아닌 문자는 건너뛰어요', () {
    for (final s in [
      '[Web발신]\n[신한카드] 12월 결제예정금액은 812,300원입니다.',
      '[Web발신]\n(광고) 롯데카드 연말 이벤트 최대 50,000원 할인!',
      '[KB국민카드] 인증번호 [123456]를 입력해 주세요.',
      '오늘 저녁 7시에 만나요',
      '[하나카드] 12월 이용대금 명세서가 발송되었습니다. 청구금액 512,000원',
    ]) {
      test(s.split('\n').last, () => expect(parsePayment(s, now: now), isNull));
    }
  });

  test('누적 금액이 앞에 와도 결제 금액을 골라요', () {
    final r = p('KB국민카드 누적 812,300원\n홍*동님 45,000원 승인 12/06 19:02 교촌치킨');
    expect(r.amount, 45000);
  });

  test('연말에 받은 작년 12월 결제는 작년으로', () {
    final r = parsePayment('신한카드(1234)승인 홍*동 5,000원(일시불)12/31 23:50 GS25', now: DateTime(2027, 1, 1, 0, 10))!;
    expect(r.time, DateTime(2026, 12, 31, 23, 50));
  });

  test('분류 짐작', () {
    expect(guessCategory('스타벅스 역삼점', PayKind.expense), '카페·간식');
    expect(guessCategory('카카오T택시', PayKind.expense), '교통');
    expect(guessCategory('코레일 KTX', PayKind.expense), '교통');
    expect(guessCategory('KT 통신요금', PayKind.expense), '주거·통신');
    expect(guessCategory('교촌치킨', PayKind.expense), '식비');
    expect(guessCategory('CGV 강남', PayKind.expense), '문화·여가');
    expect(guessCategory('하이마트', PayKind.expense), '쇼핑');
    expect(guessCategory('동네 꽃집', PayKind.expense), '기타');
    expect(guessCategory('동네 꽃집', PayKind.expense, history: '경조사'), '경조사');
    expect(guessCategory('김철수', PayKind.income), '기타');
  });

  test('같은 결제는 같은 열쇠 (문자와 앱 알림 중복 방지)', () {
    final a = p('신한카드(1234)승인 홍*동 12,500원(일시불)12/07 12:34 스타벅스');
    final b = p('[Web발신]\n신한카드(1234)승인 홍*동 12,500원(일시불)12/07 12:34 스타벅스 누적1,234,567원');
    expect(a.dedupeKey, b.dedupeKey);
  });

  test('하나카드 앱 알림: 금액은 제목에, 가게는 / 로 나뉜 본문 맨 앞에', () {
    final now = DateTime(2026, 12, 9, 8);
    for (final (text, app) in [
      ('(결제) 3,000원\n동네우체국 / 신용(일시불,1*2*) / 12.09 07:50 / 누적이용금액 987,654원', 'com.hanaskcard.paycla'),
      ('동네우체국 / 신용(일시불,1*2*) / 12.09 07:50 / 누적이용금액 987,654원 (결제) 3,000원', '하나Pay'),
    ]) {
      final x = parsePayment(text, now: now, app: app)!;
      expect(x.amount, 3000, reason: text); // 누적 987,654원이 아니라
      expect(x.merchant, '동네우체국', reason: text); // ‘/’ 가 아니라
      expect(x.time, DateTime(2026, 12, 9, 7, 50));
      expect(x.source, '하나카드'); // 문자엔 없지만 보낸 앱으로
      expect(x.cardDigits, '1*2*');
    }
  });

  test('보낸 앱 이름·패키지로 카드사 알아내기', () {
    expect(sourceFromApp('신한 SOL페이'), '신한카드');
    expect(sourceFromApp('com.kbcard.cxh.appcard'), 'KB국민카드');
    expect(sourceFromApp('com.kakaobank.channel'), '카카오뱅크');
    expect(sourceFromApp('viva.republica.toss'), '토스');
    expect(sourceFromApp('com.google.android.apps.messaging'), '');
    // 문자에 카드사가 있으면 그게 먼저
    expect(
      parsePayment('신한카드(1234)승인 12,500원 12/07 12:34 스타벅스', now: DateTime(2026, 12, 9), app: '하나Pay')!.source,
      '신한카드',
    );
  });

  test('글자 없는 조각은 가게 이름이 아니에요', () {
    final x = parsePayment('국민카드 승인 5,000원 12/09 09:00 /', now: DateTime(2026, 12, 9, 10))!;
    expect(x.merchant, isNot('/'));
  });

  test('자동납부 알림: 대괄호 안의 요금 이름을 메모로', () {
    final x = parsePayment(
      '자동납부 요금 정상승인 안내\n[알뜰통신 요금 자동] 자동납부 요금 정상승인 안내 7,700원',
      now: DateTime(2026, 12, 9, 15),
      app: '하나Pay',
    )!;
    expect(x.amount, 7700);
    expect(x.merchant, '알뜰통신 요금');
    expect(guessCategory(x.merchant, x.kind), '주거·통신');
    expect(x.source, '하나카드');
    // 카드사 이름만 든 대괄호는 가게가 아니에요
    expect(parsePayment('[신한카드] 승인 12,000원 김밥천국', now: DateTime(2026, 12, 9))!.merchant, isNot('신한카드'));
  });

  test('₩ 표기 (삼성페이·지역화폐 앱 형식)', () {
    final now = DateTime(2026, 12, 7, 20);
    final a = parsePayment('결제 완료\n동네김밥에서 ₩8,000 결제했어요', now: now, app: 'Samsung Wallet com.samsung.android.spay')!;
    expect(a.amount, 8000);
    expect(a.merchant, '동네김밥');
    final b = parsePayment('[가짜화폐] 결제 승인 12,500 KRW 동네상회', now: now)!;
    expect(b.amount, 12500);
  });

  test('삼성 월렛 형식: 제목 ‘₩금액 결제 완료’, 본문 가게', () {
    final now = DateTime(2026, 12, 7, 9, 30);
    final p = parsePayment('₩8,000 결제 완료\n동네 김밥', now: now, app: 'com.samsung.android.spay')!;
    expect(p.amount, 8000);
    expect(p.merchant, '동네 김밥');
    expect(parsePayment('코인 10개 (≈₩ 137)가 기다려요\n오늘이 끝나기 전 체크인하세요', now: now), isNull);
  });

  test('회사 꼬리표·결제 수단이 붙은 가게 이름은 짧게', () {
    final now = DateTime(2026, 12, 7, 20);
    final a = parsePayment('(결제) 12,340원\n(주)동네상사_가짜페이 / 신용(일시불,1*2*) / 12.07 15:34 / 누적이용금액 987,654원', now: now)!;
    expect(a.merchant, '동네상사');
    expect(a.amount, 12340);
    final b = parsePayment('(결제) 5,000원\n주식회사 알뜰상회 / 신용(일시불,1*2*) / 12.07 15:34', now: now)!;
    expect(b.merchant, '알뜰상회');
    final c = parsePayment('(결제) 5,000원\n㈜동네마트_Npay / 신용(일시불,1*2*) / 12.07 15:34', now: now)!;
    expect(c.merchant, '동네마트');
  });

  test('적립·혜택 알림은 결제가 아니에요', () {
    final now = DateTime(2026, 12, 7, 22, 59);
    expect(parsePayment('123원 적립\n가짜페이 결제 혜택', now: now), isNull);
  });

  test('토스 알림: ‘카드 이름 · 가게(일시불)’ → 뒤가 가게, 앞은 카드', () {
    final now = DateTime(2026, 12, 7, 22, 59);
    const msg = '5,000원 결제 완료\n가짜 카드 · 동네상점(일시불)\n보너스 포인트 적립 가능';
    final p = parsePayment(msg, now: now, app: '토스 viva.republica.toss')!;
    expect(p.amount, 5000);
    expect(p.merchant, '동네상점');
    expect(p.cardName, '가짜 카드');
    expect(p.cardHint, '가짜 카드');
    // 다른 앱 알림에는 점 규칙을 쓰지 않아요
    final q = parsePayment(msg, now: now, app: 'com.example.other')!;
    expect(q.merchant, isNot('동네상점'));
    expect(q.cardName, isNull);
  });

  test('카드사 알림의 마스킹 번호는 카드 단서로', () {
    final now = DateTime(2026, 12, 7, 22, 59);
    final p = parsePayment('NH농협카드\nNH카드1*2*승인\n홍*동\n5,000원 일시불\n12/07 22:58\n(주)동네상사', now: now)!;
    expect(p.cardHint, '1*2*');
  });

  test('알림 종류 대괄호·기준 날짜는 가게가 아니고, 같은 이름이 두 번이면 하나만', () {
    ParsedPayment read(String status, String shop) => parsePayment(
      '우리카드 이용안내\n[ $status ]\n우리카드(1234)\n홍*동님\n8,900원\n12월07일 기준\n$shop',
      now: DateTime(2026, 12, 7, 20),
    )!;
    expect(read('취소완료', '동네몰(주)-동네몰(주)').merchant, '동네몰');
    expect(read('승인완료', '동네몰(주)-동네몰(주)').merchant, '동네몰');
    expect(read('승인완료', '동네몰(주)-동네몰(주)').kind, PayKind.expense);
    expect(read('부분취소완료', '동네몰-강남점').merchant, '동네몰-강남점');
  });

  test('관리비 납부 안내: 금액 앞의 ‘○월분 요금’이 메모, 납부 결과 문구는 메모가 아니에요', () {
    ParsedPayment read(String line) => parsePayment(
      '<제목:\u200e [NH카드]아파트관리비\u200e 정상승인\u200e 안내>\n[NH농협카드] 행복마을아파트 101동 202호\n$line\n카드 정상(승인)납부 완료.',
      now: DateTime(2026, 12, 7, 20),
    )!;
    final p = read('10월분 관리비 150,000원');
    expect((p.kind, p.amount, p.merchant, p.source), (PayKind.expense, 150000, '10월분 관리비', 'NH농협카드'));
    expect(guessCategory(p.merchant, p.kind), '주거·통신');
    expect(read('10월분 수도 요금 23,000원').merchant, '10월분 수도 요금');
    expect(read('150,000원').merchant, isNot(contains('납부')));
    // ‘월분’ 이 없는 보통 결제는 그대로
    expect(
      parsePayment('신한카드(1234)승인 홍*동 12,500원(일시불)12/07 12:34 동네납부상회', now: DateTime(2026, 12, 7, 20))!.merchant,
      '동네납부상회',
    );
  });
}
