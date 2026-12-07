import 'package:flutter_test/flutter_test.dart';
import 'package:gagyebu/data/prefs_store.dart';
import 'package:gagyebu/models/models.dart';
import 'package:gagyebu/state/ledger.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('웹앱 저장소: 다시 열어도 기록이 남아요', () async {
    SharedPreferences.setMockInitialValues({});
    final now = DateTime(2026, 12, 7, 9);
    final l = Ledger(PrefsStore(), clock: () => now);
    await l.load();
    await l.clearAll();
    await l.saveTxn(
      Txn(
        id: 'a',
        type: TxType.expense,
        date: DateTime(2026, 12, 7),
        amount: 4500,
        category: '카페·간식',
        accountId: 'card',
        memo: '커피',
        author: '엄마',
      ),
    );
    await l.setBudget(900000);

    final l2 = Ledger(PrefsStore(), clock: () => now); // 앱을 다시 연 것처럼
    await l2.load();
    expect(l2.txns.single.memo, '커피');
    expect(l2.txns.single.author, '엄마');
    expect(l2.budget, 900000);
    expect(l2.hasSample, isFalse);
    expect(l2.accounts.length, 4);
  });
}
