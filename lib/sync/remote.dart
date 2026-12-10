/// 서버에 저장되는 기록 한 줄. 거래·계좌·반복·설정을 모두 같은 형태로 다뤄요.
class RemoteRecord {
  RemoteRecord({required this.kind, required this.id, this.data, required this.updatedAt, this.deleted = false});

  final String kind; // txn, account, recurring, setting
  final String id;
  final Map<String, Object?>? data;

  /// 마지막으로 바꾼 시각(ms). 두 기기가 같은 기록을 바꾸면 늦게 바꾼 쪽이 이겨요.
  final int updatedAt;
  final bool deleted;

  String get key => '$kind:$id';

  Map<String, Object?> toJson() => {'kind': kind, 'id': id, 'data': data, 'updated_at': updatedAt, 'deleted': deleted};

  factory RemoteRecord.fromJson(Map<String, Object?> m) => RemoteRecord(
    kind: m['kind'] as String,
    id: m['id'] as String,
    data: (m['data'] as Map?)?.cast<String, Object?>(),
    updatedAt: (m['updated_at'] as num).toInt(),
    deleted: (m['deleted'] as bool?) ?? false,
  );
}

class Household {
  const Household({required this.id, required this.name, required this.code, required this.displayName});

  final String id;
  final String name;

  /// 가족이 참여할 때 입력하는 초대 코드.
  final String code;

  /// 이 기기 사용자의 이름 (내역에 ‘누가 적었는지’로 표시).
  final String displayName;

  Map<String, Object?> toJson() => {'id': id, 'name': name, 'code': code, 'display_name': displayName};

  factory Household.fromJson(Map<String, Object?> m) => Household(
    id: m['id'] as String,
    name: (m['name'] as String?) ?? '우리 집 가계부',
    code: m['code'] as String,
    displayName: (m['display_name'] as String?) ?? '',
  );
}

class PullResult {
  PullResult(this.rows, this.cursor);
  final List<RemoteRecord> rows;
  final String? cursor;
}

/// 동기화 서버. 실제로는 Supabase, 테스트에서는 가짜 서버를 써요.
abstract class SyncRemote {
  /// 서버 주소와 키가 앱에 들어 있는지.
  bool get configured;
  bool get signedIn;
  String? get email;

  Future<void> signUp(String email, String password);
  Future<void> signIn(String email, String password);
  Future<void> signOut();

  Future<Household?> myHousehold();
  Future<Household> createHousehold(String name, String displayName);
  Future<Household> joinHousehold(String code, String displayName);
  Future<void> leaveHousehold(String householdId);
  Future<List<String>> members(String householdId);

  /// 서버는 updated_at 이 더 큰 쪽만 받아들여요.
  Future<void> push(String householdId, List<RemoteRecord> rows);

  /// [cursor] 이후 바뀐 기록. 처음이면 null → 전부.
  Future<PullResult> pull(String householdId, String? cursor);

  /// 다른 가족이 바꾸면 [onChange] 를 불러요.
  void listen(String householdId, void Function() onChange);
  void unlisten();

  /// 자동으로 기록된 결제를 가족의 다른 기기에 ‘어디서 얼마’로 알려요 (서버 함수 notify).
  Future<void> notify(String householdId, List<Map<String, Object?>> items);

  /// 이 기기(웹앱)를 결제 알림 받기로 등록 / 해제.
  Future<void> savePushSub(String householdId, String endpoint, String p256dh, String auth);
  Future<void> removePushSub(String endpoint);
}

/// 서버가 설정되지 않은 빌드에서 쓰는 빈 구현.
class NoRemote implements SyncRemote {
  @override
  bool get configured => false;
  @override
  bool get signedIn => false;
  @override
  String? get email => null;
  Never _no() => throw StateError('동기화 서버가 설정되지 않았어요.');
  @override
  Future<void> signUp(String email, String password) async => _no();
  @override
  Future<void> signIn(String email, String password) async => _no();
  @override
  Future<void> signOut() async {}
  @override
  Future<Household?> myHousehold() async => null;
  @override
  Future<Household> createHousehold(String name, String displayName) async => _no();
  @override
  Future<Household> joinHousehold(String code, String displayName) async => _no();
  @override
  Future<void> leaveHousehold(String householdId) async {}
  @override
  Future<List<String>> members(String householdId) async => [];
  @override
  Future<void> push(String householdId, List<RemoteRecord> rows) async => _no();
  @override
  Future<PullResult> pull(String householdId, String? cursor) async => _no();
  @override
  void listen(String householdId, void Function() onChange) {}
  @override
  void unlisten() {}
  @override
  Future<void> notify(String householdId, List<Map<String, Object?>> items) async {}
  @override
  Future<void> savePushSub(String householdId, String endpoint, String p256dh, String auth) async => _no();
  @override
  Future<void> removePushSub(String endpoint) async {}
}
