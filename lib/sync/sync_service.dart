import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../capture/capture.dart' show pushQueueKey, readPushQueue;
import '../state/ledger.dart';
import 'remote.dart';

enum SyncStatus { off, idle, syncing, error }

/// 이 기기의 기록과 가족 가계부(서버)를 맞춰요.
///
/// - 바뀐 기록은 ‘보낼 목록’에 쌓였다가 인터넷이 되면 올라가요 (오프라인에서도 기록 가능).
/// - 같은 기록을 두 사람이 바꾸면 늦게 바꾼 쪽이 남아요.
/// - 지운 기록은 ‘지움 표시’로 올라가서 가족 폰에서도 지워져요.
class SyncService extends ChangeNotifier {
  SyncService(this.remote, this.ledger, {DateTime Function()? clock, this.debounce = const Duration(seconds: 1)})
    : _clock = clock ?? DateTime.now;

  final SyncRemote remote;
  final Ledger ledger;
  final DateTime Function() _clock;
  final Duration debounce;

  Household? household;
  SyncStatus status = SyncStatus.off;
  String? lastError;
  DateTime? lastSync;
  List<String> memberNames = [];

  /// 아직 서버에 못 보낸 변경: 'kind:id' → 바꾼 시각(ms).
  final Map<String, int> outbox = {};
  String? _cursor;
  Timer? _timer;
  Future<void>? _running;
  bool _again = false;
  int _lastStamp = 0;

  bool get inHousehold => household != null;
  int get pending => outbox.length;

  /// 저장된 상태를 읽고, 가족 가계부에 들어가 있으면 연결해요. [Ledger.load] 다음에 불러요.
  /// [listen] 이 false 면 실시간 연결을 열지 않아요 (화면 없이 잠깐 깨어날 때).
  Future<void> init({bool listen = true}) async {
    ledger.onLocalChange = _enqueue;
    final s = ledger.store;
    final hh = await s.getSetting('sync.household');
    if (hh != null && hh.isNotEmpty) household = Household.fromJson((jsonDecode(hh) as Map).cast<String, Object?>());
    final ob = await s.getSetting('sync.outbox');
    if (ob != null) outbox.addAll(_fixKeys((jsonDecode(ob) as Map).cast<String, int>()));
    final c = await s.getSetting('sync.cursor');
    _cursor = c == null || c.isEmpty ? null : c;
    _applyHousehold();
    if (household != null && remote.configured) {
      status = SyncStatus.idle;
      if (listen) remote.listen(household!.id, _scheduleSync);
      unawaited(sync());
    }
  }

  /// 다른 곳(백그라운드 기록)이 저장한 ‘보낼 목록’을 합쳐요.
  /// 0.3.1~0.3.2 는 분류 기억을 서버가 모르는 ‘catmem’ 으로 보내려다 막혔어요 → ‘setting:catmem:…’ 으로 고쳐요.
  static Map<String, int> _fixKeys(Map<String, int> m) => {
    for (final e in m.entries) (e.key.startsWith('catmem:') ? 'setting:${e.key}' : e.key): e.value,
  };

  Future<void> reloadOutbox() async {
    final ob = await ledger.store.getSetting('sync.outbox');
    if (ob == null || ob.isEmpty) return;
    _fixKeys((jsonDecode(ob) as Map).cast<String, int>()).forEach((k, ts) {
      if ((outbox[k] ?? -1) < ts) outbox[k] = ts;
    });
    if (outbox.isNotEmpty) _scheduleSync();
    notifyListeners();
  }

  void _applyHousehold() {
    ledger.shared = household != null;
    ledger.author = household?.displayName ?? '';
    ledger.refresh();
  }

  /// 같은 밀리초에 여러 번 바뀌어도 순서가 지켜지도록 항상 증가하는 시각.
  int _stamp() {
    final n = _clock().millisecondsSinceEpoch;
    _lastStamp = n > _lastStamp ? n : _lastStamp + 1;
    return _lastStamp;
  }

  void _enqueue(String kind, String id) {
    if (household == null) return; // 혼자 쓸 때는 보낼 곳이 없어요
    outbox['$kind:$id'] = _stamp();
    unawaited(_saveOutbox());
    _scheduleSync();
  }

  void _scheduleSync() {
    _timer?.cancel();
    _timer = Timer(debounce, () => unawaited(sync()));
  }

  Future<void> _saveOutbox() => ledger.store.setSetting('sync.outbox', jsonEncode(outbox));

  /// 보내고 받기. 동시에 여러 번 불려도 한 번씩 차례로 돌아요.
  Future<void> sync() async {
    if (household == null || !remote.configured) return;
    if (_running != null) {
      _again = true;
      return _running;
    }
    _running = _syncOnce();
    try {
      await _running;
    } finally {
      _running = null;
    }
    if (_again) {
      _again = false;
      await sync();
    }
  }

