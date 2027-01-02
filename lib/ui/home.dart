import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../capture/android_capture.dart';
import '../capture/capture.dart';
import '../models/models.dart';
import '../state/ledger.dart';
import '../sync/sync_service.dart';
import 'assets_view.dart';
import 'calendar_view.dart';
import 'cancel_ask.dart';
import 'daily_view.dart';
import 'entry_sheet.dart';
import 'format.dart';
import '../update/updater.dart' show maybeAskUpdate;
import 'push_card.dart' show maybeAskPush;
import 'review_screen.dart';
import 'stats_view.dart' show StatsView, statRangeText;

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int tab = 0;

  @override
  void initState() {
    super.initState();
    final cap = context.read<AndroidCapture>();
    cap.onResults = _showCaptured;
    // 웹앱: 가족 가계부에 들어가 있으면 결제 알림을 받을지 한 번 물어봐요
    _sync = context.read<SyncService>()..addListener(_askPush);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _askPush();
      // Android 앱: 하루 한 번 새 버전 확인
      if (mounted) maybeAskUpdate(context);
    });
    // 앱이 꺼져 있는 동안 결제 알림으로 기록된 것 알려 주기
    if (cap.supported) {
      cap.takeUnseen().then((u) {
        if (u == null || !mounted) return;
        final i = u.last.lastIndexOf(' ');
        final last = i < 0 ? u.last : '${u.last.substring(0, i)} ${won(int.tryParse(u.last.substring(i + 1)) ?? 0)}원';
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            behavior: SnackBarBehavior.floating,
            content: Text(
              u.count == 1 ? '앱이 꺼져 있는 동안 기록했어요: $last' : '앱이 꺼져 있는 동안 결제 알림 ${u.count}건을 기록했어요 (마지막: $last)',
            ),
          ),
        );
      });
    }
  }

  late final SyncService _sync;

  void _askPush() {
    if (mounted) maybeAskPush(context);
  }

  @override
  void dispose() {
    _sync.removeListener(_askPush);
    super.dispose();
  }

  /// 결제 알림으로 자동 기록된 내역을 알려 줘요.
  void _showCaptured(List<CaptureResult> rs) {
    if (!mounted) return;
    final added = rs.where((r) => r.outcome == CaptureOutcome.added).toList();
    final cancelled = rs.length - added.length;
    final first = rs.first.txn!;
    final what = '${first.memo.isEmpty ? first.category : first.memo} ${won(first.amount)}원';
    final msg = [
      if (added.isNotEmpty) added.length == 1 ? '결제 알림으로 기록했어요: $what' : '결제 알림으로 ${added.length}건 기록했어요',
      if (cancelled > 0) '결제 취소 $cancelled건을 ‘취소됨’으로 표시했어요',
    ].join(' · ');
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text(msg),
          duration: const Duration(seconds: 5),
          persist: false, // 버튼이 있어도 잠시 뒤 저절로 사라지게
          action: added.isEmpty ? null : SnackBarAction(label: '확인하기', onPressed: () => openReview(context)),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final ledger = context.watch<Ledger>();
    if (!ledger.ready) return const Scaffold(body: Center(child: CircularProgressIndicator()));

    final body = switch (tab) {
      0 => const DailyView(),
      1 => const CalendarView(),
      2 => const StatsView(),
      _ => const AssetsView(),
    };

    return Scaffold(
      body: Column(
        children: [
          if (tab < 3) MonthHeader(stats: tab == 2) else const AssetsHeader(),
          if (ledger.shared && ledger.quiet) const QuietBanner(),
          if (tab < 3) const CancelAskBanner(),
          if (tab < 3 && ledger.toReview.isNotEmpty) ReviewBanner(count: ledger.toReview.length),
          Expanded(child: body),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        key: const Key('add'),
        tooltip: '내역 추가',
        backgroundColor: AppColors.band(context),
        foregroundColor: Colors.white,
        shape: const CircleBorder(),
        onPressed: () => showEntrySheet(context, date: tab == 1 ? ledger.selectedDay : null),
        child: const Icon(Icons.add, size: 30),
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: tab,
        onDestinationSelected: (i) => setState(() => tab = i),
        height: 64,
        destinations: const [
          NavigationDestination(icon: Icon(Icons.format_list_bulleted), label: '일일'),
          NavigationDestination(icon: Icon(Icons.calendar_month_outlined), label: '달력'),
          NavigationDestination(icon: Icon(Icons.pie_chart_outline), label: '통계'),
          NavigationDestination(icon: Icon(Icons.account_balance_wallet_outlined), label: '자산'),
        ],
      ),
    );
  }
}

