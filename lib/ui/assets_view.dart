import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../models/models.dart';
import '../state/ledger.dart';
import 'format.dart';
import 'stats_view.dart' show ThousandsFormatter, parseWon;

/// 자산 탭의 초록 띠: 순자산을 크게.
class AssetsHeader extends StatelessWidget {
  const AssetsHeader({super.key});

  @override
  Widget build(BuildContext context) {
    final nw = context.watch<Ledger>().netWorth();
    Widget pair(String k, int v) => Row(
      children: [
        Text(k, style: const TextStyle(color: Colors.white, fontSize: 15)),
        const SizedBox(width: 8),
        Expanded(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerRight,
            child: Text(
              '${won(v)}원',
              style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w700),
            ),
          ),
        ),
      ],
    );
    return Container(
      color: AppColors.band(context),
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                '자산',
                style: TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 10),
              Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  const Text('순자산', style: TextStyle(color: Colors.white70, fontSize: 15)),
                  const SizedBox(width: 10),
                  Flexible(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(
                        '${won(nw.assets - nw.debts)}원',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 40,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -1,
                          height: 1.05,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.only(top: 10),
                decoration: const BoxDecoration(
                  border: Border(top: BorderSide(color: Colors.white30)),
                ),
                child: Row(
                  children: [
                    Expanded(child: pair('자산', nw.assets)),
                    Container(
                      width: 1,
                      height: 18,
                      color: Colors.white30,
                      margin: const EdgeInsets.symmetric(horizontal: 14),
                    ),
                    Expanded(child: pair('부채', nw.debts)),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class AssetsView extends StatelessWidget {
  const AssetsView({super.key});

  @override
  Widget build(BuildContext context) {
    final l = context.watch<Ledger>();
    final bal = l.balances();
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    final groups = [
      for (final g in AccountGroup.values)
        if (l.accounts.any((a) => a.group == g)) g,
    ];

    Widget section(String title) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 6),
      child: Text(
        title,
        style: TextStyle(color: muted, fontSize: 13, fontWeight: FontWeight.w600),
      ),
    );

    return ListView(
      padding: const EdgeInsets.only(bottom: 96),
      children: [
        for (final g in groups) ...[
          section(g.label),
          for (final a in l.accounts.where((a) => a.group == g))
            ListTile(
              title: Text(a.name),
              trailing: Text(
                '${(bal[a.id] ?? 0) < 0 ? '−' : ''}${won((bal[a.id] ?? 0).abs())}원',
                style: TextStyle(
                  fontWeight: FontWeight.w600,
                  fontSize: 16,
                  color: (bal[a.id] ?? 0) < 0 ? AppColors.expense(context) : null,
                ),
              ),
              onTap: () => showAccountSheet(context, a),
            ),
        ],
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: OutlinedButton.icon(
            onPressed: () => showAccountSheet(context, null),
            icon: const Icon(Icons.add),
            label: const Text('계좌 추가'),
          ),
        ),
        section('매월 반복'),
        if (l.recurring.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Text('내역을 입력할 때 ‘매월 반복’을 켜면 여기에 보여요.', style: TextStyle(color: muted, fontSize: 14)),
          ),
        for (final r in l.recurring)
          ListTile(
            leading: Dot(r.type == TxType.transfer ? transferColor : categoryColor(r.type, r.category), size: 10),
            title: Text(r.memo.isEmpty ? (r.type == TxType.transfer ? '이체' : r.category) : r.memo),
            subtitle: Text('매월 ${r.day}일 · 다음 ${r.next.month}/${r.next.day} · ${l.accountName(r.accountId)}'),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '${won(r.amount)}원',
                  style: TextStyle(
                    color: AppColors.forType(context, r.type),
                    fontWeight: FontWeight.w600,
                    fontSize: 15,
                  ),
                ),
                IconButton(
                  tooltip: '반복 그만하기',
                  icon: const Icon(Icons.close),
                  onPressed: () async {
                    final ok = await _confirm(context, '반복을 그만할까요?', '이미 기록된 내역은 그대로 남아요.');
                    if (ok) await l.deleteRecurring(r.id);
                  },
                ),
              ],
            ),
          ),
        section('데이터'),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Text('모든 기록은 이 휴대폰 안에만 저장돼요. 전체 ${l.txns.length}건.', style: TextStyle(color: muted, fontSize: 14)),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.tonalIcon(
                onPressed: () => SharePlus.instance.share(ShareParams(text: l.exportCsv(), subject: '가계부 내보내기.csv')),
                icon: const Icon(Icons.ios_share),
                label: const Text('CSV로 내보내기'),
              ),
              if (l.hasSample)
                TextButton(
                  style: TextButton.styleFrom(foregroundColor: AppColors.expense(context)),
                  onPressed: () async {
                    if (await _confirm(context, '예시 데이터를 지울까요?', '모든 예시 내역과 반복 거래가 지워지고, 계좌 잔액은 0원이 돼요.')) {
                      await l.clearAll();
                    }
                  },
                  child: const Text('예시 지우고 새로 시작'),
                )
              else
                TextButton(
                  onPressed: () async {
                    if (await _confirm(context, '예시 데이터로 바꿀까요?', '지금까지의 기록이 모두 지워지고 예시 데이터로 바뀌어요.')) {
                      await l.loadSample();
                    }
                  },
                  child: const Text('예시 데이터 채우기'),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

Future<bool> _confirm(BuildContext context, String title, String body) async =>
    await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('취소')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('확인')),
        ],
      ),
    ) ??
    false;

