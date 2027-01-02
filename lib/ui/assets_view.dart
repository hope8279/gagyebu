import 'package:material_ui/material_ui.dart';

import 'account_detail.dart';
import '../update/updater.dart';

import 'package:provider/provider.dart';

import '../sync/sync_service.dart';
import '../version.dart';
import 'settings_screen.dart';

import '../capture/android_capture.dart';
import '../models/models.dart';
import '../state/ledger.dart';
import 'capture_settings.dart';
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
              Row(
                children: [
                  const Text(
                    '자산',
                    style: TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w700),
                  ),
                  const Spacer(),
                  IconButton(
                    key: const Key('openSettings'),
                    tooltip: '설정',
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.settings_outlined, color: Colors.white),
                    onPressed: () => openSettings(context),
                  ),
                ],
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
    final bills = l.cardBills;

    Widget groupTitle(String t) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 2),
      child: Text(
        t,
        style: TextStyle(color: muted, fontSize: 13, fontWeight: FontWeight.w600),
      ),
    );

    return Material(
      color: pageBackground(context),
      child: ListView(
        padding: const EdgeInsets.only(top: 4, bottom: 96),
        children: [
          const AttentionBanner(),
          SectionBox(
            title: '계좌',
            key: const Key('accountsBox'),
            children: [
              for (final g in groups) ...[
                groupTitle(g.label),
                for (final a in l.accounts.where((a) => a.group == g))
                  ListTile(
                    title: Text(a.name),
                    subtitle: a.hasPerf ? CardPerfBar(l.perfOf(a)) : null,
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _AccountAmount(spend: l.spendOf(a), from: l.spendStart(a), balance: bal[a.id] ?? 0),
                        Icon(Icons.chevron_right, color: muted, size: 20),
                      ],
                    ),
                    onTap: () => openAccountDetail(context, a),
                  ),
              ],
              const Divider(height: 1),
              TextButton.icon(
                onPressed: () => showAccountSheet(context, null),
                icon: const Icon(Icons.add),
                label: const Text('계좌 추가'),
              ),
            ],
          ),
          if (bills.isNotEmpty)
            SectionBox(
              title: '다음 카드 결제 예정',
              trailing: bills.length > 1
                  ? Text(
                      '합계 ${won(bills.fold<int>(0, (s, b) => s + b.amount))}원',
                      key: const Key('billTotal'),
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    )
                  : null,
              children: [
                for (final b in bills)
                  ListTile(
                    key: Key('bill-${b.account.id}'),
                    title: Text(b.account.name),
                    subtitle: Text(billPeriodText(b)),
                    trailing: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text('${won(b.amount)}원', style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 16)),
                        Text('${b.payDate.month}월 ${b.payDate.day}일 결제', style: TextStyle(color: muted, fontSize: 12)),
                      ],
                    ),
                    onTap: () => openAccountDetail(context, b.account),
                  ),
              ],
            ),
          // 새로 등록하는 곳은 없어요 (결제 알림으로 다 기록돼서). 예전에 등록한 게 있을 때만 보여요
          if (l.recurring.isNotEmpty)
            SectionBox(
              title: '매월 반복',
              children: [
                for (final r in l.recurring)
                  ListTile(
                    leading: Dot(
                      r.type == TxType.transfer ? transferColor : categoryColor(r.type, r.category),
                      size: 10,
                    ),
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
                            final ok = await confirmDialog(context, '반복을 그만할까요?', '이미 기록된 내역은 그대로 남아요.');
                            if (ok) await l.deleteRecurring(r.id);
                          },
                        ),
                      ],
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}

/// 계좌 오른쪽 금액: 쓴 금액(아래에 무슨 금액인지)이나 잔액.
class _AccountAmount extends StatelessWidget {
  const _AccountAmount({required this.spend, required this.from, required this.balance});
  final int? spend;
  final DateTime? from;
  final int balance;