/// 조용히 기록하기가 켜져 있는 동안 (끄는 걸 잊지 않게).
class QuietBanner extends StatelessWidget {
  const QuietBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      key: const Key('quietBanner'),
      color: cs.inverseSurface,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 2, 8, 2),
        child: Row(
          children: [
            Icon(Icons.lock_outline, size: 18, color: cs.onInverseSurface),
            const SizedBox(width: 10),
            Expanded(
              child: Text('조용히 기록 중 · 가족에게 안 보여요', style: TextStyle(color: cs.onInverseSurface, fontSize: 14)),
            ),
            TextButton(
              key: const Key('quietOff'),
              style: TextButton.styleFrom(foregroundColor: cs.inversePrimary, visualDensity: VisualDensity.compact),
              onPressed: () => context.read<Ledger>().setQuiet(false),
              child: const Text('끄기'),
            ),
          ],
        ),
      ),
    );
  }
}

/// ‘자동 기록 n건 확인하기 · 모두 확인’ 줄.
class ReviewBanner extends StatelessWidget {
  const ReviewBanner({super.key, required this.count});
  final int count;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: cs.secondaryContainer,
      child: InkWell(
        key: const Key('reviewBanner'),
        onTap: () => openReview(context),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(
            children: [
              Icon(Icons.sms_outlined, size: 20, color: cs.onSecondaryContainer),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  '자동 기록 $count건 확인하기',
                  style: TextStyle(color: cs.onSecondaryContainer, fontSize: 15, fontWeight: FontWeight.w600),
                ),
              ),
              TextButton(
                key: const Key('reviewAll'),
                style: TextButton.styleFrom(
                  foregroundColor: cs.onSecondaryContainer,
                  visualDensity: VisualDensity.compact,
                ),
                onPressed: () async {
                  final messenger = ScaffoldMessenger.of(context);
                  final n = await context.read<Ledger>().checkAll();
                  messenger
                    ..hideCurrentSnackBar()
                    ..showSnackBar(
                      SnackBar(
                        behavior: SnackBarBehavior.floating,
                        duration: const Duration(seconds: 2),
                        content: Text('$n건을 확인했어요.'),
                      ),
                    );
                },
                child: const Text('모두 확인'),
              ),
              Icon(Icons.chevron_right, color: cs.onSecondaryContainer),
            ],
          ),
        ),
      ),
    );
  }
}

/// 초록 띠: 달 이동, 이번 달 합계(크게), 수입/지출.
class MonthHeader extends StatelessWidget {
  const MonthHeader({super.key, this.stats = false});

  /// 통계 탭: 고른 기간(주간·월간·연간)에 맞춰 보여 주고 움직여요.
  final bool stats;

