import '../models/models.dart';

/// 저장소 인터페이스. 앱에서는 SQLite, 테스트와 웹 미리보기에서는 메모리 저장소를 써요.
abstract class LedgerStore {
  Future<void> open();

  Future<List<Txn>> loadTxns();
  Future<void> saveTxn(Txn t);
  Future<void> deleteTxn(String id);

  Future<List<Account>> loadAccounts();
  Future<void> saveAccount(Account a);
  Future<void> deleteAccount(String id);

  Future<List<Recurring>> loadRecurring();
  Future<void> saveRecurring(Recurring r);
  Future<void> deleteRecurring(String id);

  Future<String?> getSetting(String key);
  Future<void> setSetting(String key, String value);

  /// 모든 기록을 지우고 주어진 데이터로 바꿔요 (예시 데이터 채우기, 초기화).
  Future<void> replaceAll({
    required List<Txn> txns,
    required List<Account> accounts,
    required List<Recurring> recurring,
  });
}

class MemoryStore implements LedgerStore {
  final _txns = <String, Txn>{};
  final _accounts = <String, Account>{};
  final _recurring = <String, Recurring>{};
  final _settings = <String, String>{};

  @override
  Future<void> open() async {}

  @override
  Future<List<Txn>> loadTxns() async => _txns.values.toList();
  @override
  Future<void> saveTxn(Txn t) async => _txns[t.id] = t;
  @override
  Future<void> deleteTxn(String id) async => _txns.remove(id);

  @override
  Future<List<Account>> loadAccounts() async => _accounts.values.toList();
  @override
  Future<void> saveAccount(Account a) async => _accounts[a.id] = a;
  @override
  Future<void> deleteAccount(String id) async => _accounts.remove(id);

  @override
  Future<List<Recurring>> loadRecurring() async => _recurring.values.toList();
  @override
  Future<void> saveRecurring(Recurring r) async => _recurring[r.id] = r;
  @override
  Future<void> deleteRecurring(String id) async => _recurring.remove(id);

  @override
  Future<String?> getSetting(String key) async => _settings[key];
  @override
  Future<void> setSetting(String key, String value) async => _settings[key] = value;

  @override
  Future<void> replaceAll({
    required List<Txn> txns,
    required List<Account> accounts,
    required List<Recurring> recurring,
  }) async {
    _txns
      ..clear()
      ..addEntries(txns.map((t) => MapEntry(t.id, t)));
    _accounts
      ..clear()
      ..addEntries(accounts.map((a) => MapEntry(a.id, a)));
    _recurring
      ..clear()
      ..addEntries(recurring.map((r) => MapEntry(r.id, r)));
  }
}
