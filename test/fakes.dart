import 'package:gagyebu/sync/remote.dart';

/// 가짜 서버: Supabase 의 push_records(늦게 바꾼 쪽이 이김)와 server_ts 순서를 흉내 내요.
class FakeServer {
  final households = <String, Household>{};
  final members = <String, Map<String, String>>{}; // hid -> user -> name
  final records = <String, Map<String, (RemoteRecord, int)>>{}; // hid -> key -> (rec, seq)
  int seq = 0;
}

class FakeRemote implements SyncRemote {
  FakeRemote(this.server, this.user);
  final FakeServer server;
  final String user;
  bool offline = false;
  bool _signed = true;
  void Function()? onChange;

  void _net() {
    if (offline) throw Exception('SocketException: offline');
  }

  @override
  bool get configured => true;
  @override
  bool get signedIn => _signed;
  @override
  String? get email => '$user@example.com';
  @override
  Future<void> signUp(String email, String password) async => _signed = true;
  @override
  Future<void> signIn(String email, String password) async => _signed = true;
  @override
  Future<void> signOut() async => _signed = false;

  @override
  Future<Household?> myHousehold() async {
    for (final e in server.members.entries) {
      final n = e.value[user];
      if (n != null) {
        final h = server.households[e.key]!;
        return Household(id: h.id, name: h.name, code: h.code, displayName: n);
      }
    }
    return null;
  }

  @override
  Future<Household> createHousehold(String name, String displayName) async {
    _net();
    final id = 'h${server.households.length + 1}';
    final h = Household(id: id, name: name, code: 'ABC${server.households.length}23', displayName: displayName);
    server.households[id] = h;
    server.members[id] = {user: displayName};
    server.records[id] = {};
    return h;
  }

  @override
  Future<Household> joinHousehold(String code, String displayName) async {
    _net();
    final h = server.households.values.where((h) => h.code == code).firstOrNull;
    if (h == null) throw Exception('invite_not_found');
    server.members[h.id]![user] = displayName;
    return Household(id: h.id, name: h.name, code: h.code, displayName: displayName);
  }

  @override
  Future<void> leaveHousehold(String householdId) async => server.members[householdId]?.remove(user);

  @override
  Future<List<String>> members(String householdId) async {
    _net();
    return server.members[householdId]!.values.toList();
  }

  @override
  Future<void> push(String householdId, List<RemoteRecord> rows) async {
    _net();
    if (!server.members[householdId]!.containsKey(user)) throw Exception('not_member');
    // 실제 서버(records.kind check)처럼 모르는 종류가 하나라도 있으면 통째로 실패
    const kinds = {'txn', 'account', 'recurring', 'setting'};
    final bad = rows.where((r) => !kinds.contains(r.kind));
    if (bad.isNotEmpty) throw Exception('violates check constraint "records_kind_check": ${bad.first.kind}');
    final m = server.records[householdId]!;
    for (final r in rows) {
      final cur = m[r.key];
      if (cur == null || cur.$1.updatedAt <= r.updatedAt) m[r.key] = (r, ++server.seq);
    }
  }

  @override
  Future<PullResult> pull(String householdId, String? cursor) async {
    _net();
    final from = int.tryParse(cursor ?? '') ?? 0;
    final rows = server.records[householdId]!.values.where((e) => e.$2 > from).toList()
      ..sort((a, b) => a.$2.compareTo(b.$2));
    final page = rows.take(500).toList();
    return PullResult([for (final p in page) p.$1], page.isEmpty ? cursor : '${page.last.$2}');
  }

  @override
  void listen(String householdId, void Function() onChange) => this.onChange = onChange;
  @override
  void unlisten() => onChange = null;

  /// 보낸 결제 알림 (테스트에서 확인용).
  final notified = <List<Map<String, Object?>>>[];
  bool failNotify = false;
  final subs = <String, String>{};

  @override
  Future<void> notify(String householdId, List<Map<String, Object?>> items) async {
    _net();
    if (failNotify) throw Exception('notify failed');
    notified.add(items);
  }

  @override
  Future<void> savePushSub(String householdId, String endpoint, String p256dh, String auth) async =>
      subs[endpoint] = householdId;

  @override
  Future<void> removePushSub(String endpoint) async => subs.remove(endpoint);
}
