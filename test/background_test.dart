import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gagyebu/capture/android_capture.dart';
import 'package:gagyebu/capture/background.dart';
import 'package:gagyebu/data/store.dart';
import 'package:gagyebu/state/ledger.dart';
import 'package:gagyebu/sync/sync_service.dart';

import 'fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const ch = MethodChannel('gagyebu/capture_bg');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  DateTime clock() => DateTime(2026, 12, 7, 20);

  Map<String, Object> sms(String text, DateTime t) => {'text': text, 'time': t.millisecondsSinceEpoch, 'pkg': 'sms'};

  test('앱이 꺼져 있어도 결제 알림이 오면 바로 기록하고 가족에게 올려요', () async {
    final server = FakeServer();
    // 아빠 폰: 가족 가계부를 만들어 둔 상태
    final storeA = MemoryStore();
    final a = Ledger(storeA, clock: clock);
    await a.load();
    final syncA = SyncService(FakeRemote(server, 'dad'), a, clock: clock, debounce: const Duration(days: 1));
    await syncA.init();
    await syncA.createHousehold('우리 집', '아빠');
    // 엄마 폰
    final b = Ledger(MemoryStore(), clock: clock);
    await b.load();
    final syncB = SyncService(FakeRemote(server, 'mom'), b, clock: clock, debounce: const Duration(days: 1));
    await syncB.init();
    await syncB.joinHousehold('ABC023', '엄마');
    expect(b.txns, isEmpty);

    // 앱을 닫은 뒤 결제 문자 도착 → Android 가 captureMain 만 실행
    final queue = <Map<String, Object>>[
      sms('[Web발신]\nKB국민카드1*2*승인\n홍*동\n8,900원 일시불\n12/07 19:58\n김밥천국', DateTime(2026, 12, 7, 19, 58)),
    ];
    var done = 0;
    messenger.setMockMethodCallHandler(ch, (call) async {
      switch (call.method) {
        case 'drain':
          final s = jsonEncode(queue);
          queue.clear();
          return s;
        case 'done':
          done++;
          return null;
      }
      return null;
    });
    final bg = BackgroundCapture(store: storeA, remote: FakeRemote(server, 'dad'), channel: ch, clock: clock);
    await bg.start();

    expect(done, 1);
    expect(bg.ledger.txns.single.memo, '김밥천국');
    expect(bg.ledger.txns.single.author, '아빠');
    expect(bg.sync.pending, 0); // 서버에 올라감

    // 엄마 폰에 바로 보여요
    await syncB.sync();
    expect(b.txns.single.amount, 8900);
    expect(b.txns.single.author, '아빠');

    // 백그라운드가 살아 있는 동안 또 결제 → 'wake'
    queue.add(sms('신한카드(1234)승인 홍*동 4,500원(일시불)12/07 20:01 스타벅스', DateTime(2026, 12, 7, 20, 1)));
    await messenger.handlePlatformMessage(
      'gagyebu/capture_bg',
      const StandardMethodCodec().encodeMethodCall(const MethodCall('wake')),
      (_) {},
    );
    await pumpEventQueue();
    expect(done, 2);
    expect(bg.ledger.txns.length, 2);

    // 아빠가 앱을 열면: 화면 쪽 가계부가 다시 읽고, ‘꺼져 있는 동안 2건’ 안내
    await a.reloadFromStore();
    expect(a.txns.length, 2);
    final unseen = await takeUnseenFrom(storeA);
    expect(unseen!.count, 2);
    expect(unseen.last, contains('스타벅스'));
    expect(await takeUnseenFrom(storeA), isNull); // 한 번만 보여 줘요

    await syncB.sync();
    expect(b.txns.length, 2);
    messenger.setMockMethodCallHandler(ch, null);
  });

  test('혼자 쓰는 가계부여도 기록은 돼요 (서버 없이)', () async {
    final store = MemoryStore();
    final l = Ledger(store, clock: clock);
    await l.load();
    await l.clearAll();
    final queue = [sms('[Web발신]\n하나카드 승인 12,000원 12/07 18:00 올리브영', DateTime(2026, 12, 7, 18))];
    messenger.setMockMethodCallHandler(ch, (call) async {
      if (call.method == 'drain') {
        final s = jsonEncode(queue);
        queue.clear();
        return s;
      }
      return null;
    });
    final bg = BackgroundCapture(store: store, remote: null, channel: ch, clock: clock);
    // remote 가 null 이면 createRemote() → Supabase 설정이 없으니 NoRemote
    await bg.start();
    expect(bg.ledger.txns.single.amount, 12000);
    await l.reloadFromStore();
    expect(l.txns.single.memo, '올리브영');
    messenger.setMockMethodCallHandler(ch, null);
  });
}
