import 'dart:convert';

import '../models/models.dart';
import '../state/ledger.dart';
import 'filters.dart';
import 'parser.dart';

/// asked: 취소 알림인데 원래 결제를 정하지 못해서 사용자에게 물어봐요.
enum CaptureOutcome { added, cancelled, asked, duplicate, ignored, blocked }

class CaptureResult {
  CaptureResult(this.outcome, [this.txn]);
  final CaptureOutcome outcome;
  final Txn? txn;
}

/// 읽은 결제를 가계부에 넣어요.
/// - 같은 결제(문자 + 앱 알림)는 한 번만
/// - 취소 문자면 원래 결제를 ‘취소됨’으로 (어느 결제인지 모르면 물어봐요)
/// - 처음 보는 카드사·은행이면 계좌를 만들어요
/// - 전에 같은 가게에서 쓴 분류가 있으면 그걸 따라가요
class Capturer {
  Capturer(this.ledger);
  final Ledger ledger;
  List<String>? _seen;
  List<Map<String, dynamic>>? _recent;
  CaptureFilters? _filters;

  /// 다른 앱이 같은 결제를 이만큼 안에 또 알려 주면 하나로 합쳐요 (예: 삼성 월렛 + 카드사 앱).
  static const mergeWindow = Duration(seconds: 30);