  Future<void> _syncOnce() async {
    final hid = household!.id;
    status = SyncStatus.syncing;
    notifyListeners();
    try {
      // 1) 보내기
      if (outbox.isNotEmpty) {
        final sent = Map<String, int>.of(outbox);
        final rows = <RemoteRecord>[];
        sent.forEach((key, ts) {
          final i = key.indexOf(':');
          final kind = key.substring(0, i), id = key.substring(i + 1);
          final data = ledger.localData(kind, id);
          rows.add(RemoteRecord(kind: kind, id: id, data: data, updatedAt: ts, deleted: data == null));
        });
        for (var i = 0; i < rows.length; i += 400) {
          await remote.push(hid, rows.sublist(i, i + 400 > rows.length ? rows.length : i + 400));
        }
        // 보내는 동안 다시 바뀐 건 남겨 둬요
        sent.forEach((k, ts) {
          if (outbox[k] == ts) outbox.remove(k);
        });
        await _saveOutbox();
      }
      // 1-1) 자동으로 기록된 결제를 가족에게 알리기 (올린 다음이라 가족이 누르면 바로 보여요)
      await _notifyFamily(hid);
      // 2) 받기
      while (true) {
        final r = await remote.pull(hid, _cursor);
        // 아직 못 보낸 내 변경이 더 최신이면 그대로 둬요
        final fresh = [
          for (final x in r.rows)
            if ((outbox[x.key] ?? -1) < x.updatedAt) x,
        ];
        await ledger.applyRemote(fresh);
        final moved = r.cursor != null && r.cursor != _cursor;
        _cursor = r.cursor ?? _cursor;
        if (_cursor != null) await ledger.store.setSetting('sync.cursor', _cursor!);
        if (!moved || r.rows.length < 500) break;
      }
      memberNames = await remote.members(hid);
      status = SyncStatus.idle;
      lastError = null;
      lastSync = _clock();
    } catch (e) {
      status = SyncStatus.error;
      lastError = _friendly(e);
    }
    notifyListeners();
  }

  // ---------- 계정·가족 ----------
  Future<void> signUp(String email, String password) => _guard(() => remote.signUp(email, password));
  Future<void> signIn(String email, String password) async {
    await _guard(() => remote.signIn(email, password));
    // 이미 가족 가계부에 들어가 있는 계정이면 바로 연결
    final h = await _guard(remote.myHousehold);
    if (h != null) await _connect(h, fresh: true);
  }

  /// 새 가족 가계부를 만들고, 이 기기의 기록을 올려요 (예시 데이터는 빼고).
  Future<void> createHousehold(String name, String displayName) async {
    final h = await _guard(() => remote.createHousehold(name, displayName));
    if (ledger.hasSample) await ledger.clearAll();
    household = h;
    for (final (kind, id) in ledger.allKeys()) {
      outbox['$kind:$id'] = _stamp();
    }
    await _connect(h, fresh: false);
  }

  /// 초대 코드로 참여. 이 기기의 기록은 가족 가계부로 바뀌어요.
  Future<void> joinHousehold(String code, String displayName) async {
    final h = await _guard(() => remote.joinHousehold(code.trim().toUpperCase(), displayName));
    await _connect(h, fresh: true);
  }

  /// 실패해도 다시 보내지 않아요 (같은 알림이 두 번 가는 것보다 나아요).
  /// 쌓인 가족 알림(결제·카드 실적)만 바로 보내요.
  Future<void> flushNotifications() async {
    if (household == null || !remote.configured) return;
    await _notifyFamily(household!.id);
  }

  Future<void> _notifyFamily(String hid) async {
    final items = await readPushQueue(ledger);
    if (items.isEmpty) return;
    await ledger.store.setSetting(pushQueueKey, '[]');
    final open = [
      for (final m in items)
        if (ledger.txnById('${m['id']}')?.hidden != true) {...m}..remove('id'),
    ];
    if (open.isEmpty) return;
    try {
      await remote.notify(hid, open);
    } catch (_) {}
  }

  Future<void> _connect(Household h, {required bool fresh}) async {
    household = h;
    await ledger.store.setSetting(pushQueueKey, '[]'); // 가족이 되기 전 기록은 알리지 않아요
    if (fresh) {
      outbox.clear();
      _cursor = null;
      await ledger.store.setSetting('sync.cursor', '');
      await ledger.wipeForJoin();
    }
    await ledger.store.setSetting('sync.household', jsonEncode(h.toJson()));
    await _saveOutbox();
    _applyHousehold();
    status = SyncStatus.idle;
    remote.listen(h.id, _scheduleSync);
    await sync();
  }

  /// 가족 가계부에서 나와요. 이 기기에는 지금까지의 기록이 그대로 남아요.
  Future<void> leave({bool signOut = true}) async {
    final h = household;
    remote.unlisten();
    if (h != null) {
      try {
        await remote.leaveHousehold(h.id);
      } catch (_) {}
    }
    if (signOut) await remote.signOut();
    household = null;
    outbox.clear();
    _cursor = null;
    memberNames = [];
    await _saveOutbox();
    await ledger.store.setSetting('sync.cursor', '');
    await ledger.store.setSetting('sync.household', '');
    status = SyncStatus.off;
    _applyHousehold();
    notifyListeners();
  }

  Future<T> _guard<T>(Future<T> Function() f) async {
    try {
      lastError = null;
      final r = await f();
      notifyListeners();
      return r;
    } catch (e) {
      lastError = _friendly(e);
      notifyListeners();
      rethrow;
    }
  }

  static String _friendly(Object e) {
    final s = e.toString();
    if (s.contains('Invalid login')) return '이메일이나 비밀번호가 맞지 않아요.';
    if (s.contains('already registered') || s.contains('already been registered')) return '이미 가입된 이메일이에요. 로그인해 주세요.';
    if (s.contains('Password should be')) return '비밀번호는 6자 이상이어야 해요.';
    if (s.contains('Email not confirmed')) return '이메일 인증이 필요해요. 메일함을 확인해 주세요.';
    if (s.contains('invite_not_found')) return '초대 코드를 찾을 수 없어요.';
    if (s.contains('SocketException') || s.contains('Failed host lookup') || s.contains('ClientException')) {
      return '인터넷에 연결되지 않았어요. 연결되면 자동으로 다시 보낼게요.';
    }
    return s.replaceFirst('Exception: ', '');
  }

  @override
  void dispose() {
    _timer?.cancel();
    remote.unlisten();
    super.dispose();
  }
}