  @override
  Widget build(BuildContext context) {
    final v = spend == null ? balance : -spend!;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Text(
          '${v < 0 ? '−' : ''}${won(v.abs())}원',
          style: TextStyle(fontWeight: FontWeight.w600, fontSize: 16, color: v < 0 ? AppColors.expense(context) : null),
        ),
        if (spend != null)
          Text(
            '${from!.month}/${from!.day}부터',
            style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant, fontSize: 11),
          ),
      ],
    );
  }
}

/// 자산·설정 화면의 바탕 (상자가 도드라지게 옅은 회색).
Color pageBackground(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark ? const Color(0xFF060A08) : const Color(0xFFF2F4F3);

/// 제목이 있는 흰 둥근 상자 한 구역.
class SectionBox extends StatelessWidget {
  const SectionBox({super.key, required this.title, required this.children, this.trailing});
  final String title;
  final List<Widget> children;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
    // Material 이라야 안의 목록을 눌렀을 때 물결 효과가 보여요
    child: Material(
      color: Theme.of(context).colorScheme.surface,
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
            child: Row(
              children: [
                Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                const Spacer(),
                ?trailing,
              ],
            ),
          ),
          ...children,
          const SizedBox(height: 4),
        ],
      ),
    ),
  );
}

/// 확인이 필요할 때만 자산 탭 위에 한 줄: 자동 인식 꺼짐, 놓친 결제 알림, 가족 동기화 문제.
class AttentionBanner extends StatelessWidget {
  const AttentionBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final c = context.watch<AndroidCapture>();
    final s = context.watch<SyncService>();
    final msgs = [
      if (c.supported && !c.enabled) '결제 알림 자동 인식이 꺼져 있어요',
      if (s.household != null && s.status == SyncStatus.error) '가족 가계부와 맞추지 못했어요',
    ];
    if (msgs.isEmpty) return const SizedBox.shrink();
    final err = Theme.of(context).colorScheme.error;
    return Padding(
      key: const Key('attention'),
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
      child: Material(
        color: err.withValues(alpha: 0.08),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: err.withValues(alpha: 0.3)),
        ),
        clipBehavior: Clip.antiAlias,
        child: ListTile(
          leading: Icon(Icons.error_outline, color: err),
          title: Text(msgs.join('\n'), style: TextStyle(color: err, fontSize: 14, height: 1.4)),
          trailing: Icon(Icons.chevron_right, color: err),
          onTap: () => openSettings(context),
        ),
      ),
    );
  }
}

