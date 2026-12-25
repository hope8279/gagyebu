import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../models/models.dart';
import '../state/ledger.dart';
import 'format.dart';
import 'home.dart';
import 'swipe_delete.dart';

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

    // 보이는 줄만 그려요 (한 달치를 한꺼번에 만들지 않아서 스크롤이 가벼워요)
    final rows = <Widget Function()>[
      () => Padding(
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
        () => Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
          child: Text('예시 데이터가 들어 있어요. 자산 탭에서 지울 수 있어요.', style: TextStyle(color: muted, fontSize: 13)),
        ),
      if (days.isEmpty)
        () => Padding(
          padding: const EdgeInsets.all(48),
          child: Text(
            _q.text.isEmpty ? '이 달에는 아직 내역이 없어요.\n+ 버튼으로 첫 내역을 적어 보세요.' : '‘${_q.text}’에 맞는 내역이 없어요.',
            textAlign: TextAlign.center,
            style: TextStyle(color: muted, height: 1.6),
          ),
        ),
      for (var d = 0; d < days.length; d++) ...[
        () => _DayHeader(day: days[d].key, items: days[d].value, first: d == 0),
        for (var i = 0; i < days[d].value.length; i++)
          () => _Row(key: ValueKey(days[d].value[i].id), t: days[d].value[i], divider: i > 0),
      ],
      if (days.isNotEmpty) () => Container(height: 8, color: AppColors.soft(context)),
    ];
    return ListView.builder(
      padding: const EdgeInsets.only(bottom: 96),
      itemCount: rows.length,
      itemBuilder: (_, i) => rows[i](),
    );
  }
}

/// 날짜 머리 (날짜, 요일, 그날 합계). 날짜 사이는 굵은 띠로 나눠요.
class _DayHeader extends StatelessWidget {
  const _DayHeader({required this.day, required this.items, required this.first});
  final DateTime day;
  final List<Txn> items;
  final bool first;

  @override
  Widget build(BuildContext context) {
    final inc = Ledger.total(items, TxType.income), exp = Ledger.total(items, TxType.expense);
    final soft = AppColors.soft(context);
    return Column(
      children: [
        if (!first) Container(height: 8, color: soft),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
          child: Row(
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
              const SizedBox(width: 12),
              // 금액이 크면 줄 밖으로 넘치지 않게 글자를 줄여요
              Expanded(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerRight,
                  child: Row(
                    children: [
                      if (inc > 0)
                        Text('+${won(inc)}', style: TextStyle(color: AppColors.income(context), fontSize: 14)),
                      if (inc > 0 && exp > 0) const SizedBox(width: 12),
                      if (exp > 0)
                        Text('−${won(exp)}', style: TextStyle(color: AppColors.expense(context), fontSize: 14)),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
        const Divider(),
      ],
    );
  }
}

/// 내역 한 줄 (밀어서 삭제).
class _Row extends StatelessWidget {
  const _Row({super.key, required this.t, required this.divider});
  final Txn t;
  final bool divider;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        if (divider) const Divider(indent: 16),
        SwipeToDelete(id: t.id, child: TxnTile(t)),
      ],
    );
  }
}
