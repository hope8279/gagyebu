import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../models/models.dart';
import '../state/ledger.dart';
import 'assets_view.dart' show CardPerfBar, showAccountSheet, CardBillText;
import 'format.dart';
import 'home.dart' show TxnTile;

/// 계좌(카드) 하나의 세부 화면을 열어요.
Future<void> openAccountDetail(BuildContext context, Account a) =>
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => AccountDetailScreen(accountId: a.id)));

/// 기간 요약: 들어온 돈, 나간 돈, 기간 끝 잔액.
class _Sum {
  int inflow = 0, outflow = 0, end = 0;
  int get net => inflow - outflow;
}

class AccountDetailScreen extends StatefulWidget {
  const AccountDetailScreen({super.key, required this.accountId});
  final String accountId;

  @override
  State<AccountDetailScreen> createState() => _AccountDetailScreenState();
}

class _AccountDetailScreenState extends State<AccountDetailScreen> with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: 3, vsync: this)
    ..addListener(() {
      // 월별로 넘어가면 일일에서 보던 달의 해를 보여 줘요
      if (_tabs.index == 1 && _tabs.indexIsChanging && _tabs.previousIndex == 0) year = month.year;
      setState(() {});
    });
  late DateTime month = DateTime(context.read<Ledger>().today.year, context.read<Ledger>().today.month);
  late int year = context.read<Ledger>().today.year;
  bool chart = false;

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  /// [from]~[to] 요약. 기간 끝 잔액은 그날까지의 내역으로.
  _Sum _sum(List<AccountEntry> h, int initial, DateTime from, DateTime to) {
    final s = _Sum()..end = initial;
    for (final e in h) {
      if (e.txn.date.isAfter(to)) break;
      s.end = e.balance;
      if (e.txn.date.isBefore(from)) continue;
      if (e.delta > 0) s.inflow += e.delta;
      if (e.delta < 0) s.outflow -= e.delta;
    }
    return s;
  }

  @override
  Widget build(BuildContext context) {
    final l = context.watch<Ledger>();
    final a = l.accountById(widget.accountId);
    if (a == null) return const Scaffold(body: Center(child: Text('지워진 계좌예요')));
    final h = l.accountHistory(a.id);
    // 다시 0부터 시작하는 계좌(카드·현금·결제 앱)는 쌓인 금액이 잔액이 아니라서 ‘누적’
    final spend = l.spendOf(a);
    final bal = spend == null ? '잔액' : '누적';
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;

    // 탭마다 기간
    final DateTime from, to;
    final String label;
    VoidCallback? prev, next;
    switch (_tabs.index) {
      case 0:
        from = month;
        to = DateTime(month.year, month.month + 1, 0);
        label = '${month.year}년 ${month.month}월';
        prev = () => setState(() => month = DateTime(month.year, month.month - 1));
        next = () => setState(() => month = DateTime(month.year, month.month + 1));
      case 1:
        from = DateTime(year);
        to = DateTime(year, 12, 31);
        label = '$year년';
        prev = () => setState(() => year--);
        next = () => setState(() => year++);
      default:
        final first = h.isEmpty ? l.today.year : h.first.txn.date.year;
        from = DateTime(first);
        to = DateTime(l.today.year, 12, 31);
        label = first == l.today.year ? '$first년' : '$first~${l.today.year}년';
    }
    final sum = _sum(h, a.initial, from, to);

    Widget head(String t, String v, {Color? color}) => Expanded(
      child: Column(
        children: [
          Text(t, style: TextStyle(color: muted, fontSize: 13)),
          const SizedBox(height: 4),
          FittedBox(
            child: Text(
              v,
              style: TextStyle(fontWeight: FontWeight.w600, fontSize: 16, color: color),
            ),
          ),
        ],
      ),
    );

    final body = <Widget>[
      Padding(
        padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
        child: Row(
          children: [
            IconButton(onPressed: prev, icon: const Icon(Icons.chevron_left), tooltip: '이전'),
            Expanded(
              child: Text(
                label,
                key: const Key('acctPeriod'),
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 17),
              ),
            ),
            IconButton(onPressed: next, icon: const Icon(Icons.chevron_right), tooltip: '다음'),
          ],
        ),
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Row(
          children: [
            head('들어온 돈', won(sum.inflow), color: AppColors.forType(context, TxType.income)),
            head('나간 돈', won(sum.outflow), color: AppColors.forType(context, TxType.expense)),
            head('합계', '${sum.net < 0 ? '−' : ''}${won(sum.net.abs())}'),
            head(bal, '${sum.end < 0 ? '−' : ''}${won(sum.end.abs())}'),
          ],
        ),
      ),
      if (spend != null)
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 4, 24, 4),
          child: Row(
            children: [
              Text('${l.spendStart(a)!.month}월 ${l.spendStart(a)!.day}일부터 쓴 금액', style: TextStyle(color: muted)),
              const Spacer(),
              Text(
                '${won(spend)}원',
                key: const Key('acctSpend'),
                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
              ),
            ],
          ),
        ),
      if (a.hasPerf || a.hasBill)
        Container(
          margin: const EdgeInsets.fromLTRB(12, 4, 12, 4),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (a.hasBill) CardBillText(l.billOf(a), key: const Key('acctBill')),
              if (a.hasBill && a.hasPerf) const SizedBox(height: 8),
              if (a.hasPerf) CardPerfBar(l.perfOf(a)),
            ],
          ),
        ),
      const Divider(height: 16),
    ];

    if (chart && _tabs.index != 2) {
      // 그래프: 고른 달까지 최근 6개월
      final end = _tabs.index == 0 ? month : DateTime(year, year == l.today.year ? l.today.month : 12);
      final months = [for (var i = 5; i >= 0; i--) DateTime(end.year, end.month - i)];
      final sums = [for (final m in months) _sum(h, a.initial, m, DateTime(m.year, m.month + 1, 0))];
      final labels = [for (final m in months) '${m.month}월'];
      body.addAll([
        _ChartTitle('월말 $bal'),
        SizedBox(
          height: 180,
          child: CustomPaint(
            key: const Key('balanceChart'),
            painter: _LinePainter([for (final s in sums) s.end], labels, Theme.of(context).colorScheme, muted),
          ),
        ),
        _ChartTitle('달마다 들어온 돈 · 나간 돈'),
        SizedBox(
          height: 200,
          child: CustomPaint(
            key: const Key('flowChart'),
            painter: _BarPainter(
              [for (final s in sums) s.inflow],
              [for (final s in sums) s.outflow],
              labels,
              AppColors.forType(context, TxType.income),
              AppColors.forType(context, TxType.expense),
              muted,
            ),
          ),
        ),
      ]);
    } else if (_tabs.index == 0) {
      // 일일: 날짜별 내역 (최근 날짜가 위), 내역마다 그 뒤 잔액
      final rows = [
        for (final e in h)
          if (!e.txn.date.isBefore(from) && !e.txn.date.isAfter(to)) e,
      ].reversed.toList();
      if (rows.isEmpty) {
        body.add(
          Padding(
            padding: const EdgeInsets.all(32),
            child: Text(
              '이 달에는 내역이 없어요.',
              textAlign: TextAlign.center,
              style: TextStyle(color: muted),
            ),
          ),
        );
      }
      DateTime? day;
      for (final e in rows) {
        if (day != e.txn.date) {
          day = e.txn.date;
          final ds = _sum(h, a.initial, day, day);
          body.add(
            Container(
              color: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.4),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Row(
                children: [
                  Text('${day.day}일 ${weekdayOf(day)}요일', style: const TextStyle(fontWeight: FontWeight.w600)),
                  const Spacer(),
                  if (ds.inflow > 0)
                    Text(
                      '+${won(ds.inflow)}  ',
                      style: TextStyle(color: AppColors.forType(context, TxType.income), fontSize: 13),
                    ),
                  if (ds.outflow > 0)
                    Text(
                      '−${won(ds.outflow)}',
                      style: TextStyle(color: AppColors.forType(context, TxType.expense), fontSize: 13),
                    ),
                ],
              ),
            ),
          );
        }
        body.add(TxnTile(e.txn, balance: e.balance, balanceLabel: bal));
      }
    } else {
      // 월별 / 연별 표
      final items = <(String, String, DateTime, DateTime, VoidCallback?)>[];
      if (_tabs.index == 1) {
        for (var m = 12; m >= 1; m--) {
          final f = DateTime(year, m);
          items.add((
            '$m월',
            '$m/1 ~ $m/${DateTime(year, m + 1, 0).day}',
            f,
            DateTime(year, m + 1, 0),
            () => setState(() {
              month = f;
              _tabs.index = 0;
            }),
          ));
        }
      } else {
        for (var y = to.year; y >= from.year; y--) {
          items.add((
            '$y년',
            '',
            DateTime(y),
            DateTime(y, 12, 31),
            () => setState(() {
              year = y;
              _tabs.index = 1;
            }),
          ));
        }
      }
      for (final (title, sub, f, t, tap) in items) {
        final s = _sum(h, a.initial, f, t);
        final now = !l.today.isBefore(f) && !l.today.isAfter(t);
        body.add(
          InkWell(
            onTap: tap,
            child: Container(
              color: now ? AppColors.band(context).withValues(alpha: 0.12) : null,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                        if (sub.isNotEmpty) Text(sub, style: TextStyle(color: muted, fontSize: 12)),
                      ],
                    ),
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        '+${won(s.inflow)}',
                        style: TextStyle(color: AppColors.forType(context, TxType.income), fontSize: 14),
                      ),
                      Text(
                        '−${won(s.outflow)}',
                        style: TextStyle(color: AppColors.forType(context, TxType.expense), fontSize: 14),
                      ),
                    ],
                  ),
                  const SizedBox(width: 16),
                  SizedBox(
                    width: 110,
                    child: Text(
                      '$bal ${s.end < 0 ? '−' : ''}${won(s.end.abs())}',
                      textAlign: TextAlign.end,
                      style: TextStyle(color: muted, fontSize: 13),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
        body.add(const Divider(height: 1));
      }
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(a.name),
        actions: [
          if (_tabs.index != 2)
            IconButton(
              key: const Key('acctChart'),
              tooltip: chart ? '목록' : '그래프',
              icon: Icon(chart ? Icons.list : Icons.bar_chart),
              onPressed: () => setState(() => chart = !chart),
            ),
          IconButton(
            key: const Key('acctEdit'),
            tooltip: '계좌 수정',
            icon: const Icon(Icons.edit_outlined),
            onPressed: () => showAccountSheet(context, a),
          ),
        ],
        bottom: TabBar(
          controller: _tabs,
          tabs: const [
            Tab(text: '일일'),
            Tab(text: '월별'),
            Tab(text: '연별'),
          ],
        ),
      ),
      body: ListView(padding: const EdgeInsets.only(bottom: 32), children: body),
    );
  }
}

