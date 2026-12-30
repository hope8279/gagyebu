import 'dart:convert';

import '../state/ledger.dart';
import '../ui/format.dart' show won;
import 'capture.dart' show pushQueueKey, readPushQueue;

/// 카드 실적 알림 하나.
class PerfAlert {
  PerfAlert(this.key, this.text, {this.title = '카드 실적'});

  /// 알림 제목 (‘카드 실적’ 또는 ‘카드 결제 예정’).
  final String title;

  /// 같은 알림을 두 번 보내지 않으려는 열쇠 (카드·기간·종류).
  final String key;
  final String text;
}

/// 지금 보낼 만한 카드 실적 알림들 (이미 보낸 것도 포함, 거르는 건 [takeNewPerfAlerts]).
/// - 실적 달성, 혜택 한도 다 씀
/// - 기간이 5일 남았는데 실적이 모자라면 한 번, 2일 남았을 때 한 번 더
/// [family] 면 가족에게 보낼 것: 나만 보기 내역을 빼고 계산해요.
List<PerfAlert> perfAlerts(Ledger l, {bool family = false}) {
  final out = <PerfAlert>[];
  for (final p in l.cardPerfs(family: family)) {
    final name = p.account.name;
    final k = 'perf:${p.account.id}:${p.start.year}-${p.start.month}-${p.start.day}';
    if (p.met) out.add(PerfAlert('$k:met', '$name 이번 달 실적 ${won(p.min)}원을 채웠어요 (지금 ${won(p.spent)}원)'));
    if (p.capReached) out.add(PerfAlert('$k:cap', '$name 혜택 한도 ${won(p.cap)}원을 다 썼어요. 이제 다른 카드를 쓰세요'));
    if (p.min > 0 && !p.met && p.daysLeft <= 5) {
      final text = '$name 실적이 ${won(p.remaining)}원 모자라요 (기간 끝까지 ${p.daysLeft}일)';
      if (p.daysLeft <= 2) {
        out.add(PerfAlert('$k:short2', text));
      } else {
        out.add(PerfAlert('$k:short5', text));
      }
    }
  }
  // 카드 결제 예정: 결제일 3일 전부터 결제일까지 한 번
  for (final b in l.cardBillsFor(family: family)) {
    final left = b.payDate.difference(l.today).inDays;
    if (left < 0 || left > 3 || b.amount <= 0) continue;
    final p = b.payDate;
    out.add(
      PerfAlert(
        'bill:${b.account.id}:${p.year}-${p.month}-${p.day}',
        '${b.account.name} ${p.month}월 ${p.day}일 결제 예정 ${won(b.amount)}원 '
            '(${b.start.month}/${b.start.day}~${b.end.month}/${b.end.day} 사용분)',
        title: '카드 결제 예정',
      ),
    );
  }
  return out;
}

const _sentKey = 'perf.sent';
const _familySentKey = 'perf.sentFamily';

/// 아직 보내지 않은 알림만 골라 ‘보냄’으로 표시해요.
/// 2일 남음 알림을 보내면 5일 남음 알림은 건너뛴 것으로 쳐요.
Future<List<PerfAlert>> takeNewPerfAlerts(Ledger l, {bool family = false}) async {
  final key = family ? _familySentKey : _sentKey;
  List<String> sent;
  try {
    // 가족용 목록이 아직 없으면 (예전 버전) 지금까지 보낸 목록에서 이어가요
    final saved = await l.store.getSetting(key) ?? await l.store.getSetting(_sentKey) ?? '[]';
    sent = (jsonDecode(saved) as List).cast<String>();
  } catch (_) {
    sent = [];
  }
  final fresh = [
    for (final a in perfAlerts(l, family: family))
      if (!sent.contains(a.key)) a,
  ];
  if (fresh.isEmpty) {
    if (family) await l.store.setSetting(key, jsonEncode(sent));
    return fresh;
  }
  for (final a in fresh) {
    sent.add(a.key);
    if (a.key.endsWith(':short2')) sent.add(a.key.replaceFirst(':short2', ':short5'));
  }
  if (sent.length > 200) sent.removeRange(0, sent.length - 200);
  await l.store.setSetting(key, jsonEncode(sent));
  return fresh;
}

/// 카드 실적을 확인해서 새 알림이 있으면
///  - 이 폰에 알림을 띄우고 ([local])
///  - 가족 가계부면 가족에게도 보내요 (다음 동기화 때 ‘결제 알림’과 같은 길로)
/// 보낸 알림 수를 돌려줘요.
Future<int> runPerfCheck(Ledger l, {required Future<void> Function(String title, String body) local}) async {
  final hh = await l.store.getSetting('sync.household');
  final forFamily = hh != null && hh.isNotEmpty ? await takeNewPerfAlerts(l, family: true) : <PerfAlert>[];
  final fresh = await takeNewPerfAlerts(l);
  for (final a in fresh) {
    try {
      await local(a.title, a.text);
    } catch (_) {}
  }
  if (forFamily.isNotEmpty) {
    final q = await readPushQueue(l);
    for (final a in forFamily) {
      q.add({'kind': 'perf', 'title': a.title, 'memo': a.text, 'amount': 0});
    }
    if (q.length > 20) q.removeRange(0, q.length - 20);
    await l.store.setSetting(pushQueueKey, jsonEncode(q));
  }
  return fresh.length > forFamily.length ? fresh.length : forFamily.length;
}
