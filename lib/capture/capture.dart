import 'dart:convert';

import '../models/models.dart';
import '../state/ledger.dart';
import 'filters.dart';
import 'parser.dart';

enum CaptureOutcome { added, cancelled, duplicate, ignored, blocked }

class CaptureResult {
  CaptureResult(this.outcome, [this.txn]);
  final CaptureOutcome outcome;
  final Txn? txn;
}

/// 읽은 결제를 가계부에 넣어요.
/// - 같은 결제(문자 + 앱 알림)는 한 번만
/// - 취소 문자면 원래 결제를 지워요
/// - 처음 보는 카드사·은행이면 계좌를 만들어요
/// - 전에 같은 가게에서 쓴 분류가 있으면 그걸 따라가요
class Capturer {
  Capturer(this.ledger);
  final Ledger ledger;
  List<String>? _seen;
  CaptureFilters? _filters;

  /// 다른 곳(백그라운드 기록 / 화면 / 설정)이 바꿨을 수 있으니 다시 읽게 해요.
  void forgetCache() {
    _seen = null;
    _filters = null;
  }

  Future<CaptureFilters> filters() async => _filters ??= await CaptureFilters.load(ledger.store);

  Future<List<String>> _seenKeys() async {
    if (_seen != null) return _seen!;
    final s = await ledger.store.getSetting('capture.seen');
    return _seen = s == null || s.isEmpty ? <String>[] : (jsonDecode(s) as List).cast<String>();
  }

  Future<void> _remember(String key) async {
    final seen = await _seenKeys();
    seen.add(key);
    if (seen.length > 300) seen.removeRange(0, seen.length - 300);
    await ledger.store.setSetting('capture.seen', jsonEncode(seen));
  }

  Future<CaptureResult> handleText(String text, {DateTime? now, String app = '', String title = ''}) async {
    if ((await filters()).blockedBy(text, title: title, app: app) != null) {
      return CaptureResult(CaptureOutcome.blocked);
    }
    final p = parsePayment(text, now: now ?? DateTime.now(), app: app);
    if (p == null) return CaptureResult(CaptureOutcome.ignored);
    return handle(p);
  }

  Future<CaptureResult> handle(ParsedPayment p) async {
    final seen = await _seenKeys();
    if (seen.contains(p.dedupeKey)) return CaptureResult(CaptureOutcome.duplicate);
    await _remember(p.dedupeKey);

    if (p.kind == PayKind.cancel) {
      final orig = findOriginal(p);
      if (orig == null) return CaptureResult(CaptureOutcome.ignored);
      await ledger.deleteTxn(orig.id);
      return CaptureResult(CaptureOutcome.cancelled, orig);
    }

    final t = await toTxn(p, checked: false);
    await ledger.saveTxn(t);
    await queuePush(ledger, t);
    return CaptureResult(CaptureOutcome.added, t);
  }

  /// 취소 문자에 맞는 원래 결제: 같은 금액, 60일 안, 가게 이름이 비슷한 가장 최근 지출.
  Txn? findOriginal(ParsedPayment p) {
    final from = p.time.subtract(const Duration(days: 60));
    Txn? best;
    for (final t in ledger.txns) {
      if (t.type != TxType.expense || t.amount != p.amount || t.date.isBefore(dateOnly(from))) continue;
      final m = p.merchant;
      final similar = m.isEmpty || t.memo.contains(m) || m.contains(t.memo);
      if (!similar) continue;
      if (best == null || t.date.isAfter(best.date) || t.date == best.date && t.createdAt > best.createdAt) best = t;
    }
    return best;
  }

  /// 결제 → 내역 (저장은 안 해요). 붙여넣기 화면에서 미리 채울 때도 써요.
  /// 자동 기록은 [checked] 를 false 로 둬서 나중에 ‘자동 기록 확인’에서 볼 수 있어요.
  Future<Txn> toTxn(ParsedPayment p, {bool checked = true}) async {
    final accountId = await accountFor(p);
    final type = p.kind == PayKind.income ? TxType.income : TxType.expense;
    // 1) 가게별로 기억한 분류  2) 예전에 확인한 같은 가게 내역
    var history = ledger.rememberedCategory(type, p.merchant);
    if (history == null && p.merchant.isNotEmpty) {
      final k = Ledger.merchantKey(type, p.merchant);
      for (final t in ledger.txns.reversed) {
        // ‘기타’는 짐작이 안 된 것이라 따라가지 않아요 (모두 확인으로 확인된 것 포함)
        if (t.checked &&
            t.type == type &&
            t.category.isNotEmpty &&
            t.category != '기타' &&
            Ledger.merchantKey(t.type, t.memo) == k) {
          history = t.category;
          break;
        }
      }
    }
    return paymentToTxn(
      p,
      id: ledger.newId(),
      accountId: accountId,
      category: guessCategory(p.merchant, p.kind, history: history),
      author: ledger.author,
      checked: checked,
    );
  }

  /// 카드사·은행 이름에 맞는 계좌. 없으면 만들어요.
  Future<String> accountFor(ParsedPayment p) async {
    final src = p.source;
    if (src.isEmpty) {
      return (ledger.accounts.where((a) => a.group == AccountGroup.card).firstOrNull ?? ledger.accounts.firstOrNull)
              ?.id ??
          (await _create('카드', AccountGroup.card)).id;
    }
    final key = src.replaceAll(RegExp(r'카드$|뱅크$'), '').replaceAll('KB', '').trim();
    for (final a in ledger.accounts) {
      if (a.name.contains(key) || a.name.contains(src)) return a.id;
    }
    final isBank = src.contains('뱅크') || src == '토스' || src == '카카오페이' || p.kind == PayKind.income;
    return (await _create(src, isBank ? AccountGroup.bank : AccountGroup.card)).id;
  }

  Future<Account> _create(String name, AccountGroup g) async {
    final a = ledger.newAccount(name, g, 0);
    await ledger.saveAccount(a);
    return a;
  }
}

/// 가족 가계부일 때, 자동으로 기록된 결제를 가족에게 알릴 대기열에 넣어요.
/// 서버에 올린 다음 [SyncService] 가 보내요 (가족이 알림을 눌렀을 때 이미 보이게).
const pushQueueKey = 'push.pending';

Future<void> queuePush(Ledger ledger, Txn t) async {
  final hh = await ledger.store.getSetting('sync.household');
  if (hh == null || hh.isEmpty) return;
  final q = await readPushQueue(ledger);
  q.add({'memo': t.memo, 'amount': t.amount, 'kind': t.type == TxType.income ? 'income' : 'expense'});
  if (q.length > 20) q.removeRange(0, q.length - 20);
  await ledger.store.setSetting(pushQueueKey, jsonEncode(q));
}

Future<List<Map<String, Object?>>> readPushQueue(Ledger ledger) async {
  try {
    return [for (final m in jsonDecode(await ledger.store.getSetting(pushQueueKey) ?? '[]') as List) (m as Map).cast()];
  } catch (_) {
    return [];
  }
}