Future<bool> confirmDialog(BuildContext context, String title, String body) async =>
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
  late final _min = TextEditingController(text: (widget.a?.perfMin ?? 0) > 0 ? won(widget.a!.perfMin) : '');
  late final _cap = TextEditingController(text: (widget.a?.perfCap ?? 0) > 0 ? won(widget.a!.perfCap) : '');
  late int start = widget.a?.perfStart ?? 1;
  late int payDay = widget.a?.payDay ?? 0;
  late int billStart = widget.a?.billStart ?? 1;
  String? error;

  @override
  void dispose() {
    _name.dispose();
    _init.dispose();
    _min.dispose();
    _cap.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.read<Ledger>();
    final a = widget.a;
    return SingleChildScrollView(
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
              helperText: group == AccountGroup.card
                  ? '계좌 세부 화면의 누적 금액에만 더해져요.'
                  : group == AccountGroup.cash
                  ? '적어 두면 잔액을, 비워 두면 이번 달 쓴 금액을 보여 줘요.'
                  : '기록을 시작한 시점의 금액이에요. 이후 잔액은 내역으로 계산돼요.',
              suffixText: '원',
            ),
          ),
          if (group == AccountGroup.card) ...[
            const SizedBox(height: 16),
            Text('카드 실적 (가족과 같이 봐요)', style: Theme.of(context).textTheme.titleSmall),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    key: const Key('perfMin'),
                    controller: _min,
                    keyboardType: TextInputType.number,
                    inputFormatters: [ThousandsFormatter()],
                    decoration: const InputDecoration(labelText: '최소 실적', hintText: '없음', suffixText: '원'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextField(
                    key: const Key('perfCap'),
                    controller: _cap,
                    keyboardType: TextInputType.number,
                    inputFormatters: [ThousandsFormatter()],
                    decoration: const InputDecoration(labelText: '혜택 한도 (사용 금액)', hintText: '없음', suffixText: '원'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                const Text('실적 기간 시작일'),
                const SizedBox(width: 12),
                DropdownButton<int>(
                  key: const Key('perfStart'),
                  value: start,
                  items: [for (var d = 1; d <= 28; d++) DropdownMenuItem(value: d, child: Text('$d일'))],
                  onChanged: (v) => setState(() => start = v ?? start),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    start == 1 ? '매월 1일~말일' : '$start일~다음 달 ${start - 1}일',
                    style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant, fontSize: 13),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Text('카드 결제일 (결제 예정 금액)', style: Theme.of(context).textTheme.titleSmall),
            Row(
              children: [
                const Text('결제일'),
                const SizedBox(width: 12),
                DropdownButton<int>(
                  key: const Key('payDay'),
                  value: payDay,
                  items: [
                    const DropdownMenuItem(value: 0, child: Text('안 씀')),
                    for (var d = 1; d <= 28; d++) DropdownMenuItem(value: d, child: Text('매월 $d일')),
                  ],
                  onChanged: (v) => setState(() => payDay = v ?? payDay),
                ),
              ],
            ),
            if (payDay > 0) ...[
              Row(
                children: [
                  const Text('이용 기간 시작일'),
                  const SizedBox(width: 12),
                  DropdownButton<int>(
                    key: const Key('billStart'),
                    value: billStart,
                    items: [for (var d = 1; d <= 28; d++) DropdownMenuItem(value: d, child: Text('$d일'))],
                    onChanged: (v) => setState(() => billStart = v ?? billStart),
                  ),
                ],
              ),
              Builder(
                builder: (_) {
                  final pay = Ledger.nextPayDate(payDay, l.today);
                  final (s, e) = Ledger.billPeriod(billStart, pay);
                  return Text(
                    '다음 결제 ${pay.month}월 ${pay.day}일 → ${s.month}/${s.day}~${e.month}/${e.day} 사용분\n'
                    '카드사 앱이나 명세서의 이용 기간과 같은지 확인해 주세요.',
                    key: const Key('billPreview'),
                    style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant, fontSize: 13),
                  );
                },
              ),
            ],
          ],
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
                  final card = group == AccountGroup.card;
                  final capture = context.read<AndroidCapture>();
                  final base = a == null
                      ? l.newAccount(name, group, v)
                      : a.copyWith(name: name, group: group, initial: init);
                  await l.saveAccount(
                    base.copyWith(
                      perfMin: card ? parseWon(_min.text) : 0,
                      perfCap: card ? parseWon(_cap.text) : 0,
                      perfStart: card ? start : 1,
                      payDay: card ? payDay : 0,
                      billStart: card ? billStart : 1,
                    ),
                  );
                  // 카드 실적·결제 예정 알림을 띄우려면 Android 13+ 에서 알림 허용이 필요해요
                  if (card && (parseWon(_min.text) > 0 || parseWon(_cap.text) > 0 || payDay > 0)) {
                    await capture.askNotifyPermission();
                  }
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

/// Android: 카드 결제 알림 자동 인식 켜기.
class AutoCaptureCard extends StatelessWidget {
  const AutoCaptureCard({super.key});

  @override
  Widget build(BuildContext context) {
    final c = context.watch<AndroidCapture>();
    if (!c.supported) return const SizedBox.shrink();
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return SectionBox(
      title: '결제 알림 자동 인식',
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    c.enabled ? Icons.notifications_active_outlined : Icons.notifications_off_outlined,
                    color: c.enabled ? AppColors.band(context) : muted,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      c.enabled ? '결제 알림 자동 인식 켜짐' : '결제 알림 자동 인식',
                      style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 16),
                    ),
                  ),
                  if (!c.enabled) FilledButton(onPressed: c.openSettings, child: const Text('켜기')),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                c.enabled
                    ? '카드 승인·입금 알림과 문자가 오면 자동으로 기록해요. 같은 결제가 문자와 앱 알림으로 두 번 와도 한 번만 들어가요.'
                    : '‘켜기’ → 목록에서 ‘나의 가계부’ → 허용. 회색으로 막혀 있으면 아래 ‘앱 정보’에서 오른쪽 위 ⋮ → ‘제한된 설정 허용’을 먼저 눌러 주세요.',
                style: TextStyle(color: muted, fontSize: 14, height: 1.5),
              ),
              if (c.enabled && c.missed > 0)
                Padding(
                  key: const Key('missedHint'),
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    '꺼져 있는 앱에서 온 결제 알림 ${c.missed}건을 놓쳤어요. ‘알림 설정’에서 그 앱을 켜 주세요.',
                    style: TextStyle(color: Theme.of(context).colorScheme.error, fontSize: 14, height: 1.5),
                  ),
                ),
              Row(
                children: [
                  if (!c.enabled)
                    TextButton(
                      onPressed: c.openAppInfo,
                      style: TextButton.styleFrom(padding: EdgeInsets.zero),
                      child: const Text('앱 정보 열기'),
                    ),
                  const Spacer(),
                  TextButton.icon(
                    key: const Key('captureSettings'),
                    onPressed: () => openCaptureSettings(context),
                    icon: const Icon(Icons.tune, size: 18),
                    label: const Text('알림 설정'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// 맨 아래 ‘나의 가계부 버전 0.2.0 (6)’.
class VersionLabel extends StatelessWidget {
  const VersionLabel({super.key});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
    child: Column(
      children: [
        Text(
          '나의 가계부 버전 $appVersionText',
          key: const Key('version'),
          textAlign: TextAlign.center,
          style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant, fontSize: 13),
        ),
        if (appUpdater != null)
          TextButton(
            key: const Key('checkUpdate'),
            onPressed: () => checkUpdateNow(context),
            child: const Text('업데이트 확인'),
          ),
      ],
    ),
  );
}

/// 카드 실적 막대: ‘실적 220,000 / 300,000원 · 80,000원 남음 · 5일 남음’, ‘한도 650,000 / 1,000,000원’.
class CardPerfBar extends StatelessWidget {
  const CardPerfBar(this.p, {super.key});
  final CardPerf p;

  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    final good = AppColors.band(context);
    Widget bar(double v, Color c) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(4),
        child: LinearProgressIndicator(
          value: v.clamp(0, 1),
          minHeight: 6,
          color: c,
          backgroundColor: AppColors.soft(context),
        ),
      ),
    );
    final style = TextStyle(color: muted, fontSize: 12);
    return Column(
      key: Key('perf-${p.account.id}'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 4),
        if (p.min > 0) ...[
          Text(
            p.met
                ? '실적 ${won(p.spent)} / ${won(p.min)}원 · 달성'
                : '실적 ${won(p.spent)} / ${won(p.min)}원 · ${won(p.remaining)}원 남음 · ${p.daysLeft}일 남음',
            style: style,
          ),
          bar(p.spent / p.min, p.met ? good : AppColors.expense(context).withValues(alpha: .7)),
        ],
        if (p.cap > 0) ...[
          Text(p.capReached ? '혜택 한도 ${won(p.cap)}원 다 씀' : '혜택 한도 ${won(p.spent)} / ${won(p.cap)}원', style: style),
          bar(p.spent / p.cap, p.capReached ? AppColors.expense(context) : muted),
        ],
      ],
    );
  }
}

/// ‘12/1~12/31 사용분’ (이용 기간이 안 끝났으면 ‘지금까지’).
String billPeriodText(CardBill b) =>
    '${b.start.month}/${b.start.day}~${b.end.month}/${b.end.day} ${b.inProgress ? '지금까지 사용분' : '사용분'}';

/// 계좌 세부 화면의 결제 예정 줄.
class CardBillText extends StatelessWidget {
  const CardBillText(this.b, {super.key});
  final CardBill b;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('다음 결제 ${b.payDate.month}월 ${b.payDate.day}일', style: const TextStyle(fontWeight: FontWeight.w600)),
            Text(
              billPeriodText(b),
              style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant, fontSize: 13),
            ),
          ],
        ),
      ),
      Text('${won(b.amount)}원', style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 16)),
    ],
  );
}