  /// 다른 곳(백그라운드 기록 / 화면 / 설정)이 바꿨을 수 있으니 다시 읽게 해요.
  void forgetCache() {
    _seen = null;
    _recent = null;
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

  Future<List<Map<String, dynamic>>> _recentList() async {
    if (_recent != null) return _recent!;
    final s = await ledger.store.getSetting('capture.recent');
    return _recent = s == null || s.isEmpty
        ? <Map<String, dynamic>>[]
        : (jsonDecode(s) as List).cast<Map<String, dynamic>>();
  }

  Future<void> _rememberRecent(Txn t, ParsedPayment p, DateTime at, String app) async {
    final list = await _recentList();
    list.add({'id': t.id, 'kind': p.kind.name, 'amount': p.amount, 'at': at.millisecondsSinceEpoch, 'app': app});
    final cut = at.subtract(const Duration(minutes: 10)).millisecondsSinceEpoch;
    list.removeWhere((e) => (e['at'] as int) < cut);
    if (list.length > 30) list.removeRange(0, list.length - 30);
    await ledger.store.setSetting('capture.recent', jsonEncode(list));
  }

  Future<void> _rememberCancel(ParsedPayment p, DateTime at, String app) async {
    final list = await _recentList();
    list.add({'id': '', 'kind': p.kind.name, 'amount': p.amount, 'at': at.millisecondsSinceEpoch, 'app': app});
    await ledger.store.setSetting('capture.recent', jsonEncode(list));
  }

  /// 10분 안에 다른 앱이 같은 금액의 취소를 알려 줬는지 (카드사 앱 + 페이 앱 등).
  Future<bool> _cancelFromOtherApp(ParsedPayment p, DateTime at, String app) async {
    if (app.isEmpty) return false;
    return (await _recentList()).any(
      (e) =>
          e['kind'] == p.kind.name &&
          e['amount'] == p.amount &&
          e['app'] != app &&
          (at.millisecondsSinceEpoch - (e['at'] as int)).abs() <= const Duration(minutes: 10).inMilliseconds,
    );
  }

  /// 30초 안에 다른 앱이 알려 준 같은 금액의 자동 기록.
  Future<Txn?> _sameFromOtherApp(ParsedPayment p, DateTime at, String app) async {
    for (final e in (await _recentList()).reversed) {
      if (e['kind'] != p.kind.name || e['amount'] != p.amount || e['app'] == app) continue;
      final diff = (at.millisecondsSinceEpoch - (e['at'] as int)).abs();
      if (diff > mergeWindow.inMilliseconds) continue;
      final t = ledger.txns.where((x) => x.id == e['id']).firstOrNull;
      if (t != null) return t;
    }
    return null;
  }

  /// 2분 안에 기록된 같은 금액의 자동 기록 (보낸 앱은 상관없이).
  Future<Txn?> _sameRecent(ParsedPayment p, DateTime at) async {
    for (final e in (await _recentList()).reversed) {
      if (e['kind'] != p.kind.name || e['amount'] != p.amount) continue;
      if ((at.millisecondsSinceEpoch - (e['at'] as int)).abs() > const Duration(minutes: 2).inMilliseconds) continue;
      final t = ledger.txns.where((x) => x.id == e['id']).firstOrNull;
      if (t != null) return t;
    }
    return null;
  }

  /// 아무 알림에나 들어갈 수 있는 일반적인 계좌 이름은 이름으로 찾지 않아요.
  /// 결제 앱 이름도 빼요: 어느 카드에서 돈이 나갔는지는 카드사 알림이 더 확실해요.
  static const _genericNames = {
    '현금', '신용카드', '체크카드', '카드', '통장', '계좌', '은행', '지갑', '기본', //
    '토스', '토스페이', '카카오페이', '네이버페이', '페이코', '삼성페이', '월렛', '삼성월렛',
  };

  /// 알림 글(또는 보낸 앱 이름)에 내가 만든 계좌 이름이 그대로 있으면 그 계좌. 여럿이면 긴 이름.
  Account? ownAccount(String text) {
    final flat = text.replaceAll(RegExp(r'\s'), '').toLowerCase();
    if (flat.isEmpty) return null;
    Account? best;
    var bestLen = 0;
    for (final a in ledger.accounts) {
      final n = a.name.replaceAll(RegExp(r'\s'), '').toLowerCase();
      if (n.length < 2 || _genericNames.contains(n)) continue;
      if (flat.contains(n) && n.length > bestLen) {
        best = a;
        bestLen = n.length;
      }
    }
    return best;
  }

  /// 계좌를 얼마나 확실히 알아냈나: 2 = 알림 글에 계좌 이름, 1 = 보낸 앱 이름에 계좌 이름, 0 = 아님.
  int _ownScore(Account a, String raw, String app) {
    if (ownAccount(raw)?.id == a.id) return 2;
    if (ownAccount(app)?.id == a.id) return 1;
    return 0;
  }

  /// 먼저 기록된 내역에 빠진 정보(가게 이름, 카드사 계좌)를 채우고 원문을 덧붙여요.
  Future<Txn> _merge(Txn t, ParsedPayment p, {String app = ''}) async {
    var memo = t.memo;
    if (memo.trim().isEmpty && p.merchant.isNotEmpty) memo = p.merchant;
    // 계좌는 실제로 돈이 나간 카드를 우선해요 (토스·삼성페이 알림 + 카드사 알림이면 카드사 쪽)
    var accountId = t.accountId;
    final cur = ledger.accounts.where((a) => a.id == t.accountId).firstOrNull;
    // 1) 내가 만든 계좌 이름이 들어 있는 알림이 가장 확실해요 (먼저 정한 것보다 확실할 때만 바꿔요)
    final own = ownAccount(p.raw) ?? ownAccount(app);
    final curScore = cur == null ? 0 : _ownScore(cur, t.raw, '');
    if (own != null) {
      final newScore = _ownScore(own, p.raw, app);
      if (own.id != t.accountId && newScore > curScore) accountId = own.id;
    } else if (curScore == 0 && p.source.isNotEmpty) {
      // 2) 카드사 이름: 실제로 돈이 나간 카드를 우선해요
      final key = p.source.replaceAll(RegExp(r'카드$|뱅크$'), '').replaceAll('KB', '').trim();
      final matches = cur != null && (cur.name.contains(key) || cur.name.contains(p.source));
      final newIsCard = p.source.endsWith('카드');
      final curIsCard = cur != null && cur.name.contains('카드') && cur.name != '신용카드' && cur.name != '카드';
      if (!matches && (cur == null || newIsCard || !curIsCard)) accountId = await accountFor(p, app: app);
    }
    final raw = [t.raw, cleanRaw(p.raw)].where((r) => r.trim().isNotEmpty).join('\n\n');
    var category = t.category;
    if ((category.isEmpty || category == '기타') && memo != t.memo) {
      category = guessCategory(memo, p.kind, history: ledger.rememberedCategory(t.type, memo));
    }
    // 카드 단서: 카드사 알림의 마스킹 번호가 상품 이름보다 확실해요
    final card = p.cardDigits ?? (t.card.isEmpty ? p.cardName : null);
    final m = t.copyWith(memo: memo, accountId: accountId, raw: raw, category: category, card: card);
    await ledger.saveTxn(m);
    return m;
  }

  /// ‘매출접수’ 알림의 결제가 이미 기록돼 있으면 그 내역.
  /// - 결제: 7일 안에 같은 금액·같은 가게·같은 계좌 (승인 알림이나 직접 입력)
  /// - 취소: 60일 안에 같은 금액·같은 가게로 이미 취소 처리된 것 (다른 달 결제까지 취소하지 않게)
  Future<Txn?> _alreadyPosted(ParsedPayment p, String app) async {
    final cancel = p.kind == PayKind.cancel;
    final day = dateOnly(p.time);
    String flat(String s) => s.replaceAll(RegExp(r'\s'), '').toLowerCase();
    final m = flat(p.merchant);
    final found = [
      for (final t in ledger.txns)
        if (t.type == TxType.expense && (t.date.difference(day).inHours / 24).round().abs() <= (cancel ? 60 : 7))
          if (cancel ? (t.cancelled && t.amount == p.amount) || t.refunded == p.amount : t.amount == p.amount)
            // 한쪽에 가게 이름이 없으면 같은 가게로 봐요
            if (m.isEmpty || t.memo.trim().isEmpty || flat(t.memo).contains(m) || m.contains(flat(t.memo))) t,
    ];
    if (found.isEmpty) return null;
    if (cancel) return found.last;
    final accountId = await accountFor(p, app: app);
    return found.where((t) => t.accountId == accountId).lastOrNull;
  }

  Future<CaptureResult> handleText(String text, {DateTime? now, String app = '', String title = ''}) async {
    if ((await filters()).blockedBy(text, title: title, app: app) != null) {
      return CaptureResult(CaptureOutcome.blocked);
    }
    final p = parsePayment(text, now: now ?? DateTime.now(), app: app);
    if (p == null) return CaptureResult(CaptureOutcome.ignored);
    return handle(p, at: now ?? DateTime.now(), app: app);
  }

  /// [at] 은 알림이 온 시각, [app] 은 보낸 앱 (자동 기록일 때만).
  Future<CaptureResult> handle(ParsedPayment p, {DateTime? at, String app = ''}) async {
    final seen = await _seenKeys();
    if (seen.contains(p.dedupeKey)) {
      // 같은 결제를 다른 앱이 같은 분에 또 알려 줬어요 → 빠진 정보(카드사 계좌 등)만 채워요
      final same = at == null || p.kind == PayKind.cancel ? null : await _sameRecent(p, at);
      return CaptureResult(CaptureOutcome.duplicate, same == null ? null : await _merge(same, p, app: app));
    }
    if (at != null && p.kind != PayKind.cancel) {
      final same = await _sameFromOtherApp(p, at, app);
      if (same != null) {
        await _remember(p.dedupeKey);
        return CaptureResult(CaptureOutcome.duplicate, await _merge(same, p, app: app));
      }
    }
    if (p.kind == PayKind.cancel) {
      // 똑같은 취소 알림이 또 왔어요 → 다른 결제까지 취소하지 않게
      final raw = cleanRaw(p.raw);
      final done = ledger.txns.where((t) => (t.cancelled || t.refunded > 0) && t.raw.contains(raw)).firstOrNull;
      if (raw.isNotEmpty && done != null) return CaptureResult(CaptureOutcome.duplicate, done);
      // 이미 물어본 취소, 또는 다른 앱이 방금 알려 준 같은 금액의 취소
      final asked = ledger.pendingCancels.any(
        (c) => c.raw == raw || (p.posted && !c.done && c.amount == p.amount && c.merchant == p.merchant),
      );
      if (asked || (at != null && await _cancelFromOtherApp(p, at, app))) {
        await _remember(p.dedupeKey);
        return CaptureResult(CaptureOutcome.duplicate);
      }
    }
    if (p.posted) {
      final same = await _alreadyPosted(p, app);
      if (same != null) {
        await _remember(p.dedupeKey);
        return CaptureResult(CaptureOutcome.duplicate, same);
      }
    }
    await _remember(p.dedupeKey);

    if (p.kind == PayKind.cancel) {
      if (at != null && app.isNotEmpty) await _rememberCancel(p, at, app);
      final accountId = knownAccount(p, app: app)?.id;
      final orig = findOriginal(p, accountId: accountId);
      if (orig != null) {
        return CaptureResult(CaptureOutcome.cancelled, await applyCancel(ledger, orig, p.amount, cleanRaw(p.raw)));
      }
      // 이미 취소 처리된 같은 결제가 있으면 같은 취소를 다시 알려 준 것
      final done = await _alreadyPosted(p, app);
      if (done != null) return CaptureResult(CaptureOutcome.duplicate, done);
      await ledger.addCancel(
        PendingCancel(
          id: ledger.newId(),
          amount: p.amount,
          merchant: p.merchant,
          day: dateOnly(p.time),
          raw: cleanRaw(p.raw),
          accountId: accountId,
        ),
      );
      return CaptureResult(CaptureOutcome.asked);
    }

    var t = await toTxn(p, checked: false, app: app);
    // 조용히 기록하기: 저장된 값을 바로 읽어요 (화면과 백그라운드가 따로 돌아서)
    if (ledger.shared && await ledger.store.getSetting(Ledger.quietKey) == '1') t = t.copyWith(hidden: true);
    await ledger.saveTxn(t);
    if (at != null) await _rememberRecent(t, p, at, app);
    await queuePush(ledger, t);
    return CaptureResult(CaptureOutcome.added, t);
  }

  /// 취소 문자에 맞는 원래 결제 (60일 안, 아직 취소 안 된 지출, 가장 최근 것).
  /// 1) 금액(또는 부분 취소 뒤 남은 금액)이 같고 가게 이름이 비슷한 것
  /// 2) 없으면 부분 취소: 같은 가게이고 남은 금액이 취소 금액보다 큰 것.
  ///    가게 이름이 있어야 하고, 맞는 결제가 딱 하나일 때만 (여럿이면 틀릴 수 있어서 건드리지 않아요)
  /// 3) 카드를 알면([accountId]) 같은 카드 결제를 먼저 봐요
  Txn? findOriginal(ParsedPayment p, {String? accountId}) {
    final all = cancelCandidates(
      ledger,
      amount: p.amount,
      merchant: p.merchant,
      accountId: accountId,
      day: dateOnly(p.time),
    );
    final exact = all.where((t) => t.net == p.amount || t.amount == p.amount).firstOrNull;
    if (exact != null || p.merchant.isEmpty) return exact;
    final ours = all.where((t) => t.accountId == accountId).toList();
    if (ours.length == 1) return ours.single;
    return all.length == 1 ? all.single : null;
  }

  /// 결제 → 내역 (저장은 안 해요). 붙여넣기 화면에서 미리 채울 때도 써요.
  /// 자동 기록은 [checked] 를 false 로 둬서 나중에 ‘자동 기록 확인’에서 볼 수 있어요.
  Future<Txn> toTxn(ParsedPayment p, {bool checked = true, String app = ''}) async {
    final accountId = await accountFor(p, app: app);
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
  /// 먼저 알림 글·보낸 앱 이름에서 내가 만든 계좌 이름을 찾고, 없으면 카드사 이름으로 찾아요.
  Future<String> accountFor(ParsedPayment p, {String app = ''}) async {
    final known = knownAccount(p, app: app);
    if (known != null) return known.id;
    final src = p.source;
    if (src.isEmpty) {
      return (ledger.accounts.where((a) => a.group == AccountGroup.card).firstOrNull ?? ledger.accounts.firstOrNull)
              ?.id ??
          (await _create('카드', AccountGroup.card)).id;
    }
    final isBank = src.contains('뱅크') || src == '토스' || src == '카카오페이' || p.kind == PayKind.income;
    return (await _create(src, isBank ? AccountGroup.bank : AccountGroup.card)).id;
  }

  /// 알림에서 알아낸 계좌. 모르거나 아직 없는 계좌면 null (새로 만들지 않아요).
  Account? knownAccount(ParsedPayment p, {String app = ''}) {
    final own = ownAccount(p.raw) ?? ownAccount(app);
    if (own != null || p.source.isEmpty) return own;
    final key = p.source.replaceAll(RegExp(r'카드$|뱅크$'), '').replaceAll('KB', '').trim();
    return ledger.accounts.where((a) => a.name.contains(key) || a.name.contains(p.source)).firstOrNull;
  }

  Future<Account> _create(String name, AccountGroup g) async {
    final a = ledger.newAccount(name, g, 0);
    await ledger.saveAccount(a);
    return a;
  }
}

/// 이 취소의 원래 결제일 수 있는 지출: 60일 안, 아직 남은 금액이 취소 금액 이상, 같은 가게.
/// 가게 이름을 모르면 같은 카드의 지출. 같은 카드 먼저, 그 안에서는 최근 순.
List<Txn> cancelCandidates(
  Ledger l, {
  required int amount,
  required String merchant,
  String? accountId,
  required DateTime day,
}) {
  final from = day.subtract(const Duration(days: 60));
  bool same(Txn t) => merchant.isEmpty
      ? accountId == null || t.accountId == accountId
      : t.memo.isNotEmpty && (t.memo.contains(merchant) || merchant.contains(t.memo));
  return [
    for (final t in l.txns)
      if (t.type == TxType.expense &&
          !t.cancelled &&
          !t.date.isBefore(from) &&
          (t.net >= amount || t.amount == amount) &&
          same(t))
        t,
  ]..sort((a, b) {
    final mine = (b.accountId == accountId ? 1 : 0) - (a.accountId == accountId ? 1 : 0);
    if (mine != 0) return mine;
    final d = b.date.compareTo(a.date);
    if (d != 0) return d;
    final t = b.time.compareTo(a.time);
    return t != 0 ? t : b.createdAt.compareTo(a.createdAt);
  });
}

/// 원래 결제에서 취소 금액을 빼요. 지우지 않고 ‘취소됨’(또는 부분 취소)으로 남기고, 취소 알림 원문도 덧붙여요.
/// 부분 취소를 앱이 짐작했으면 ‘자동 기록 확인’에 다시 올려 사람이 보게 해요 ([chosen] 이면 직접 고른 것).
Future<Txn> applyCancel(Ledger ledger, Txn orig, int amount, String cancelRaw, {bool chosen = false}) async {
  final raw = [orig.raw, cancelRaw].where((r) => r.trim().isNotEmpty).join('\n\n');
  final marked = amount < orig.net
      ? orig.copyWith(refunded: orig.refunded + amount, raw: raw, checked: chosen ? null : false)
      : orig.copyWith(cancelled: true, raw: raw);
  await ledger.saveTxn(marked);
  await queuePush(ledger, marked, cancelAmount: amount);
  return marked;
}

/// 물어본 취소에 답했어요: 고른 결제 [t] 에서 빼거나, null 이면 무시.
Future<void> resolveCancel(Ledger l, PendingCancel c, Txn? t) async {
  await l.finishCancel(c.id);
  if (t != null) await applyCancel(l, t, c.amount, c.raw, chosen: true);
}

/// 가족 가계부일 때, 자동으로 기록된 결제를 가족에게 알릴 대기열에 넣어요.
/// 서버에 올린 다음 [SyncService] 가 보내요 (가족이 알림을 눌렀을 때 이미 보이게).
const pushQueueKey = 'push.pending';

/// [cancelAmount] 가 있으면 결제 취소 알림 (부분 취소면 취소된 금액).
Future<void> queuePush(Ledger ledger, Txn t, {int? cancelAmount}) async {
  if (t.hidden) return; // 나만 보기
  final hh = await ledger.store.getSetting('sync.household');
  if (hh == null || hh.isEmpty) return;
  final q = await readPushQueue(ledger);
  q.add({
    'id': t.id, // 보내기 전에 숨기면 빼려고 (서버에는 안 보내요)
    'memo': t.memo,
    'amount': cancelAmount ?? t.amount,
    'kind': cancelAmount != null ? 'cancel' : (t.type == TxType.income ? 'income' : 'expense'),
  });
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
