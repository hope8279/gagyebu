import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../capture/capture.dart';
import '../models/models.dart';
import '../state/ledger.dart';
import 'format.dart';

/// ‘동네몰 8,900원 취소 · 어느 결제인가요?’ 줄. 앱이 원래 결제를 못 정한 취소 알림이 있을 때만 보여요.
class CancelAskBanner extends StatelessWidget {
  const CancelAskBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final open = context.watch<Ledger>().openCancels;
    if (open.isEmpty) return const SizedBox.shrink();
    final c = open.first;
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: cs.errorContainer,
      child: InkWell(
        key: const Key('cancelAsk'),
        onTap: () => showModalBottomSheet<void>(
          context: context,
          isScrollControlled: true,
          showDragHandle: true,
          builder: (_) => _CancelSheet(c),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(
            children: [
              Icon(Icons.undo, size: 20, color: cs.onErrorContainer),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  '${_title(c)} · 어느 결제인가요?${open.length > 1 ? ' (외 ${open.length - 1}건)' : ''}',
                  style: TextStyle(color: cs.onErrorContainer, fontSize: 15, fontWeight: FontWeight.w600),
                ),
              ),
              Icon(Icons.chevron_right, color: cs.onErrorContainer),
            ],
          ),
        ),
      ),
    );
  }
}

String _title(PendingCancel c) => '${c.merchant.isEmpty ? '' : '${c.merchant} '}${won(c.amount)}원 취소';

class _CancelSheet extends StatelessWidget {
  const _CancelSheet(this.c);
  final PendingCancel c;

  @override
  Widget build(BuildContext context) {
    final l = context.watch<Ledger>();
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    final items = cancelCandidates(l, amount: c.amount, merchant: c.merchant, accountId: c.accountId, day: c.day);
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.75),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
              child: Text(_title(c), style: Theme.of(context).textTheme.titleLarge),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(
                items.isEmpty
                    ? '최근 60일 안에 맞는 결제를 찾지 못했어요. 원래 결제를 직접 입력하면 여기에 나와요.'
                    : '어느 결제가 취소됐는지 골라 주세요. 고른 결제에서 취소 금액만 빠져요.',
                style: TextStyle(color: muted, fontSize: 14, height: 1.4),
              ),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final t in items)
                    ListTile(
                      key: Key('cancel-${t.id}'),
                      title: Text(t.memo.isEmpty ? t.category : t.memo),
                      subtitle: Text(
                        '${t.date.month}월 ${t.date.day}일${t.time.isEmpty ? '' : ' ${t.time}'} · ${l.accountName(t.accountId)}',
                      ),
                      trailing: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Text('${won(t.net)}원', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                          Text(
                            t.net == c.amount ? '전체 취소' : '취소 뒤 ${won(t.net - c.amount)}원',
                            style: TextStyle(color: muted, fontSize: 12),
                          ),
                        ],
                      ),
                      onTap: () async {
                        final nav = Navigator.of(context);
                        await resolveCancel(l, c, t);
                        nav.pop();
                      },
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: OutlinedButton(
                key: const Key('cancelIgnore'),
                onPressed: () async {
                  final nav = Navigator.of(context);
                  await resolveCancel(l, c, null);
                  nav.pop();
                },
                child: const Text('무시'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