  @override
  Widget build(BuildContext context) {
    final l = context.watch<Ledger>();
    final period = stats ? l.statPeriod : StatPeriod.month;
    final shown = stats ? l.statTxns : l.txnsIn(l.month);
    final inc = Ledger.total(shown, TxType.income), exp = Ledger.total(shown, TxType.expense), bal = inc - exp;
    final unit = switch (period) {
      StatPeriod.week => '주',
      StatPeriod.month => '달',
      StatPeriod.year => '해',
    };
    const white = TextStyle(color: Colors.white);
    return Container(
      color: AppColors.band(context),
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(6, 4, 16, 14),
          child: DefaultTextStyle(
            style: white,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Row(
                        children: [
                          IconButton(
                            tooltip: '이전 $unit',
                            onPressed: () => stats ? l.moveStat(-1) : l.moveMonth(-1),
                            icon: const Icon(Icons.chevron_left, color: Colors.white, size: 28),
                          ),
                          Flexible(
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                stats ? statRangeText(l) : '${l.month.year}년 ${l.month.month}월',
                                style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w700),
                              ),
                            ),
                          ),
                          IconButton(
                            tooltip: '다음 $unit',
                            onPressed: () => stats ? l.moveStat(1) : l.moveMonth(1),
                            icon: const Icon(Icons.chevron_right, color: Colors.white, size: 28),
                          ),
                        ],
                      ),
                    ),
                    if (stats ? !l.isCurrentStat : !l.isCurrentMonth)
                      TextButton(
                        onPressed: stats ? l.statToday : l.goToday,
                        style: TextButton.styleFrom(
                          foregroundColor: Colors.white,
                          backgroundColor: Colors.white.withValues(alpha: .16),
                        ),
                        child: Text(period == StatPeriod.year ? '올해' : '이번 $unit'),
                      ),
                  ],
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 4, 0, 10),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      Text('합계', style: white.copyWith(fontSize: 15, color: Colors.white70)),
                      const SizedBox(width: 10),
                      Flexible(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Text(
                            '${wonSigned(bal)}원',
                            key: const Key('balance'),
                            style: white.copyWith(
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
                ),
                Container(
                  margin: const EdgeInsets.only(left: 10),
                  padding: const EdgeInsets.only(top: 10),
                  decoration: const BoxDecoration(
                    border: Border(top: BorderSide(color: Colors.white30)),
                  ),
                  child: Row(
                    children: [
                      Expanded(child: _pair('수입', '${won(inc)}원')),
                      Container(
                        width: 1,
                        height: 18,
                        color: Colors.white30,
                        margin: const EdgeInsets.symmetric(horizontal: 14),
                      ),
                      Expanded(child: _pair('지출', '${won(exp)}원')),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _pair(String k, String v) => Row(
    children: [
      Text(k, style: const TextStyle(color: Colors.white, fontSize: 15)),
      const SizedBox(width: 8),
      Expanded(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerRight,
          child: Text(
            v,
            style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w700),
          ),
        ),
      ),
    ],
  );
}

/// 거래 한 줄. 누르면 수정 화면이 열려요.
class TxnTile extends StatelessWidget {
  const TxnTile(this.t, {super.key, this.balance, this.balanceLabel = '잔액'});
  final Txn t;

  /// 계좌 세부 화면: 이 내역 뒤의 계좌 잔액 (금액 아래 작게).
  final int? balance;
  final String balanceLabel;

  @override
  Widget build(BuildContext context) {
    final l = context.read<Ledger>();
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    final isTr = t.type == TxType.transfer;
    final cat = isTr ? '이체' : t.category;
    var sub = isTr ? '${l.accountName(t.accountId)} → ${l.accountName(t.toAccountId)}' : l.accountName(t.accountId);
    if (t.time.isNotEmpty) sub = '${t.time} · $sub';
    if (l.shared && t.author.isNotEmpty) sub = '$sub · ${t.author}';
    if (t.cancelled) {
      sub = '취소됨 · $sub';
    } else if (t.refunded > 0) {
      sub = '부분 취소 ${won(t.refunded)}원 · $sub';
    }
    final strike = t.cancelled ? TextDecoration.lineThrough : null;
    return InkWell(
      onTap: () => showEntrySheet(context, existing: t),
      child: Container(
        constraints: const BoxConstraints(minHeight: 58),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
        child: Row(
          children: [
            SizedBox(
              width: 92,
              child: Row(
                children: [
                  Dot(isTr ? transferColor : categoryColor(t.type, t.category)),
                  const SizedBox(width: 7),
                  Flexible(
                    child: Text(
                      cat,
                      style: TextStyle(color: muted, fontSize: 14),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    t.memo.isEmpty ? cat : t.memo,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 16, decoration: strike, color: t.cancelled ? muted : null),
                  ),
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          sub,
                          style: TextStyle(color: muted, fontSize: 13),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (t.raw.isNotEmpty) ...[
                        const SizedBox(width: 4),
                        Icon(
                          Icons.sms_outlined,
                          size: 14,
                          color: t.checked ? muted : AppColors.band(context),
                          semanticLabel: t.checked ? '결제 알림' : '확인 전 자동 기록',
                        ),
                      ],
                      if (t.hidden) ...[
                        const SizedBox(width: 4),
                        Icon(Icons.lock_outline, size: 14, color: muted, semanticLabel: '나만 보기'),
                      ],
                      if (t.recurId != null) ...[
                        const SizedBox(width: 4),
                        Icon(Icons.repeat, size: 14, color: muted, semanticLabel: '반복'),
                      ],
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  amountText(t),
                  style: TextStyle(
                    color: t.cancelled ? muted : AppColors.forType(context, t.type),
                    fontWeight: FontWeight.w600,
                    fontSize: 16,
                    decoration: strike,
                  ),
                ),
                if (balance != null)
                  Text(
                    '$balanceLabel ${balance! < 0 ? '−' : ''}${won(balance!.abs())}',
                    style: TextStyle(color: muted, fontSize: 12),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// 지우고 나서 되돌리기 버튼을 보여 줘요.
Future<void> deleteWithUndo(BuildContext context, Txn t) async {
  final l = context.read<Ledger>();
  final messenger = ScaffoldMessenger.of(context);
  final removed = await l.deleteTxn(t.id);
  if (removed == null) return;
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: const Text('내역을 삭제했어요.'),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 4),
        persist: false, // 되돌리기 버튼이 있어도 4초 뒤 사라져요
        action: SnackBarAction(label: '되돌리기', onPressed: () => l.restoreTxn(removed)),
      ),
    );
}
