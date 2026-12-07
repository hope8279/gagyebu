import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/models.dart';
import 'store.dart';

/// 웹 앱(아이폰 홈 화면 앱 포함)용 저장소. 브라우저 저장공간에 JSON 으로 저장해요.
/// 데이터는 그 기기·그 브라우저 안에만 있어요.
class PrefsStore implements LedgerStore {
  static const _prefix = 'gagyebu.';
  late SharedPreferences _p;

  final _txns = <String, Txn>{};
  final _accounts = <String, Account>{};
  final _recurring = <String, Recurring>{};
  final _settings = <String, String>{};

  @override
  Future<void> open() async {
    _p = await SharedPreferences.getInstance();
    List<Map<String, Object?>> read(String k) {
      final s = _p.getString('$_prefix$k');
      if (s == null) return [];
      return (jsonDecode(s) as List).cast<Map<String, Object?>>();
    }

    for (final m in read('txns')) {
      final t = Txn.fromMap(m);
      _txns[t.id] = t;
    }
    for (final m in read('accounts')) {
      final a = Account.fromMap(m);
      _accounts[a.id] = a;
    }
    for (final m in read('recurring')) {
      final r = Recurring.fromMap(m);
      _recurring[r.id] = r;
    }
    final s = _p.getString('${_prefix}settings');
    if (s != null) _settings.addAll((jsonDecode(s) as Map).cast<String, String>());
  }

  Future<void> _write(String k, Iterable<Map<String, Object?>> rows) =>
      _p.setString('$_prefix$k', jsonEncode(rows.toList()));

  Future<void> _wTxns() => _write('txns', _txns.values.map((t) => t.toMap()));
  Future<void> _wAccounts() => _write('accounts', _accounts.values.map((a) => a.toMap()));
  Future<void> _wRecurring() => _write('recurring', _recurring.values.map((r) => r.toMap()));

  @override
  Future<List<Txn>> loadTxns() async => _txns.values.toList();
  @override
  Future<void> saveTxn(Txn t) {
    _txns[t.id] = t;
    return _wTxns();
  }

  @override
  Future<void> deleteTxn(String id) {
    _txns.remove(id);
    return _wTxns();
  }

  @override
  Future<List<Account>> loadAccounts() async => _accounts.values.toList();
  @override
  Future<void> saveAccount(Account a) {
    _accounts[a.id] = a;
    return _wAccounts();
  }

  @override
  Future<void> deleteAccount(String id) {
    _accounts.remove(id);
    return _wAccounts();
  }

  @override
  Future<List<Recurring>> loadRecurring() async => _recurring.values.toList();
  @override
  Future<void> saveRecurring(Recurring r) {
    _recurring[r.id] = r;
    return _wRecurring();
  }

  @override
  Future<void> deleteRecurring(String id) {
    _recurring.remove(id);
    return _wRecurring();
  }

  @override
  Future<String?> getSetting(String key) async => _settings[key];
  @override
  Future<void> setSetting(String key, String value) {
    _settings[key] = value;
    return _p.setString('${_prefix}settings', jsonEncode(_settings));
  }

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
    await Future.wait([_wTxns(), _wAccounts(), _wRecurring()]);
  }
}
