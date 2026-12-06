import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../models/models.dart';
import '../state/ledger.dart';
import 'format.dart';
import 'home.dart';

class CalendarView extends StatelessWidget {
  const CalendarView({super.key});

  static const _head = ['일', '월', '화', '수', '목', '금', '토'];

  @override
  Widget build(BuildContext context) {
    final l = context.watch<Ledger>();
    final m = l.month;
    final offset = DateTime(m.year, m.month, 1).weekday % 7; // 일요일 시작
    final days = DateTime(m.year, m.month + 1, 0).day;
    final cells = ((offset + days + 6) ~/ 7) * 7;
    final monthTx = l.txnsIn(m);
    final selected = l.selectedDay.year == m.year && l.selectedDay.month == m.month ? l.selectedDay : null;
    final dayTx = selected == null ? <Txn>[] : l.onDay(selected);
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;

    return ListView(
      padding: const EdgeInsets.only(bottom: 96),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
          child: Column(
            children: [
              Row(
                children: [
                  for (var i = 0; i < 7; i++)
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Text(
                          _head[i],
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 13, color: i == 0 ? AppColors.expense(context) : muted),
                        ),
                      ),
                    ),
                ],
              ),
              for (var r = 0; r < cells ~/ 7; r++)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (var c = 0; c < 7; c++)
                      Expanded(child: _cell(context, l, r * 7 + c - offset + 1, days, monthTx, selected, c == 0)),
                  ],
                ),
            ],
          ),
        ),
        Container(height: 8, color: AppColors.soft(context), margin: const EdgeInsets.only(top: 8)),
        if (selected == null)
          Padding(
            padding: const EdgeInsets.all(32),
            child: Text(
              '날짜를 눌러 그날의 내역을 보세요.',
              textAlign: TextAlign.center,
              style: TextStyle(color: muted),
            ),
          )
        else ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Row(
              children: [
                Text(
                  '${selected.month}월 ${selected.day}일 ${weekdayOf(selected)}요일',
                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
                ),
                const Spacer(),
                Text('지출 ${won(Ledger.total(dayTx, TxType.expense))}원', style: TextStyle(color: muted, fontSize: 14)),
              ],
            ),
          ),
          const Divider(),
          if (dayTx.isEmpty)
            Padding(
              padding: const EdgeInsets.all(32),
              child: Text(
                '이 날은 내역이 없어요.',
                textAlign: TextAlign.center,
                style: TextStyle(color: muted),
              ),
            ),
          for (final t in dayTx) ...[TxnTile(t), const Divider(indent: 16)],
        ],
      ],
    );
  }

  Widget _cell(BuildContext context, Ledger l, int d, int days, List<Txn> monthTx, DateTime? selected, bool sunday) {
    if (d < 1 || d > days) return const SizedBox(height: 66);
    final date = DateTime(l.month.year, l.month.month, d);
    final tx = monthTx.where((t) => t.date.day == d);
    final inc = Ledger.total(tx, TxType.income), exp = Ledger.total(tx, TxType.expense);
    final isToday = date == l.today, isSel = date == selected;
    final cs = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      label: '${date.month}월 $d일',
      child: InkWell(
        onTap: () => l.selectDay(date),
        child: Container(
          height: 66,
          decoration: BoxDecoration(
            color: isSel ? AppColors.green.withValues(alpha: .12) : null,
            border: Border(top: BorderSide(color: Theme.of(context).dividerTheme.color ?? cs.outlineVariant)),
          ),
          padding: const EdgeInsets.only(top: 4),
          child: Column(
            children: [
              Container(
                width: 26,
                height: 26,
                alignment: Alignment.center,
                decoration: isToday ? BoxDecoration(color: cs.onSurface, shape: BoxShape.circle) : null,
                child: Text(
                  '$d',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: isToday ? cs.surface : (sunday ? AppColors.expense(context) : null),
                  ),
                ),
              ),
              if (inc > 0)
                FittedBox(
                  child: Text(wonShort(inc), style: TextStyle(fontSize: 12, color: AppColors.income(context))),
                ),
              if (exp > 0)
                FittedBox(
                  child: Text(wonShort(exp), style: TextStyle(fontSize: 12, color: AppColors.expense(context))),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
