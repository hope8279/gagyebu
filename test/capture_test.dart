import 'package:flutter_test/flutter_test.dart';
import 'package:gagyebu/capture/capture.dart';
import 'package:gagyebu/data/store.dart';
import 'package:gagyebu/models/models.dart';
import 'package:gagyebu/state/ledger.dart';

void main() {
  final now = DateTime(2026, 12, 7, 20);

  Future<(Ledger, Capturer)> setup() async {
    final l = Ledger(MemoryStore(), clock: () => now);
    await l.load();
    await l.clearAll();
    return (l, Capturer(l));
  }

  const shinhan = '[Web발신]\n신한카드(1234)승인 홍*동 12,500원(일시불)12/07 12:34 스타벅스 누적1,234,567원';

  test('카드 문자 → 지출 내역, 카드 계좌는 자동으로 만들어요', () async {
    final (l, c) = await setup();
    final r = await c.handleText(shinhan, now: now);
    expect(r.outcome, CaptureOutcome.added);
    final t = l.txns.single;
    expect(t.amount, 12500);
    expect(t.memo, '스타벅스');
    expect(t.category, '카페·간식');
    expect(t.date, DateTime(2026, 12, 7));
    expect(l.accountName(t.accountId), '신한카드');
    expect(l.accountById(t.accountId)!.group, AccountGroup.card);

    // 같은 카드는 같은 계좌로
    await c.handleText('신한카드(1234)승인 홍*동 8,000원(일시불)12/07 18:00 교보문고', now: now);
    expect(l.txns.map((t) => t.accountId).toSet().length, 1);
  });

  test('문자와 앱 알림으로 같은 결제가 두 번 와도 한 번만', () async {
    final (l, c) = await setup();
    await c.handleText(shinhan, now: now);
    final r = await c.handleText('신한카드(1234)승인 홍*동 12,500원(일시불)12/07 12:34 스타벅스', now: now);
    expect(r.outcome, CaptureOutcome.duplicate);
    expect(l.txns.length, 1);
  });

  test('승인 취소 문자는 원래 결제를 ‘취소됨’으로 남기고 합계에서 빼요', () async {
    final (l, c) = await setup();
    await c.handleText(shinhan, now: now);
    expect(l.monthExpense, 12500);
    final r = await c.handleText('[Web발신]\n신한카드(1234)승인취소 홍*동 12,500원 12/07 13:00 스타벅스', now: now);
    expect(r.outcome, CaptureOutcome.cancelled);
    final t = l.txns.single;
    expect(t.cancelled, isTrue);
    expect(t.raw, contains('승인취소'));
    expect(l.monthExpense, 0);
    expect(l.byCategory(l.month, TxType.expense), isEmpty);
    expect(l.toReview, isEmpty);
    // 같은 취소 문자가 또 와도(다른 경로) 이미 취소된 결제는 다시 건드리지 않아요
    final r2 = await c.handleText('신한카드(1234)승인취소 홍*동 12,500원 12/07 13:01 스타벅스', now: now);
    expect(r2.outcome, CaptureOutcome.duplicate);
    expect(l.openCancels, isEmpty);
  });

  test('입금 알림 → 수입, 은행 계좌', () async {
    final (l, c) = await setup();
    await c.handleText('[카카오뱅크] 홍*동(1234) 12/07 09:00 입금 500,000원 김철수 잔액 1,234,000원', now: now);
    final t = l.txns.single;
    expect(t.type, TxType.income);
    expect(l.accountById(t.accountId)!.group, AccountGroup.bank);
    expect(l.accountName(t.accountId), '카카오뱅크');
  });

  test('전에 같은 가게에 붙인 분류를 따라가요', () async {
    final (l, c) = await setup();
    await c.handleText('신한카드(1234)승인 홍*동 30,000원(일시불)12/01 12:00 동네꽃집', now: now);
    final first = l.txns.single;
    expect(first.category, '기타');
    await l.saveTxn(first.copyWith(category: '경조사', checked: true)); // 사용자가 고침
    await c.handleText('신한카드(1234)승인 홍*동 25,000원(일시불)12/07 12:00 동네꽃집', now: now);
    expect(l.txns.last.category, '경조사');
  });

  test('결제가 아닌 문자는 무시', () async {
    final (l, c) = await setup();
    final r = await c.handleText('[신한카드] 12월 결제예정금액은 812,300원입니다.', now: now);
    expect(r.outcome, isIn([CaptureOutcome.ignored, CaptureOutcome.blocked]));
    expect(l.txns, isEmpty);
  });

  test('자동 기록은 원래 알림을 남기고 ‘확인 전’ 으로 둬요', () async {
    final (l, c) = await setup();
    await c.handleText(shinhan, now: now);
    final t = l.txns.single;
    expect(t.raw, '신한카드(1234)승인 홍*동 12,500원(일시불)12/07 12:34 스타벅스 누적1,234,567원'); // [Web발신] 은 빼고
    expect(t.checked, isFalse);
    expect(l.toReview.single.id, t.id);
    await l.saveTxn(t.copyWith(checked: true));
    expect(l.toReview, isEmpty);
    expect(l.txns.single.raw, isNotEmpty); // 확인해도 원문은 남아요
  });

  test('보낸 앱으로 카드 계좌를 찾아요 (문자에 카드사 이름이 없을 때)', () async {
    final (l, c) = await setup();
    await c.handleText(
      '(결제) 3,000원\n동네우체국 / 신용(일시불,1*2*) / 12.09 07:50 / 누적이용금액 987,654원',
      now: DateTime(2026, 12, 9, 8),
      app: '하나Pay com.hanaskcard.paycla',
    );
    final t = l.txns.single;
    expect(t.memo, '동네우체국');
    expect(l.accountName(t.accountId), '하나카드');
  });

  test('가족 가계부: 확인할 목록엔 내 폰이 기록한 것만', () async {
    final (l, c) = await setup();
    l.shared = true;
    l.author = '아빠';
    await c.handleText(shinhan, now: now);
    final mine = l.txns.single;
    await l.saveTxn(
      Txn(
        id: 'mom1',
        type: TxType.expense,
        date: now,
        amount: 100,
        accountId: mine.accountId,
        author: '엄마',
        raw: 'x',
        checked: false,
      ),
    );
    expect(l.toReview.map((t) => t.id), [mine.id]);
  });

  test('가게별로 고른 분류를 기억해요 (할부·띄어쓰기 무시, 확인 전 자동 기록은 안 따라요)', () async {
    final (l, c) = await setup();
    // 처음엔 짐작: 모르는 가게 → 기타
    await c.handleText('신한카드(1234)승인 홍*동 8,000원(일시불)12/07 12:00 동네 상회', now: now);
    expect(l.txns.single.category, '기타');
    // 확인 전 자동 기록의 ‘기타’는 다음 짐작에 쓰지 않아요
    expect(l.rememberedCategory(TxType.expense, '동네 상회'), isNull);

    // 사용자가 식비로 바꿔 저장
    await l.rememberCategory(TxType.expense, '동네 상회', '식비');
    await c.handleText('신한카드(1234)승인 홍*동 9,000원(일시불)12/07 13:00 동네상회', now: now);
    expect(l.txns.last.category, '식비');
    // 할부 꼬리표가 붙어도 같은 가게
    expect(l.rememberedCategory(TxType.expense, '동네상회 (3개월)'), '식비');
    // 짐작보다 기억이 먼저: 스타벅스를 생활용품으로 정하면 그대로
    await l.rememberCategory(TxType.expense, '스타벅스', '생활용품');
    await c.handleText(shinhan, now: now);
    expect(l.txns.firstWhere((t) => t.memo == '스타벅스').category, '생활용품');
  });

  test('분류 기억은 다시 열어도 남아 있어요', () async {
    final store = MemoryStore();
    final l = Ledger(store, clock: () => now);
    await l.load();
    await l.rememberCategory(TxType.expense, '동네상회', '식비');
    final l2 = Ledger(store, clock: () => now);
    await l2.load();
    expect(l2.rememberedCategory(TxType.expense, '동네 상회'), '식비');
  });

  test('결제 시각: 알림에 있으면 그 시각, 없으면 알림이 온 시각', () async {
    final (l, c) = await setup();
    await c.handleText(shinhan, now: now); // 12/07 12:34
    expect(l.txns.single.time, '12:34');
    final r = await c.handleText('신한카드(1234)승인 홍*동 6,000원(일시불) 동네상회', now: DateTime(2026, 12, 7, 18, 5));
    expect(r.outcome, CaptureOutcome.added);
    expect(l.txns.firstWhere((t) => t.memo.contains('동네상회')).time, '18:05');
  });

  group('다른 앱이 같은 결제를 30초 안에 또 알려 주면 하나로', () {
    const wallet = 'com.samsung.android.spay';
    const hana = 'com.hanaskcard.paypro';
    test('합치고 가게 이름·카드사 계좌·원문을 채워요', () async {
      final (l, c) = await setup();
      final before = l.txns.length;
      final r1 = await c.handleText('₩8,000 결제 완료\n동네 김밥', now: DateTime(2026, 12, 7, 12, 0, 50), app: wallet);
      expect(r1.outcome, CaptureOutcome.added);
      final r2 = await c.handleText('하나카드 승인 8,000원 동네김밥', now: DateTime(2026, 12, 7, 12, 1, 10), app: hana);
      expect(r2.outcome, CaptureOutcome.duplicate);
      expect(l.txns.length, before + 1);
      final t = l.txns.firstWhere((x) => x.id == r1.txn!.id);
      expect(t.memo, '동네 김밥');
      expect(l.accounts.firstWhere((a) => a.id == t.accountId).name, contains('하나'));
      expect(t.raw, contains('₩8,000'));
      expect(t.raw, contains('하나카드 승인'));
    });
    test('30초가 넘으면 따로 기록해요', () async {
      final (l, c) = await setup();
      final before = l.txns.length;
      await c.handleText('₩8,000 결제 완료\n동네 김밥', now: DateTime(2026, 12, 7, 12, 0, 50), app: wallet);
      final r = await c.handleText('하나카드 승인 8,000원 동네김밥', now: DateTime(2026, 12, 7, 12, 1, 25), app: hana);
      expect(r.outcome, CaptureOutcome.added);
      expect(l.txns.length, before + 2);
    });
    test('같은 앱이 다시 알려 주면 진짜 두 번 결제한 것으로 봐요', () async {
      final (l, c) = await setup();
      final before = l.txns.length;
      await c.handleText('₩4,500 결제 완료\n동네 카페', now: DateTime(2026, 12, 7, 12, 0, 50), app: wallet);
      final r = await c.handleText('₩4,500 결제 완료\n동네 카페', now: DateTime(2026, 12, 7, 12, 1, 5), app: wallet);
      expect(r.outcome, CaptureOutcome.added);
      expect(l.txns.length, before + 2);
    });
  });

  group('부분 취소', () {
    test('같은 가게 결제가 하나면 그만큼 빼고, 확인 목록에 다시 올려요', () async {
      final (l, c) = await setup();
      await c.handleText('신한카드(1234)승인 홍*동 30,000원(일시불)12/01 12:00 동네상회', now: now);
      await l.checkAll();
      final r = await c.handleText('신한카드(1234)승인취소 홍*동 10,000원 12/07 13:00 동네상회', now: now);
      expect(r.outcome, CaptureOutcome.cancelled);
      final t = l.txns.single;
      expect(t.cancelled, isFalse);
      expect(t.refunded, 10000);
      expect(t.net, 20000);
      expect(l.monthExpense, 20000);
      expect(l.toReview.single.id, t.id);
      // 남은 금액이 마저 취소되면 ‘취소됨’
      await c.handleText('신한카드(1234)승인취소 홍*동 20,000원 12/07 14:00 동네상회', now: now);
      expect(l.txns.single.cancelled, isTrue);
      expect(l.monthExpense, 0);
    });
    test('같은 가게 결제가 여럿이면 틀릴 수 있어서 건드리지 않아요', () async {
      final (l, c) = await setup();
      await c.handleText('신한카드(1234)승인 홍*동 30,000원(일시불)12/01 12:00 동네상회', now: now);
      await c.handleText('신한카드(1234)승인 홍*동 25,000원(일시불)12/03 12:00 동네상회', now: now);
      final r = await c.handleText('신한카드(1234)승인취소 홍*동 10,000원 12/07 13:00 동네상회', now: now);
      expect(r.outcome, CaptureOutcome.asked);
      expect(l.monthExpense, 55000);
    });
    test('가게 이름이 없는 부분 취소는 건드리지 않아요', () async {
      final (l, c) = await setup();
      await c.handleText('신한카드(1234)승인 홍*동 30,000원(일시불)12/01 12:00 동네상회', now: now);
      final r = await c.handleText('[신한카드] 승인취소 10,000원', now: now);
      expect(r.outcome, CaptureOutcome.asked);
      expect(l.monthExpense, 30000);
    });
  });

  test('페이 알림과 카드사 알림이 같은 분에 오면 하나로, 계좌는 카드사로', () async {
    final (l, c) = await setup();
    final before = l.txns.length;
    final at = DateTime(2026, 12, 7, 19, 58, 10);
    final r1 = await c.handleText('5,000원 결제 완료\n가짜 카드 · 동네 상점(일시불)', now: at, app: 'viva.republica.toss');
    expect(r1.outcome, CaptureOutcome.added);
    final r2 = await c.handleText(
      'NH농협카드\nNH카드1*2*승인\n홍*동\n5,000원 일시불\n12/07 19:58\n(주)동네상사\n총누적987,654원',
      now: at.add(const Duration(seconds: 3)),
      app: 'com.nonghyup.nhallonepay',
    );
    expect(r2.outcome, CaptureOutcome.duplicate);
    expect(l.txns.length, before + 1);
    final t = l.txnById(r1.txn!.id)!;
    expect(t.memo, '동네 상점');
    expect(l.accountName(t.accountId), contains('농협'));
    expect(t.raw, contains('NH카드'));
    expect(t.card, '1*2*'); // 카드사 알림의 번호가 더 확실해요
  });

  group('내가 만든 계좌 이름이 알림에 있으면 그 계좌로', () {
    const wallet = 'Samsung Wallet com.samsung.android.spay';
    const hana = '하나카드 com.hanaskcard.paycla';
    const local = '동네사랑 kr.example.localpay';
    const walletText = '₩9,000 결제 완료\n동네 분식';
    const hanaText = '1Q동네분식\n9,000원';
    const localText = '동네사랑 1Q체크카드\n동네사랑 1Q체크카드(1234) 승인 9,000원 캐시백적립 900원 12/07 12:01 동네분식';

    Future<Account> addLocal(Ledger l) async {
      final a = l.newAccount('동네사랑', AccountGroup.card, 0);
      await l.saveAccount(a);
      return a;
    }

    test('월렛 → 하나카드 앱 → 지역화폐 알림이 같이 오면 지역화폐 계좌', () async {
      final (l, c) = await setup();
      final mine = await addLocal(l);
      await c.handleText(walletText, now: DateTime(2026, 12, 7, 12, 1, 0), app: wallet);
      await c.handleText(hanaText, now: DateTime(2026, 12, 7, 12, 1, 1), app: hana);
      final r = await c.handleText(localText, now: DateTime(2026, 12, 7, 12, 1, 2), app: local);
      expect(r.outcome, CaptureOutcome.duplicate);
      expect(l.txns.length, 1);
      expect(l.txns.single.accountId, mine.id);
      expect(l.txns.single.amount, 9000);
    });

    test('지역화폐 알림이 먼저 와도 뒤에 온 하나카드 앱 알림이 바꾸지 않아요', () async {
      final (l, c) = await setup();
      final mine = await addLocal(l);
      await c.handleText(localText, now: DateTime(2026, 12, 7, 12, 1, 0), app: local);
      await c.handleText(hanaText, now: DateTime(2026, 12, 7, 12, 1, 1), app: hana);
      await c.handleText(walletText, now: DateTime(2026, 12, 7, 12, 1, 2), app: wallet);
      expect(l.txns.length, 1);
      expect(l.txns.single.accountId, mine.id);
    });

    test('삼성 월렛 알림만 오면 삼성카드 계좌를 만들지 않아요', () async {
      final (l, c) = await setup();
      await c.handleText(walletText, now: DateTime(2026, 12, 7, 12, 1, 0), app: wallet);
      expect(l.accounts.any((a) => a.name == '삼성카드'), isFalse);
    });

    test('가게 이름의 ‘삼성’ 은 삼성카드가 아니에요, ‘삼성1234승인’ 은 삼성카드', () async {
      final (l, c) = await setup();
      await c.handleText('하나카드 승인 30,000원 동네삼성스토어', now: DateTime(2026, 12, 7, 12, 0), app: hana);
      expect(l.accountName(l.txns.single.accountId), '하나카드');
      await c.handleText('삼성1234승인 홍*동 5,000원 일시불 12/07 13:00 동네빵집', now: DateTime(2026, 12, 7, 13, 0));
      expect(l.accounts.any((a) => a.name == '삼성카드'), isTrue);
    });

    test('‘현금’, ‘신용카드’ 같은 일반 이름은 이름으로 찾지 않아요', () async {
      final (l, c) = await setup();
      final cash = l.newAccount('현금', AccountGroup.cash, 0);
      await l.saveAccount(cash);
      await c.handleText('하나카드 승인 7,000원 현금영수증 동네약국', now: DateTime(2026, 12, 7, 12, 0), app: hana);
      expect(l.txns.single.accountId, isNot(cash.id));
    });
  });

  group('매출접수 알림', () {
    String posted(String amount, String shop, {String word = '매출접수', String day = '12월06일'}) =>
        '● 우리카드 이용안내\n우리카드(1234)$word\n홍*동님\n$amount원\n($day기준)\n$shop';

    test('금액·가게·날짜·카드를 읽어요 (고객번호와 (주)는 빼고, 시각은 알림이 온 때)', () async {
      final (l, c) = await setup();
      final r = await c.handleText(posted('25,000', '동네브로드밴드(주)-123456'), now: now);
      expect(r.outcome, CaptureOutcome.added);
      final t = l.txns.single;
      expect((t.amount, t.memo, t.category), (25000, '동네브로드밴드', '주거·통신'));
      expect((t.date, t.time), (DateTime(2026, 12, 6), '20:00'));
      expect((l.accountName(t.accountId), t.card), ('우리카드', '1234'));
    });

    test('며칠 전 승인으로 기록한 결제면 다시 기록하지 않아요', () async {
      final (l, c) = await setup();
      await c.handleText('우리카드(1234)승인\n홍*동님\n25,000원 일시불\n12/04 12:34\n동네서점', now: DateTime(2026, 12, 4, 12, 34));
      expect(l.txns.length, 1);
      final r = await c.handleText(posted('25,000', '동네서점(주)-123456'), now: now);
      expect(r.outcome, CaptureOutcome.duplicate);
      expect(l.txns.length, 1);
    });

    test('금액·가게·카드가 다르거나 7일이 넘으면 새로 기록해요', () async {
      final (l, c) = await setup();
      await c.handleText(posted('25,000', '동네서점'), now: now);
      await c.handleText(posted('26,000', '동네서점'), now: now);
      await c.handleText(posted('25,000', '동네약국'), now: now);
      await c.handleText(posted('25,000', '동네서점').replaceAll('우리카드', '신한카드'), now: now);
      expect(l.txns.length, 4);
      // 매달 나가는 요금
      final r = await c.handleText(posted('25,000', '동네서점', day: '01월06일'), now: DateTime(2027, 1, 7, 9));
      expect(r.outcome, CaptureOutcome.added);
      expect(l.txns.last.date, DateTime(2027, 1, 6));
    });

    test('매출접수취소: 원래 결제를 취소하고, 이미 취소됐으면 다른 달 결제는 건드리지 않아요', () async {
      final (l, c) = await setup();
      await c.handleText(posted('25,000', '동네서점', day: '11월06일'), now: DateTime(2026, 11, 6, 9));
      await c.handleText(posted('25,000', '동네서점'), now: now);
      final r = await c.handleText(posted('25,000', '동네서점', word: '매출접수취소'), now: now);
      expect(r.outcome, CaptureOutcome.cancelled);
      expect(r.txn!.date, DateTime(2026, 12, 6));
      final again = await c.handleText(
        posted('25,000', '동네서점', word: '매출접수취소'),
        now: now.add(const Duration(hours: 3)),
      );
      expect(again.outcome, CaptureOutcome.duplicate);
      expect(l.txns.where((t) => t.cancelled).length, 1);
    });
  });

  group('취소완료 알림 (시각 없이 날짜만)', () {
    String done(String amount, {String shop = '동네몰(주)-동네몰(주)'}) =>
        '● 우리카드 이용안내\n[ 취소완료 ]\n우리카드(1234)\n홍*동님\n$amount원\n12월07일 기준\n$shop';
    Future<void> buy(Ledger l, String id, int amount, DateTime d, {String memo = '동네몰'}) => l.saveTxn(
      Txn(id: id, type: TxType.expense, date: d, amount: amount, accountId: l.accounts.first.id, memo: memo),
    );

    test('일부 취소: 그만큼만 빼고, 같은 알림이 또 와도 한 번만', () async {
      final (l, c) = await setup();
      await buy(l, 'a', 20000, DateTime(2026, 12, 5));
      final r = await c.handleText(done('8,900'), now: now);
      expect(r.outcome, CaptureOutcome.cancelled);
      expect((l.txnById('a')!.refunded, l.txnById('a')!.net, l.txnById('a')!.cancelled), (8900, 11100, false));
      final again = await c.handleText(done('8,900'), now: now.add(const Duration(hours: 1)));
      expect(again.outcome, CaptureOutcome.duplicate);
      expect(l.txnById('a')!.refunded, 8900);
    });

    test('금액이 다른 일부 취소가 이어지면 둘 다 빼고, 앞 알림이 또 와도 그대로', () async {
      final (l, c) = await setup();
      await buy(l, 'a', 20000, DateTime(2026, 12, 5));
      await c.handleText(done('8,900'), now: now);
      await c.handleText(done('3,000'), now: now.add(const Duration(minutes: 5)));
      await c.handleText(done('8,900'), now: now.add(const Duration(minutes: 9)));
      expect(l.txnById('a')!.refunded, 11900);
    });

    test('전체 취소: 같은 금액 하나만 취소하고 다른 결제는 그대로', () async {
      final (l, c) = await setup();
      await buy(l, 'old', 8900, DateTime(2026, 11, 20));
      await buy(l, 'new', 8900, DateTime(2026, 12, 5));
      await buy(l, 'other', 8900, DateTime(2026, 12, 6), memo: '동네약국');
      await c.handleText(done('8,900'), now: now);
      await c.handleText(done('8,900'), now: now.add(const Duration(hours: 1)));
      expect([for (final t in l.txns.where((t) => t.cancelled)) t.id], ['new']);
    });

    test('같은 가게의 더 큰 결제가 여럿이면 어느 것인지 몰라서 건드리지 않아요', () async {
      final (l, c) = await setup();
      await buy(l, 'a', 20000, DateTime(2026, 12, 5));
      await buy(l, 'b', 30000, DateTime(2026, 12, 6));
      final r = await c.handleText(done('8,900'), now: now);
      expect(r.outcome, CaptureOutcome.asked);
      expect(l.txns.every((t) => t.refunded == 0 && !t.cancelled), isTrue);
    });
  });

  group('원래 결제를 모르는 취소는 물어봐요', () {
    String done(String amount) => '● 우리카드 이용안내\n[ 취소완료 ]\n우리카드(1234)\n홍*동님\n$amount원\n12월07일 기준\n동네몰(주)-동네몰(주)';

    /// 우리카드 결제 [woori] 건, 신한카드 결제 1건 (모두 동네몰)
    Future<(Ledger, Capturer)> shops({required int woori}) async {
      final (l, c) = await setup();
      final w = l.newAccount('우리카드', AccountGroup.card, 0);
      final h = l.newAccount('신한카드', AccountGroup.card, 0);
      await l.saveAccount(w);
      await l.saveAccount(h);
      Future<void> buy(String id, int amount, int day, Account a) => l.saveTxn(
        Txn(id: id, type: TxType.expense, date: DateTime(2026, 12, day), amount: amount, accountId: a.id, memo: '동네몰'),
      );
      for (var i = 1; i <= woori; i++) {
        await buy('w$i', 10000 + i * 10000, i, w);
      }
      await buy('h', 50000, 6, h);
      return (l, c);
    }

    test('같은 카드 결제가 하나면 다른 카드 결제가 있어도 자동으로', () async {
      final (l, c) = await shops(woori: 1);
      expect((await c.handleText(done('8,900'), now: now)).outcome, CaptureOutcome.cancelled);
      expect(l.txnById('w1')!.refunded, 8900);
      expect(l.txnById('h')!.refunded, 0);
      expect(l.openCancels, isEmpty);
    });

    test('여럿이면 물어보고, 고른 결제에서만 빼요. 같은 알림이 또 와도 다시 안 물어요', () async {
      final (l, c) = await shops(woori: 2);
      expect((await c.handleText(done('8,900'), now: now)).outcome, CaptureOutcome.asked);
      final before = l.monthExpense;
      final ask = l.openCancels.single;
      expect((ask.merchant, ask.amount), ('동네몰', 8900));
      expect(
        (await c.handleText(done('8,900'), now: now.add(const Duration(hours: 1)))).outcome,
        CaptureOutcome.duplicate,
      );
      expect(l.openCancels.length, 1);
      final list = cancelCandidates(
        l,
        amount: ask.amount,
        merchant: ask.merchant,
        accountId: ask.accountId,
        day: ask.day,
      );
      expect([for (final t in list) t.id], ['w2', 'w1', 'h']); // 같은 카드 먼저, 최근 순
      await resolveCancel(l, ask, l.txnById('w1'));
      expect(l.txnById('w1')!.net, 20000 - 8900);
      expect(l.txnById('w1')!.raw, contains('취소완료'));
      expect(l.monthExpense, before - 8900);
      expect(l.openCancels, isEmpty);
      expect(
        (await c.handleText(done('8,900'), now: now.add(const Duration(hours: 2)))).outcome,
        CaptureOutcome.duplicate,
      );
      expect(l.monthExpense, before - 8900);
    });

    test('무시하면 아무것도 안 바뀌고 다시 안 물어요. 앱을 다시 켜도 기억해요', () async {
      final (l, c) = await shops(woori: 2);
      await c.handleText(done('8,900'), now: now);
      final again = Ledger(l.store, clock: () => now);
      await again.load();
      expect(again.openCancels.single.amount, 8900);
      final before = again.monthExpense;
      await resolveCancel(again, again.openCancels.single, null);
      expect(again.monthExpense, before);
      final r = await Capturer(again).handleText(done('8,900'), now: now.add(const Duration(hours: 1)));
      expect(r.outcome, CaptureOutcome.duplicate);
      expect(again.openCancels, isEmpty);
    });

    test('맞는 결제가 하나도 없어도 알려 줘요', () async {
      final (l, c) = await setup();
      expect((await c.handleText(done('8,900'), now: now)).outcome, CaptureOutcome.asked);
      expect(l.openCancels.length, 1);
    });

    test('다른 앱이 같은 취소를 또 알려 줘도 한 번만', () async {
      final (l, c) = await shops(woori: 1);
      await c.handleText(done('8,900'), now: now, app: '우리카드 com.example.card');
      final r = await c.handleText(
        '동네몰 결제취소 8,900원',
        now: now.add(const Duration(minutes: 2)),
        app: '동네페이 com.example.pay',
      );
      expect(r.outcome, CaptureOutcome.duplicate);
      expect(l.txnById('w1')!.refunded, 8900);
      expect(l.openCancels, isEmpty);
    });
  });
}
