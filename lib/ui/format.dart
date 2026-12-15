import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../models/models.dart';

final _won = NumberFormat('#,##0');

String won(num n) => _won.format(n.round());

String wonSigned(num n) => '${n < 0 ? '−' : '+'}${won(n.abs())}';

/// 달력 칸처럼 좁은 곳에 쓰는 짧은 금액 (예: 12.3만).
String wonShort(int n) {
  if (n < 10000) return won(n);
  final v = (n / 1000).round() / 10;
  return '${v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(1)}만';
}

const weekdays = ['월', '화', '수', '목', '금', '토', '일'];

String weekdayOf(DateTime d) => weekdays[d.weekday - 1];

class AppColors {
  static const green = Color(0xFF00A862);
  static const greenDark = Color(0xFF0A5E3A);

  static Color income(BuildContext c) =>
      Theme.of(c).brightness == Brightness.dark ? const Color(0xFF3DDC97) : const Color(0xFF00845A);
  static Color expense(BuildContext c) =>
      Theme.of(c).brightness == Brightness.dark ? const Color(0xFFFF7070) : const Color(0xFFDC3A3F);
  static Color band(BuildContext c) => Theme.of(c).brightness == Brightness.dark ? greenDark : green;
  static Color soft(BuildContext c) => Theme.of(c).colorScheme.surfaceContainerHighest.withValues(alpha: .55);

  static Color forType(BuildContext c, TxType t) => switch (t) {
    TxType.income => income(c),
    TxType.expense => expense(c),
    TxType.transfer => Theme.of(c).colorScheme.onSurfaceVariant,
  };
}

/// 목록에 보이는 금액: 부분 취소면 남은 금액, 전부 취소면 원래 금액(줄 그어 보여요).
String amountText(Txn t) {
  final a = t.cancelled ? t.amount : t.net;
  return switch (t.type) {
    TxType.income => '+${won(a)}원',
    TxType.expense => '−${won(a)}원',
    TxType.transfer => '${won(t.amount)}원',
  };
}

class Dot extends StatelessWidget {
  const Dot(this.color, {super.key, this.size = 9});
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(color: color, shape: BoxShape.circle),
  );
}
