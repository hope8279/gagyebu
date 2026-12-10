import 'package:supabase_flutter/supabase_flutter.dart';

import 'remote.dart';

/// 빌드할 때 넣는 서버 정보:
///   flutter build apk --dart-define=SUPABASE_URL=https://xxxx.supabase.co --dart-define=SUPABASE_KEY=sb_publishable_...
const supabaseUrl = String.fromEnvironment('SUPABASE_URL');
const supabaseKey = String.fromEnvironment('SUPABASE_KEY');

bool get supabaseConfigured => supabaseUrl.isNotEmpty && supabaseKey.isNotEmpty;

Future<SyncRemote> createRemote() async {
  if (!supabaseConfigured) return NoRemote();
  await Supabase.initialize(url: supabaseUrl, publishableKey: supabaseKey);
  return SupabaseRemote(Supabase.instance.client);
}

class SupabaseRemote implements SyncRemote {
  SupabaseRemote(this.client);

  final SupabaseClient client;
  RealtimeChannel? _channel;

  @override
  bool get configured => true;
  @override
  bool get signedIn => client.auth.currentSession != null;
  @override
  String? get email => client.auth.currentUser?.email;

  @override
  Future<void> signUp(String email, String password) async {
    final r = await client.auth.signUp(email: email.trim(), password: password);
    if (r.session == null) {
      throw Exception('Email not confirmed');
    }
  }

  @override
  Future<void> signIn(String email, String password) =>
      client.auth.signInWithPassword(email: email.trim(), password: password);

  @override
  Future<void> signOut() => client.auth.signOut();

  Household _hh(Map m, String display) => Household(
    id: m['id'] as String,
    name: (m['name'] as String?) ?? '우리 집 가계부',
    code: m['invite_code'] as String,
    displayName: display,
  );

  @override
  Future<Household?> myHousehold() async {
    final uid = client.auth.currentUser?.id;
    if (uid == null) return null;
    final rows = await client
        .from('members')
        .select('display_name, households(id, name, invite_code)')
        .eq('user_id', uid)
        .limit(1);
    if (rows.isEmpty) return null;
    final m = rows.first;
    return _hh(m['households'] as Map, (m['display_name'] as String?) ?? '');
  }

  @override
  Future<Household> createHousehold(String name, String displayName) async {
    final r = await client.rpc('create_household', params: {'p_name': name, 'p_display_name': displayName});
    return _hh(r as Map, displayName);
  }

  @override
  Future<Household> joinHousehold(String code, String displayName) async {
    final r = await client.rpc('join_household', params: {'p_code': code, 'p_display_name': displayName});
    return _hh(r as Map, displayName);
  }

  @override
  Future<void> leaveHousehold(String householdId) =>
      client.rpc('leave_household', params: {'p_household': householdId});

  @override
  Future<List<String>> members(String householdId) async {
    final rows = await client.from('members').select('display_name').eq('household_id', householdId);
    return [for (final r in rows) (r['display_name'] as String?) ?? ''];
  }

  @override
  Future<void> push(String householdId, List<RemoteRecord> rows) =>
      client.rpc('push_records', params: {'p_household': householdId, 'p_rows': rows.map((r) => r.toJson()).toList()});

  @override
  Future<PullResult> pull(String householdId, String? cursor) async {
    var q = client
        .from('records')
        .select('kind, id, data, updated_at, deleted, server_ts')
        .eq('household_id', householdId);
    if (cursor != null) {
      // 거의 동시에 저장된 기록을 놓치지 않도록 10초 겹쳐서 받아요 (다시 받아도 결과는 같아요).
      final since = DateTime.parse(cursor).toUtc().subtract(const Duration(seconds: 10));
      q = q.gt('server_ts', since.toIso8601String());
    }
    final rows = await q.order('server_ts').limit(500);
    final out = [for (final r in rows) RemoteRecord.fromJson(r)];
    return PullResult(out, rows.isEmpty ? cursor : rows.last['server_ts'] as String);
  }

  @override
  void listen(String householdId, void Function() onChange) {
    unlisten();
    _channel = client
        .channel('records-$householdId')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'records',
          filter: PostgresChangeFilter(type: PostgresChangeFilterType.eq, column: 'household_id', value: householdId),
          callback: (_) => onChange(),
        )
        .subscribe();
  }

  @override
  Future<void> notify(String householdId, List<Map<String, Object?>> items) async {
    await client.functions.invoke('notify', body: {'household': householdId, 'items': items});
  }

  @override
  Future<void> savePushSub(String householdId, String endpoint, String p256dh, String auth) => client.rpc(
    'save_push_sub',
    params: {'p_household': householdId, 'p_endpoint': endpoint, 'p_p256dh': p256dh, 'p_auth': auth},
  );

  @override
  Future<void> removePushSub(String endpoint) => client.rpc('remove_push_sub', params: {'p_endpoint': endpoint});

  @override
  void unlisten() {
    final c = _channel;
    if (c != null) client.removeChannel(c);
    _channel = null;
  }
}
