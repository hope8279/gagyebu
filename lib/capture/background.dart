import 'dart:async';

import 'package:flutter/services.dart';

import '../data/sqlite_store.dart';
import '../data/store.dart';
import '../state/ledger.dart';
import '../sync/remote.dart';
import '../sync/supabase_remote.dart';
import '../sync/sync_service.dart';
import 'android_capture.dart';
import 'capture.dart';
import 'perf_alerts.dart';

/// 앱 화면이 꺼져 있을 때, 결제 알림이 오면 Android 가 화면 없이 이 코드만 잠깐 실행해요.
///   1) 쌓인 알림을 읽어 가계부에 기록
///   2) 가족 가계부면 바로 서버로 올림 (가족 폰에 바로 보여요)
///   3) 다음에 앱을 열면 ‘꺼져 있는 동안 n건 기록’ 알려 주기
/// 다 끝나면 ‘done’ 을 보내고, 잠시 뒤 Android 가 정리해요.
class BackgroundCapture {
  BackgroundCapture({LedgerStore? store, this.remote, MethodChannel? channel, this.clock})
    : store = store ?? SqliteStore(),
      channel = channel ?? const MethodChannel('gagyebu/capture_bg');

  final LedgerStore store;
  final SyncRemote? remote;
  final MethodChannel channel;
  final DateTime Function()? clock;

  late final Ledger ledger;
  late final SyncService sync;
  late final AndroidCapture _capture;
  Future<void>? _running;
  bool _again = false;

  Future<void> start() async {
    ledger = Ledger(store, clock: clock);
    await ledger.load(runRecurringNow: false);
    SyncRemote r;
    try {
      r = remote ?? await createRemote();
    } catch (_) {
      r = NoRemote();
    }
    sync = SyncService(r, ledger, clock: clock, debounce: const Duration(days: 1));
    await sync.init(listen: false);
    _capture = AndroidCapture(Capturer(ledger), channel: channel, supported: true);
    channel.setMethodCallHandler((call) async {
      if (call.method == 'wake') await work();
    });
    await work();
  }

  /// 새 알림이 오면 다시 불려요. 겹쳐 불려도 차례로 처리해요.
  Future<void> work() async {
    if (_running != null) {
      _again = true;
      return _running;
    }
    _running = _workOnce();
    try {
      await _running;
    } finally {
      _running = null;
    }
    if (_again) {
      _again = false;
      await work();
    }
  }

  Future<void> _workOnce() async {
    try {
      // 그사이 화면 쪽에서 바꾼 게 있을 수 있어요 (취소 문자 짝 찾기 등에 필요)
      await ledger.reloadFromStore();
      final results = await _capture.drain();
      await rememberUnseen(store, results);
      // 가족 가계부면 서로 맞춘 다음 카드 실적을 봐요 (가족이 적은 결제도 실적에 들어가요)
      if (sync.inHousehold) await sync.sync();
      final n = await runPerfCheck(ledger, local: _capture.notifyLocal);
      if (n > 0) await sync.flushNotifications();
    } finally {
      try {
        await channel.invokeMethod('done');
      } catch (_) {}
    }
  }
}
