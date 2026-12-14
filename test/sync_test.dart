import 'package:flutter_test/flutter_test.dart';
import 'package:gagyebu/data/store.dart';
import 'package:gagyebu/models/models.dart';
import 'package:gagyebu/state/ledger.dart';
import 'package:gagyebu/sync/sync_service.dart';

import 'fakes.dart';

class Device {
  Device(this.ledger, this.sync);
  final Ledger ledger;
  final SyncService sync;
}

void main() {
  var now = DateTime(2026, 12, 7, 9);
  DateTime clock() => now;
  void tick() => now = now.add(const Duration(seconds: 1));

  Future<Device> device(FakeServer server, String user) async {
    final l = Ledger(MemoryStore(), clock: clock);
    await l.load(runRecurringNow: false);
    final s = SyncService(FakeRemote(server, user), l, clock: clock, debounce: const Duration(days: 1));
    await s.init();
    await l.runRecurring();
    return Device(l, s);
  }

  Txn tx(Ledger l, int amount, {String memo = '', DateTime? date}) => Txn(
    id: l.newId(),
    type: TxType.expense,
    date: date ?? DateTime(2026, 12, 7),
    amount: amount,
    category: '식비',
    accountId: 'card',
    memo: memo,
    author: l.author,
  );

  Future<(Device, Device, FakeServer)> family() async {
    final server = FakeServer();
    final a = await device(server, 'dad'); // Android
    final b = await device(server, 'mom'); // iPhone
    await a.sync.createHousehold('우리 집', '아빠');
    await b.sync.joinHousehold('abc023', '엄마'); // 소문자도 OK
    return (a, b, server);
  }

  tearDown(() => now = DateTime(2026, 12, 7, 9));

  test('가계부를 만들면 예시는 빠지고, 참여한 가족은 같은 기록을 받아요', () async {
    final server = FakeServer();
    final a = await device(server, 'dad');
    expect(a.ledger.hasSample, isTrue);
    await a.ledger.saveTxn(tx(a.ledger, 1000)); // 혼자 쓸 때 기록 (예시와 함께 지워짐)
    await a.sync.createHousehold('우리 집', '아빠');
    expect(a.ledger.hasSample, isFalse);
    expect(a.ledger.txns, isEmpty);
    expect(a.sync.pending, 0);
    await a.ledger.saveTxn(tx(a.ledger, 12000, memo: '점심'));
    await a.sync.sync();

    final b = await device(server, 'mom');
    expect(b.ledger.txns.length, greaterThan(10)); // 예시 데이터
    await b.sync.joinHousehold('ABC023', '엄마');
    expect(b.ledger.txns.single.memo, '점심');
    expect(b.ledger.txns.single.author, '아빠');
    expect(b.ledger.accounts.map((x) => x.name), ['현금', '급여 통장', '신용카드', '적금']);
    expect(b.ledger.shared, isTrue);
    expect(b.sync.memberNames, containsAll(['아빠', '엄마']));
  });

  test('가족이 적은 내역·수정·삭제가 서로에게 반영돼요', () async {
    final (a, b, _) = await family();
    final t = tx(b.ledger, 30000, memo: '마트');
    await b.ledger.saveTxn(t);
    expect(b.sync.pending, 1);
    await b.sync.sync();
    await a.sync.sync();
    expect(a.ledger.txns.single.author, '엄마');

    tick();
    await a.ledger.saveTxn(a.ledger.txns.single.copyWith(amount: 32000));
    await a.sync.sync();
    await b.sync.sync();
    expect(b.ledger.txns.single.amount, 32000);

    tick();
    await b.ledger.deleteTxn(t.id);
    await b.sync.sync();
    await a.sync.sync();
    expect(a.ledger.txns, isEmpty);
  });

  test('같은 내역을 둘이 고치면 나중에 고친 쪽이 남아요', () async {
    final (a, b, _) = await family();
    final t = tx(a.ledger, 10000);
    await a.ledger.saveTxn(t);
    await a.sync.sync();
    await b.sync.sync();

    tick();
    await a.ledger.saveTxn(t.copyWith(memo: '아빠가 고침'));
    tick();
    await b.ledger.saveTxn(t.copyWith(memo: '엄마가 고침')); // 더 나중
    await b.sync.sync(); // 엄마가 먼저 올려도
    await a.sync.sync(); // 아빠 것은 더 예전이라 서버가 거절하고, 엄마 것을 받아요
    await b.sync.sync();
    expect(a.ledger.txns.single.memo, '엄마가 고침');
    expect(b.ledger.txns.single.memo, '엄마가 고침');
  });

  test('인터넷이 끊겨도 기록은 남고, 연결되면 올라가요', () async {
    final (a, b, _) = await family();
    final r = a.sync.remote as FakeRemote;
    r.offline = true;
    await a.ledger.saveTxn(tx(a.ledger, 4500, memo: '커피'));
    await a.sync.sync();
    expect(a.sync.status, SyncStatus.error);
    expect(a.sync.lastError, contains('인터넷'));
    expect(a.sync.pending, 1);
    expect(a.ledger.txns.single.memo, '커피');

    r.offline = false;
    await a.sync.sync();
    expect(a.sync.status, SyncStatus.idle);
    expect(a.sync.pending, 0);
    await b.sync.sync();
    expect(b.ledger.txns.single.memo, '커피');
  });

  test('반복 거래는 두 폰에서 돌아도 한 번만 기록돼요', () async {
    final (a, b, _) = await family();
    await a.ledger.addRecurring(
      Txn(
        id: 'x',
        type: TxType.expense,
        date: DateTime(2026, 11, 1),
        amount: 650000,
        category: '주거·통신',
        accountId: 'bank',
        memo: '월세',
      ),
    );
    await a.sync.sync();
    expect(a.ledger.txns.length, 2); // 11/1, 12/1

    // 엄마 폰은 아직 동기화 전에 1월이 됐어요
    now = DateTime(2027, 1, 2);
    await b.sync.sync(); // 반복 규칙(다음 1/1)과 두 건을 받음
    await b.ledger.runRecurring(); // 1/1 생성
    now = DateTime(2027, 1, 3);
    await a.ledger.runRecurring(); // 아빠 폰도 1/1 생성 (같은 id)
    await a.sync.sync();
    await b.sync.sync();
    await a.sync.sync();
    expect(a.ledger.txns.length, 3);
    expect(b.ledger.txns.length, 3);
    expect(b.ledger.txns.map((t) => dateKey(t.date)), ['2026-11-01', '2026-12-01', '2027-01-01']);
  });

  test('예산과 계좌도 같이 맞춰져요', () async {
    final (a, b, _) = await family();
    tick();
    await b.ledger.setBudget(2500000);
    final acc = b.ledger.newAccount('엄마 체크카드', AccountGroup.card, 0);
    await b.ledger.saveAccount(acc);
    await b.sync.sync();
    await a.sync.sync();
    expect(a.ledger.budget, 2500000);
    expect(a.ledger.accountById(acc.id)?.name, '엄마 체크카드');
  });

  test('틀린 초대 코드는 알려 줘요', () async {
    final server = FakeServer();
    final b = await device(server, 'mom');
    await expectLater(b.sync.joinHousehold('ZZZZZZ', '엄마'), throwsException);
    expect(b.sync.lastError, '초대 코드를 찾을 수 없어요.');
    expect(b.ledger.hasSample, isTrue); // 내 기록은 그대로
  });

  test('나가면 혼자 쓰기로 돌아가고 기록은 남아요', () async {
    final (a, _, server) = await family();
    await a.ledger.saveTxn(tx(a.ledger, 5000));
    await a.sync.sync();
    await a.sync.leave();
    expect(a.ledger.shared, isFalse);
    expect(a.ledger.txns.length, 1);
    expect(server.members['h1']!.keys, ['mom']);
    await a.ledger.saveTxn(tx(a.ledger, 7000));
    expect(a.sync.pending, 0); // 혼자일 때는 보내지 않아요
  });

  test('직접 추가한 분류도 가족과 같이 써요', () async {
    addTearDown(() => customCategories.updateAll((_, v) => []));
    final (a, b, _) = await family();
    expect(await a.ledger.addCategory(TxType.expense, '반려동물'), isTrue);
    await a.sync.sync();
    customCategories.updateAll((_, v) => []); // 다른 폰 흉내: 이 기기에는 아직 없음
    await b.sync.sync();
    final names = categoriesFor(TxType.expense).map((c) => c.name).toList();
    expect(names, contains('반려동물'));
    expect(names.last, '기타');
    expect(await b.ledger.store.getSetting('categories'), contains('반려동물'));
  });

  test('가게별 분류 기억도 가족과 같이 써요', () async {
    final (a, b, _) = await family();
    await a.ledger.rememberCategory(TxType.expense, '동네상회', '식비');
    await a.sync.sync();
    await b.sync.sync();
    expect(b.ledger.rememberedCategory(TxType.expense, '동네상회'), '식비');
    tick();
    await b.ledger.rememberCategory(TxType.expense, '동네상회', '생활용품');
    await b.sync.sync();
    await a.sync.sync();
    expect(a.ledger.rememberedCategory(TxType.expense, '동네상회'), '생활용품');
  });

  test('0.3.1 에서 막혀 있던 분류 기억(catmem)도 업데이트 후 올라가요', () async {
    final (a, b, _) = await family();
    await a.ledger.rememberCategory(TxType.expense, '동네상회', '식비');
    // 예전 버전이 남긴 대기열 흉내: 'catmem:e:동네상회'
    a.sync.outbox
      ..clear()
      ..['catmem:e:동네상회'] = 999;
    await a.ledger.store.setSetting('sync.outbox', '{"catmem:e:동네상회": 999}');
    a.sync.outbox.clear();
    await a.sync.reloadOutbox();
    expect(a.sync.outbox.keys, ['setting:catmem:e:동네상회']);
    await a.ledger.saveTxn(tx(a.ledger, 5000, memo: '동네상회'));
    await a.sync.sync();
    expect(a.sync.lastError, isNull);
    expect(a.sync.pending, 0);
    await b.sync.sync();
    expect(b.ledger.rememberedCategory(TxType.expense, '동네상회'), '식비');
    expect(b.ledger.txns.any((t) => t.memo == '동네상회'), isTrue);
  });
}
