import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../models/models.dart';
import '../state/ledger.dart';
import 'format.dart';
import 'widgets/donut.dart';

/// 보고 있는 기간: ‘2026년 12월’, ‘2026년’, ‘12월 28일 ~ 1월 3일’ (올해가 아니면 연도도).
String statRangeText(Ledger l) {
  final (a, b) = l.statRange;
  return switch (l.statPeriod) {
    StatPeriod.year => '${a.year}년',
    StatPeriod.month => '${a.year}년 ${a.month}월',
    StatPeriod.week =>
      '${a.year == l.today.year || b.year == l.today.year ? '' : '${a.year}년 '}${a.month}월 ${a.day}일 ~ '
          '${a.month == b.month ? '' : '${b.month}월 '}${b.day}일',
  };
}

class StatsView extends StatefulWidget {
  const StatsView({super.key});

  @override
  State<StatsView> createState() => _StatsViewState();
}

class _StatsViewState extends State<StatsView> {
  TxType type = TxType.expense;

  @override
  Widget build(BuildContext context) {
    final l = context.watch<Ledger>();
    final rows = Ledger.categorySums(l.statTxns, type);
    final total = rows.fold<int>(0, (a, r) => a + r.amount);
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    final prev = l.statPreviousTotal(type);
    final diff = total - prev;
    final (here, before) = switch (l.statPeriod) {
      StatPeriod.week => ('주', '지난주'),
      StatPeriod.month => ('달', '지난달'),
      StatPeriod.year => ('해', '작년'),
    };
    final title = switch (l.statPeriod) {
      StatPeriod.week => '주간',
      StatPeriod.month => '${l.month.month}월',
      StatPeriod.year => '${l.statRange.$1.year}년',
    };

    return ListView(
      padding: const EdgeInsets.only(bottom: 96),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
          child: Row(
            children: [
              SegmentedButton<TxType>(
                segments: const [
                  ButtonSegment(value: TxType.expense, label: Text('지출')),
                  ButtonSegment(value: TxType.income, label: Text('수입')),
                ],
                selected: {type},
                showSelectedIcon: false,
                onSelectionChanged: (s) => setState(() => type = s.first),
              ),
              const Spacer(),
              PopupMenuButton<StatPeriod>(
                key: const Key('statPeriod'),
                tooltip: '기간',
                initialValue: l.statPeriod,
                onSelected: l.setStatPeriod,
                itemBuilder: (_) => [for (final p in StatPeriod.values) PopupMenuItem(value: p, child: Text(p.label))],
                child: Container(
                  padding: const EdgeInsets.fromLTRB(14, 7, 8, 7),
                  decoration: BoxDecoration(
                    border: Border.all(color: Theme.of(context).colorScheme.outline),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    children: [
                      Text(l.statPeriod.label, style: const TextStyle(fontSize: 15)),
                      Icon(Icons.expand_more, size: 20, color: muted),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
        if (rows.isEmpty)
          Padding(
            padding: const EdgeInsets.all(48),
            child: Text(
              '이 $here의 ${type.label} 내역이 없어요.',
              textAlign: TextAlign.center,
              style: TextStyle(color: muted),
            ),
          )
        else ...[
          LayoutBuilder(
            builder: (context, c) {
              final narrow = c.maxWidth < 640;
              final donut = SizedBox(
                width: narrow ? null : 360,
                child: LabeledDonut(
                  names: [for (final r in rows) r.name],
                  values: [for (final r in rows) r.amount],
                  colors: [for (final r in rows) r.color],
                  center: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text('$title ${type.label}', style: TextStyle(color: muted, fontSize: 13)),
                      Text('${won(total)}원', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                    ],
                  ),
                ),
              );
              final good = type == TxType.expense ? diff <= 0 : diff >= 0;
              final facts = [
                _Fact('가장 큰 항목', '${rows.first.name} ${(rows.first.amount / total * 100).round()}%'),
                _Fact('하루 평균', '${won(total / l.statDays)}원'),
                _Fact(
                  l.isCurrentStat ? '$before 같은 기간 대비' : '$before 대비',
                  prev == 0 ? '기록 없음' : '${wonSigned(diff)}원',
                  color: prev == 0 ? null : (good ? AppColors.income(context) : AppColors.expense(context)),
                ),
              ];
              return Padding(
                padding: const EdgeInsets.all(16),
                child: narrow
                    ? Column(
                        children: [
                          donut,
                          const SizedBox(height: 16),
                          Wrap(
                            spacing: 16,
                            runSpacing: 12,
                            children: [for (final f in facts) SizedBox(width: (c.maxWidth - 48) / 2, child: f)],
                          ),
                        ],
                      )
                    : Row(
                        children: [
                          donut,
                          const SizedBox(width: 24),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                for (final f in facts) Padding(padding: const EdgeInsets.only(bottom: 12), child: f),
                              ],
                            ),
                          ),
                        ],
                      ),
              );
            },
          ),
          // 예산은 한 달 기준이라 월간에서만
          if (type == TxType.expense && l.statPeriod == StatPeriod.month) _BudgetCard(spent: total),
          if (type != TxType.expense || l.statPeriod != StatPeriod.month) const SizedBox(height: 4),
          for (final r in rows) _CategoryRow(r: r, total: total, max: rows.first.amount),
        ],
      ],
    );
  }
}

class _Fact extends StatelessWidget {
  const _Fact(this.label, this.value, {this.color});
  final String label, value;
  final Color? color;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.only(left: 10),
    decoration: BoxDecoration(
      border: Border(left: BorderSide(color: AppColors.band(context), width: 3)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: TextStyle(fontSize: 13, color: Theme.of(context).colorScheme.onSurfaceVariant)),
        Text(
          value,
          style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16, color: color),
        ),
      ],
    ),
  );
}