Future<void> showAccountSheet(BuildContext context, Account? a) => showModalBottomSheet(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  builder: (_) => ChangeNotifierProvider.value(value: context.read<Ledger>(), child: _AccountForm(a)),
);

class _AccountForm extends StatefulWidget {
  const _AccountForm(this.a);
  final Account? a;

  @override
  State<_AccountForm> createState() => _AccountFormState();
}

class _AccountFormState extends State<_AccountForm> {
  late final _name = TextEditingController(text: widget.a?.name ?? '');
  late final _init = TextEditingController(text: widget.a == null ? '' : won(widget.a!.initial.abs()));
  late AccountGroup group = widget.a?.group ?? AccountGroup.bank;
  String? error;

  @override
  void dispose() {
    _name.dispose();
    _init.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.read<Ledger>();
    final a = widget.a;
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.of(context).viewInsets.bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(a == null ? '계좌 추가' : '계좌 수정', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 16),
          TextField(
            controller: _name,
            maxLength: 20,
            decoration: InputDecoration(labelText: '이름', hintText: '예: 체크카드', errorText: error),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [
              for (final g in AccountGroup.values)
                ChoiceChip(label: Text(g.label), selected: g == group, onSelected: (_) => setState(() => group = g)),
            ],
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _init,
            keyboardType: TextInputType.number,
            inputFormatters: [ThousandsFormatter()],
            decoration: InputDecoration(
              labelText: group == AccountGroup.card ? '시작할 때 갚을 금액' : '시작할 때 잔액',
              helperText: '기록을 시작한 시점의 금액이에요. 이후 잔액은 내역으로 계산돼요.',
              suffixText: '원',
            ),
          ),
          const SizedBox(height: 20),
          Row(
            children: [
              if (a != null)
                TextButton(
                  style: TextButton.styleFrom(foregroundColor: AppColors.expense(context)),
                  onPressed: () async {
                    final nav = Navigator.of(context);
                    if (await l.deleteAccount(a.id)) {
                      nav.pop();
                    } else {
                      setState(() => error = '이 계좌를 쓰는 내역이 있어서 지울 수 없어요.');
                    }
                  },
                  child: const Text('삭제'),
                ),
              const Spacer(),
              FilledButton(
                onPressed: () async {
                  final name = _name.text.trim();
                  if (name.isEmpty) return setState(() => error = '이름을 적어 주세요.');
                  final v = parseWon(_init.text);
                  final init = group == AccountGroup.card ? -v : v;
                  final nav = Navigator.of(context);
                  await l.saveAccount(
                    a == null ? l.newAccount(name, group, v) : a.copyWith(name: name, group: group, initial: init),
                  );
                  nav.pop();
                },
                child: const Text('저장'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
