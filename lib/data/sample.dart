import 'dart:math';

import '../models/models.dart';

List<Account> defaultAccounts() => [
  Account(id: 'cash', name: '현금', group: AccountGroup.cash, initial: 85000, sort: 0),
  Account(id: 'bank', name: '급여 통장', group: AccountGroup.bank, initial: 2400000, sort: 1),
  Account(id: 'card', name: '신용카드', group: AccountGroup.card, initial: -850000, sort: 2),
  Account(id: 'save', name: '적금', group: AccountGroup.saving, initial: 4800000, sort: 3),
];

/// 처음 실행할 때 보여 줄 예시 데이터: 지난 2개월 + 이번 달 오늘까지.
List<Txn> sampleTxns(DateTime today) {
  final rnd = Random(20261206);
  int amt(int a, int b) => ((a + rnd.nextDouble() * (b - a)) / 100).round() * 100;
  String pick(String a, String b) => rnd.nextBool() ? a : b;
  final out = <Txn>[];
  var seq = 0;
  var cardBill = 850000;

  for (var k = 2; k >= 0; k--) {
    final first = DateTime(today.year, today.month - k, 1);
    final last = k > 0 ? DateTime(first.year, first.month + 1, 0).day : today.day;
    var cardSpent = 0;
    for (var d = 1; d <= last; d++) {
      final date = DateTime(first.year, first.month, d);
      final weekend = date.weekday >= DateTime.saturday;
      void add(TxType t, int a, String c, String acc, String memo, [String? to]) {
        out.add(
          Txn(
            id: 's${seq++}',
            type: t,
            date: date,
            amount: a,
            category: c,
            accountId: acc,
            toAccountId: to,
            memo: memo,
            createdAt: date.millisecondsSinceEpoch + seq,
          ),
        );
        if (acc == 'card' && t == TxType.expense) cardSpent += a;
      }

      if (d == 1) add(TxType.expense, 650000, '주거·통신', 'bank', '월세');
      if (d == 5) add(TxType.expense, 69000, '주거·통신', 'bank', '휴대폰 요금');
      if (d == 10) add(TxType.transfer, 300000, '', 'bank', '적금 자동이체', 'save');
      if (d == 14) add(TxType.transfer, cardBill, '', 'bank', '카드 대금', 'card');
      if (d == 18 && rnd.nextDouble() < .7) add(TxType.income, amt(40000, 180000), '부수입', 'bank', '중고거래');
      if (d == 25) add(TxType.income, 3200000, '급여', 'bank', '${first.month}월 급여');
      if (d == 28) add(TxType.income, 3400, '이자', 'save', '적금 이자');
      if (!weekend && rnd.nextDouble() < .85) add(TxType.expense, amt(8000, 13500), '식비', 'card', pick('점심', '점심 백반'));
      if (rnd.nextDouble() < .5) {
        add(
          TxType.expense,
          amt(3800, 6800),
          '카페·간식',
          rnd.nextDouble() < .85 ? 'card' : 'cash',
          pick('아메리카노', '편의점 간식'),
        );
      }
      if (!weekend && rnd.nextDouble() < .8) add(TxType.expense, 2900, '교통', 'card', '출퇴근 지하철');
      if (d % 4 == 2) add(TxType.expense, amt(28000, 92000), '식비', 'card', '마트 장보기');
      if (weekend && rnd.nextDouble() < .45) {
        add(TxType.expense, amt(14000, 48000), '문화·여가', 'card', pick('영화', '전시 관람'));
      }
      if (weekend && rnd.nextDouble() < .35) {
        add(TxType.expense, amt(22000, 120000), '쇼핑', 'card', pick('겨울 옷', '생활 잡화'));
      }
      if (d == 9 || d == 23) add(TxType.expense, amt(9000, 32000), '생활용품', 'card', '세제·휴지');
      if (rnd.nextDouble() < .05) add(TxType.expense, amt(6000, 35000), '의료·건강', 'cash', '약국');
      if (rnd.nextDouble() < .03) add(TxType.expense, 100000, '경조사', 'bank', '축의금');
      if (weekend && rnd.nextDouble() < .3) add(TxType.expense, amt(25000, 62000), '식비', 'card', '외식');
    }
    cardBill = (cardSpent / 1000).round() * 1000;
  }
  return out;
}