class _ChartTitle extends StatelessWidget {
  const _ChartTitle(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
    child: Text(text, style: const TextStyle(fontWeight: FontWeight.w600)),
  );
}

void _text(Canvas c, String s, Offset at, Color color, {double size = 11, bool center = true}) {
  final tp = TextPainter(
    text: TextSpan(
      text: s,
      style: TextStyle(color: color, fontSize: size),
    ),
    textDirection: TextDirection.ltr,
  )..layout();
  tp.paint(c, center ? at - Offset(tp.width / 2, 0) : at);
}

/// 월말 잔액 꺾은선.
class _LinePainter extends CustomPainter {
  _LinePainter(this.values, this.labels, this.scheme, this.muted);
  final List<int> values;
  final List<String> labels;
  final ColorScheme scheme;
  final Color muted;

  @override
  void paint(Canvas c, Size size) {
    const left = 16.0, right = 16.0, top = 20.0, bottom = 36.0;
    final w = size.width - left - right, h = size.height - top - bottom;
    var lo = values.reduce(math.min).toDouble(), hi = values.reduce(math.max).toDouble();
    if (hi == lo) {
      hi += 1;
      lo -= 1;
    }
    Offset pt(int i) => Offset(
      left + (values.length == 1 ? w / 2 : w * i / (values.length - 1)),
      top + h * (1 - (values[i] - lo) / (hi - lo)),
    );
    final grid = Paint()
      ..color = muted.withValues(alpha: 0.2)
      ..strokeWidth = 1;
    c.drawLine(Offset(left, top + h), Offset(left + w, top + h), grid);
    final line = Paint()
      ..color = scheme.primary
      ..strokeWidth = 2.5
      ..style = PaintingStyle.stroke;
    final path = Path()..moveTo(pt(0).dx, pt(0).dy);
    for (var i = 1; i < values.length; i++) {
      path.lineTo(pt(i).dx, pt(i).dy);
    }
    c.drawPath(path, line);
    for (var i = 0; i < values.length; i++) {
      c.drawCircle(pt(i), 4, Paint()..color = scheme.primary);
      _text(c, labels[i], Offset(pt(i).dx, top + h + 6), muted);
      _text(c, wonShort(values[i]), Offset(pt(i).dx, top + h + 20), muted, size: 10);
    }
  }

