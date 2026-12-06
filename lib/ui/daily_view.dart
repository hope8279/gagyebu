import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../models/models.dart';
import '../state/ledger.dart';
import 'format.dart';
import 'home.dart';

class DailyView extends StatefulWidget {
  const DailyView({super.key});

  @override
  State<DailyView> createState() => _DailyViewState();
}

class _DailyViewState extends State<DailyView> {
  final _q = TextEditingController();

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.watch<Ledger>();
    final days = l.monthByDay(query: _q.text);
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;

    return ListView(
      padding: const EdgeInsets.only(bottom: 96),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: TextField(
            controller: _q,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              hintText: '메모·분류·계좌 검색',
              prefixIcon: const Icon(Icons.search),
              isDense: true,
              filled: true,
              fillColor: AppColors.soft(context),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
              suffixIcon: _q.text.isEmpty
                  ? null
                  : IconButton(tooltip: '지우기', icon: const Icon(Icons.close), onPressed: () => setState(_q.clear)),
            ),
          ),
        ),
        if (l.hasSample)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
            child: Text('예시 데이터가 들어 있어요. 자산 탭에서 지울 수 있어요.', style: TextStyle(color: muted, fontSize: 13)),
          ),
        if (days.isEmpty)
          Padding(
            padding: const EdgeInsets.all(48),
            child: Text(
              _q.text.isEmpty ? '이 달에는 아직 내역이 없어요.\n+ 버튼으로 첫 내역을 적어 보세요.' : '‘${_q.text}’에 맞는 내역이 없어요.',
              textAlign: TextAlign.center,
              style: TextStyle(color: muted, height: 1.6),
            ),
          ),
        for (final e in days) _DaySection(day: e.key, items: e.value),
      ],
    );
  }
}

class _DaySection extends StatelessWidget {
  const _DaySection({required this.day, required this.items});
  final DateTime day;
  final List<Txn> items;

  @override
  Widget build(BuildContext context) {
    final inc = Ledger.total(items, TxType.income), exp = Ledger.total(items, TxType.expense);
    final soft = AppColors.soft(context);
    return Container(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: soft, width: 8)),
      ),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Text(
                  day.day.toString().padLeft(2, '0'),
                  style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800),
                ),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
                  decoration: BoxDecoration(color: soft, borderRadius: BorderRadius.circular(6)),
                  child: Text('${weekdayOf(day)}요일', style: const TextStyle(fontSize: 13)),
                ),
                const Spacer(),
                if (inc > 0) Text('+${won(inc)}', style: TextStyle(color: AppColors.income(context), fontSize: 14)),
                if (inc > 0 && exp > 0) const SizedBox(width: 12),
                if (exp > 0) Text('−${won(exp)}', style: TextStyle(color: AppColors.expense(context), fontSize: 14)),
              ],
            ),
          ),
          const Divider(),
          for (var i = 0; i < items.length; i++) ...[
            if (i > 0) const Divider(indent: 16),
            Dismissible(
              key: ValueKey(items[i].id),
              direction: DismissDirection.endToStart,
              background: Container(
                color: AppColors.expense(context),
                alignment: Alignment.centerRight,
                padding: const EdgeInsets.only(right: 24),
                child: const Icon(Icons.delete_outline, color: Colors.white),
              ),
              onDismissed: (_) => deleteWithUndo(context, items[i]),
              child: TxnTile(items[i]),
            ),
          ],
        ],
      ),
    );
  }
}