class _CategoryRow extends StatelessWidget {
  const _CategoryRow({required this.r, required this.total, required this.max});
  final CategorySum r;
  final int total, max;

  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: Theme.of(context).dividerTheme.color!)),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 96,
            child: Row(
              children: [
                Dot(r.color),
                const SizedBox(width: 7),
                Flexible(child: Text(r.name, overflow: TextOverflow.ellipsis)),
              ],
            ),
          ),
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(5),
              child: LinearProgressIndicator(
                value: r.amount / max,
                minHeight: 10,
                color: r.color,
                backgroundColor: AppColors.soft(context),
              ),
            ),
          ),
          SizedBox(
            width: 46,
            child: Text(
              '${(r.amount / total * 100).round()}%',
              textAlign: TextAlign.right,
              style: TextStyle(color: muted, fontSize: 14),
            ),
          ),
          const SizedBox(width: 10),
          Text('${won(r.amount)}원', style: const TextStyle(fontWeight: FontWeight.w600)),
        ],
      ),
    );
  }
}

class _BudgetCard extends StatelessWidget {
  const _BudgetCard({required this.spent});
  final int spent;

  @override
  Widget build(BuildContext context) {
    final l = context.watch<Ledger>();
    final b = l.budget;
    final left = b - spent;
    final pct = b == 0 ? 0.0 : spent / b;
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    final dl = l.daysLeft;
    String line;
    if (b == 0) {
      line = '예산을 정하면 사용률과 하루에 쓸 수 있는 금액을 알려 드려요.';
    } else {
      line = '${(pct * 100).round()}% 사용 · ${left >= 0 ? '${won(left)}원 남음' : '${won(-left)}원 초과'}';
      if (dl > 0 && left > 0) line += '\n남은 $dl일 동안 하루 ${won(left / dl)}원씩 쓸 수 있어요.';
    }
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: AppColors.soft(context), borderRadius: BorderRadius.circular(14)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Text('월 예산', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
              const Spacer(),
              TextButton.icon(
                key: const Key('editBudget'),
                onPressed: () => _edit(context, l),
                icon: const Icon(Icons.edit_outlined, size: 18),
                label: Text(b == 0 ? '예산 정하기' : '${won(b)}원'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(7),
            child: LinearProgressIndicator(
              value: pct.clamp(0, 1).toDouble(),
              minHeight: 14,
              color: pct > 1 ? AppColors.expense(context) : AppColors.band(context),
              backgroundColor: Theme.of(context).colorScheme.surface,
            ),
          ),
          const SizedBox(height: 8),
          Text(line, style: TextStyle(color: muted, fontSize: 14, height: 1.5)),
        ],
      ),
    );
  }

  Future<void> _edit(BuildContext context, Ledger l) async {
    final c = TextEditingController(text: l.budget == 0 ? '' : won(l.budget));
    final v = await showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('월 예산'),
        content: TextField(
          controller: c,
          autofocus: true,
          keyboardType: TextInputType.number,
          inputFormatters: [ThousandsFormatter()],
          decoration: const InputDecoration(suffixText: '원', hintText: '예: 1,800,000'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('취소')),
          FilledButton(onPressed: () => Navigator.pop(ctx, parseWon(c.text)), child: const Text('저장')),
        ],
      ),
    );
    if (v != null) await l.setBudget(v);
  }
}

int parseWon(String s) => int.tryParse(s.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0;

/// 숫자를 입력하는 동안 1,000 단위 쉼표를 넣어 줘요.
class ThousandsFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    final digits = newValue.text.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.isEmpty) return const TextEditingValue();
    final n = int.parse(digits.length > 12 ? digits.substring(0, 12) : digits);
    final t = won(n);
    return TextEditingValue(
      text: t,
      selection: TextSelection.collapsed(offset: t.length),
    );
  }
}
