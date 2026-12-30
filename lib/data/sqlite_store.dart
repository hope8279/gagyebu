import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../models/models.dart';
import 'store.dart';

/// 휴대폰 안에 저장하는 SQLite 저장소. 인터넷 없이 동작해요.
class SqliteStore implements LedgerStore {
  SqliteStore({this.fileName = 'gagyebu.db', this.factory});

  final String fileName;

  /// 테스트에서 sqflite_common_ffi 의 팩토리를 넣을 때 써요.
  final DatabaseFactory? factory;
  late Database _db;

  static const _version = 10;

  @override
  Future<void> open() async {
    final f = factory ?? databaseFactory;
    final path = fileName == inMemoryDatabasePath ? fileName : p.join(await f.getDatabasesPath(), fileName);
    _db = await f.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: _version,
        onUpgrade: (db, from, to) async {
          if (from < 2) await db.execute('ALTER TABLE txns ADD COLUMN author TEXT');
          if (from < 3) {
            await db.execute('ALTER TABLE txns ADD COLUMN raw TEXT');
            await db.execute('ALTER TABLE txns ADD COLUMN checked INTEGER');
          }
          if (from < 4) await db.execute('ALTER TABLE txns ADD COLUMN time TEXT');
          if (from < 5) await db.execute('ALTER TABLE txns ADD COLUMN cancelled INTEGER');
          if (from < 6) await db.execute('ALTER TABLE txns ADD COLUMN refunded INTEGER');
          if (from < 7) await db.execute('ALTER TABLE txns ADD COLUMN card TEXT');
          if (from < 8) {
            await db.execute('ALTER TABLE accounts ADD COLUMN perf_min INTEGER');
            await db.execute('ALTER TABLE accounts ADD COLUMN perf_cap INTEGER');
            await db.execute('ALTER TABLE accounts ADD COLUMN perf_start INTEGER');
          }
          if (from < 10) await db.execute('ALTER TABLE txns ADD COLUMN hidden INTEGER');
          if (from < 9) {
            await db.execute('ALTER TABLE accounts ADD COLUMN pay_day INTEGER');
            await db.execute('ALTER TABLE accounts ADD COLUMN bill_start INTEGER');
          }
        },
        onCreate: (db, v) async {
          final b = db.batch();
          b.execute('''CREATE TABLE txns(
            id TEXT PRIMARY KEY, type INTEGER NOT NULL, date TEXT NOT NULL, amount INTEGER NOT NULL,
            category TEXT, account TEXT NOT NULL, to_account TEXT, memo TEXT, created INTEGER, recur_id TEXT, author TEXT,
            raw TEXT, checked INTEGER, time TEXT, cancelled INTEGER, refunded INTEGER, card TEXT, hidden INTEGER)''');
          b.execute('CREATE INDEX txns_date ON txns(date)');
          b.execute('''CREATE TABLE accounts(
            id TEXT PRIMARY KEY, name TEXT NOT NULL, grp INTEGER NOT NULL, initial INTEGER NOT NULL, sort INTEGER,
            perf_min INTEGER, perf_cap INTEGER, perf_start INTEGER, pay_day INTEGER, bill_start INTEGER)''');
          b.execute('''CREATE TABLE recurring(
            id TEXT PRIMARY KEY, type INTEGER NOT NULL, amount INTEGER NOT NULL, category TEXT,
            account TEXT NOT NULL, to_account TEXT, memo TEXT, day INTEGER NOT NULL, next TEXT NOT NULL)''');
          b.execute('CREATE TABLE settings(key TEXT PRIMARY KEY, value TEXT)');
          await b.commit(noResult: true);
        },
      ),
    );
  }

  Future<void> close() => _db.close();

  Future<void> _put(String table, Map<String, Object?> row) =>
      _db.insert(table, row, conflictAlgorithm: ConflictAlgorithm.replace);

  @override
  Future<List<Txn>> loadTxns() async => (await _db.query('txns', orderBy: 'date, created')).map(Txn.fromMap).toList();
  @override
  Future<void> saveTxn(Txn t) => _put('txns', t.toMap());
  @override
  Future<void> deleteTxn(String id) => _db.delete('txns', where: 'id = ?', whereArgs: [id]);

  @override
  Future<List<Account>> loadAccounts() async =>
      (await _db.query('accounts', orderBy: 'sort')).map(Account.fromMap).toList();
  @override
  Future<void> saveAccount(Account a) => _put('accounts', a.toMap());
  @override
  Future<void> deleteAccount(String id) => _db.delete('accounts', where: 'id = ?', whereArgs: [id]);

  @override
  Future<List<Recurring>> loadRecurring() async => (await _db.query('recurring')).map(Recurring.fromMap).toList();
  @override
  Future<void> saveRecurring(Recurring r) => _put('recurring', r.toMap());
  @override
  Future<void> deleteRecurring(String id) => _db.delete('recurring', where: 'id = ?', whereArgs: [id]);

  @override
  Future<String?> getSetting(String key) async {
    final r = await _db.query('settings', where: 'key = ?', whereArgs: [key]);
    return r.isEmpty ? null : r.first['value'] as String?;
  }

  @override
  Future<void> setSetting(String key, String value) => _put('settings', {'key': key, 'value': value});

  @override
  Future<void> replaceAll({
    required List<Txn> txns,
    required List<Account> accounts,
    required List<Recurring> recurring,
  }) => _db.transaction((tx) async {
    final b = tx.batch();
    b.delete('txns');
    b.delete('accounts');
    b.delete('recurring');
    for (final t in txns) {
      b.insert('txns', t.toMap());
    }
    for (final a in accounts) {
      b.insert('accounts', a.toMap());
    }
    for (final r in recurring) {
      b.insert('recurring', r.toMap());
    }
    await b.commit(noResult: true);
  });
}