  @override
  bool shouldRepaint(covariant _LinePainter old) => old.values != values;
}

/// 달마다 들어온 돈·나간 돈 막대.
class _BarPainter extends CustomPainter {
  _BarPainter(this.ins, this.outs, this.labels, this.inColor, this.outColor, this.muted);
  final List<int> ins, outs;
  final List<String> labels;
  final Color inColor, outColor, muted;

  @override
  void paint(Canvas c, Size size) {
    const left = 16.0, right = 16.0, top = 12.0, bottom = 50.0;
    final w = size.width - left - right, h = size.height - top - bottom;
    final hi = math.max(1, [...ins, ...outs].reduce(math.max)).toDouble();
    final slot = w / labels.length;
    final bw = math.min(14.0, slot / 4);
    c.drawLine(
      Offset(left, top + h),
      Offset(left + w, top + h),
      Paint()
        ..color = muted.withValues(alpha: 0.2)
        ..strokeWidth = 1,
    );
    for (var i = 0; i < labels.length; i++) {
      final cx = left + slot * (i + 0.5);
      final ih = h * ins[i] / hi, oh = h * outs[i] / hi;
      c.drawRect(Rect.fromLTWH(cx - bw - 1, top + h - ih, bw, ih), Paint()..color = inColor);
      c.drawRect(Rect.fromLTWH(cx + 1, top + h - oh, bw, oh), Paint()..color = outColor);
      _text(c, labels[i], Offset(cx, top + h + 6), muted);
      _text(c, wonShort(ins[i]), Offset(cx, top + h + 20), inColor, size: 10);
      _text(c, wonShort(outs[i]), Offset(cx, top + h + 33), outColor, size: 10);
    }
  }

  @override
  bool shouldRepaint(covariant _BarPainter old) => old.ins != ins || old.outs != outs;
}
