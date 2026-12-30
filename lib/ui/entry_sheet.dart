import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../capture/capture.dart';
import '../capture/parser.dart';
import '../models/models.dart';
import '../state/ledger.dart';
import 'capture_settings.dart' show showBlockDialog;
import 'format.dart';
import 'home.dart' show deleteWithUndo;
import 'stats_view.dart' show ThousandsFormatter, parseWon;

/// 내역 추가/수정 시트. [existing] 이 있으면 수정, 없으면 새로 추가.
Future<void> showEntrySheet(BuildContext context, {Txn? existing, DateTime? date}) {
  final ledger = context.read<Ledger>();
  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    useSafeArea: true,
    builder: (_) => ChangeNotifierProvider.value(
      value: ledger,
      child: EntryForm(existing: existing, date: date, hostContext: context),
    ),
  );
}

/// ‘자동 기록 확인’ 화면에서 한 건씩 넘길 때.
class ReviewStep {
  const ReviewStep({required this.remaining, required this.onNext});

  /// 이것까지 포함해 남은 개수.
  final int remaining;
  final VoidCallback onNext;
}

class EntryForm extends StatefulWidget {
  const EntryForm({super.key, this.existing, this.date, required this.hostContext, this.review});
  final Txn? existing;
  final DateTime? date;
  final ReviewStep? review;

  /// 시트가 닫힌 뒤 되돌리기 알림을 띄울 화면.
  final BuildContext hostContext;

  @override
  State<EntryForm> createState() => _EntryFormState();
}

class _EntryFormState extends State<EntryForm> {
  late final Ledger l = context.read<Ledger>();
  late TxType type;
  late DateTime date;

  /// ‘HH:mm’ (빈 문자열이면 시각 없음)
  late String time;
  late String category;
  late String account;
  String? toAccount;
  bool repeat = false;
  bool cancelled = false;

  /// 나만 보기 (가족 가계부에 올리지 않아요).
  late bool hidden;
  String? error;

  /// 결제 문자·알림 원문 (있으면 아래에 보여 줘요).
  String raw = '';
  String card = ''; // 카드 단서 (알림의 마스킹 번호·카드 이름)
  final _amount = TextEditingController();
  final _memo = TextEditingController();
  final _refund = TextEditingController();

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    type = e?.type ?? TxType.expense;
    date = e?.date ?? widget.date ?? _defaultDate();
    time = e?.time ?? hhmm(DateTime.now()); // 새로 적을 때는 지금 시각
    category = e?.category ?? '';
    cancelled = e?.cancelled ?? false;
    hidden = e?.hidden ?? (l.shared && l.quiet);
    if ((e?.refunded ?? 0) > 0) _refund.text = won(e!.refunded);
    _fixCategory();
    final ids = l.accounts.map((a) => a.id).toList();
    account = e?.accountId ?? (ids.contains('card') ? 'card' : (ids.isEmpty ? '' : ids.first));
    toAccount = e?.toAccountId ?? ids.firstWhere((i) => i != account, orElse: () => account);
    if (e != null) {
      _amount.text = won(e.amount);
      _memo.text = e.memo;
      raw = e.raw;
      card = e.card;
    }
  }

  DateTime _defaultDate() => l.isCurrentMonth ? l.today : l.month;

  void _fixCategory() {
    final cats = categoriesFor(type);
    // 지운 분류로 적은 내역을 열었으면 그 분류를 그대로 둬요
    final keep =
        category.isNotEmpty &&
        widget.existing != null &&
        widget.existing!.type == type &&
        widget.existing!.category == category;
    if (cats.isNotEmpty && !keep && !cats.any((c) => c.name == category)) category = cats.first.name;
  }

  Future<void> _addCategory() async {
    final ctl = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(type == TxType.income ? '수입 분류 추가' : '지출 분류 추가'),
        content: TextField(
          key: const Key('newCategory'),
          controller: ctl,
          autofocus: true,
          maxLength: 10,
          decoration: const InputDecoration(hintText: '예: 반려동물, 육아, 자동차'),
          onSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('취소')),
          FilledButton(
            key: const Key('addCategoryOk'),
            onPressed: () => Navigator.pop(ctx, ctl.text),
            child: const Text('추가'),
          ),
        ],
      ),
    );
    if (name == null || name.trim().isEmpty || !mounted) return;
    final ok = await l.addCategory(type, name);
    if (!mounted) return;
    if (ok) {
      setState(() => category = name.trim());
    } else {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('‘${name.trim()}’ 분류는 이미 있어요')));
    }
  }

  Future<void> _removeCategory(String name) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('‘$name’ 분류를 지울까요?'),
        content: const Text('이 분류로 적은 내역은 그대로 남아요. 목록에서만 빠져요.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('취소')),
          FilledButton(
            key: const Key('removeCategoryOk'),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('지우기'),
          ),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    await l.removeCategory(type, name);
    if (!mounted) return;
    setState(() {
      if (category == name) category = categoriesFor(type).first.name;
    });
  }

  @override
  void dispose() {
    _amount.dispose();
    _memo.dispose();
    _refund.dispose();
    super.dispose();
  }

  /// 카드 결제 문자를 붙여 넣으면 금액·가게·날짜·분류를 채워요.
  Future<void> _fromMessage() async {
    final messenger = ScaffoldMessenger.of(widget.hostContext);
    final nav = Navigator.of(context);
    final text = await showDialog<String>(context: context, builder: (_) => const _PasteDialog());
    if (text == null || !mounted) return;
    final p = parsePayment(text, now: DateTime.now());
    if (p == null) {
      setState(() => error = null);
      messenger.showSnackBar(
        const SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text('결제 문자를 찾지 못했어요. 금액과 ‘승인’·‘결제’가 들어 있는지 확인해 주세요.'),
        ),
      );
      return;
    }
    final cap = Capturer(l);
    if (p.kind == PayKind.cancel) {
      final r = await cap.handle(p);
      nav.pop();
      messenger.showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text(switch (r.outcome) {
            CaptureOutcome.cancelled => '취소된 결제(${r.txn!.memo} ${won(p.amount)}원)를 ‘취소됨’으로 표시했어요.',
            CaptureOutcome.asked => '어느 결제의 취소인지 정하지 못했어요. 화면 위쪽에서 골라 주세요.',
            _ => '이미 처리한 취소예요.',
          }),
        ),
      );
      return;
    }
    final t = await cap.toTxn(p);
    setState(() {
      type = t.type;
      date = t.date;
      time = t.time;
      category = t.category;
      account = t.accountId;
      _amount.text = won(t.amount);
      _memo.text = t.memo;
      raw = t.raw;
      card = t.card;
      error = null;
    });
  }

  /// 원문을 지금의 인식 규칙으로 다시 읽어 빈 칸·틀린 칸을 채워요 (계좌·날짜는 그대로).
  void _reparse() {
    // 토스 계좌로 들어간 내역이면 토스 알림 형식으로 읽어요
    final p = parsePayment(raw, now: date.add(const Duration(days: 1)), app: l.accountName(account));
    final messenger = ScaffoldMessenger.of(widget.hostContext);
    if (p == null || p.kind == PayKind.cancel) {
      messenger.showSnackBar(
        const SnackBar(behavior: SnackBarBehavior.floating, content: Text('이 알림에서 결제 내용을 찾지 못했어요.')),
      );
      return;
    }
    setState(() {
      _amount.text = won(p.amount);
      if (p.merchant.isNotEmpty) _memo.text = p.merchant;
      if (card.isEmpty && p.cardHint.isNotEmpty) card = p.cardHint;
      if (type != TxType.transfer) {
        final c = guessCategory(
          p.merchant,
          p.kind,
          history: l.rememberedCategory(p.kind == PayKind.income ? TxType.income : TxType.expense, p.merchant),
        );
        if (c != '기타' || category.isEmpty) category = c;
        _fixCategory();
      }
      error = null;
    });
  }

  /// 내가 적은 내역만 숨길 수 있어요 (가족이 적은 걸 숨기면 가족 쪽에서 지워지니까).
  bool get _canHide {
    final e = widget.existing;
    return hidden || (Ledger.canHide && l.shared && (e == null || e.hidden || e.author == l.author));
  }

  Future<void> _pickDate() async {
    final d = await showDatePicker(
      context: context,
      initialDate: date,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (d != null) setState(() => date = d);
  }

  Future<void> _pickTime() async {
    final parts = time.split(':');
    final init = parts.length == 2
        ? TimeOfDay(hour: int.tryParse(parts[0]) ?? 12, minute: int.tryParse(parts[1]) ?? 0)
        : TimeOfDay.now();
    final t = await showTimePicker(context: context, initialTime: init);
    if (t != null) setState(() => time = hhmm(DateTime(2000, 1, 1, t.hour, t.minute)));
  }

  Future<void> _save() async {
    final amount = parseWon(_amount.text);
    final err = amount <= 0
        ? '금액을 입력해 주세요.'
        : l.accounts.isEmpty
        ? '자산 탭에서 계좌를 먼저 추가해 주세요.'
        : type == TxType.transfer && account == toAccount
        ? '보내는 곳과 받는 곳이 같아요.'
        : null;
    if (err != null) return setState(() => error = err);

    final e = widget.existing;
    final t = Txn(
      id: e?.id ?? l.newId(),
      type: type,
      date: date,
      amount: amount,
      category: type == TxType.transfer ? '' : category,
      accountId: account,
      toAccountId: type == TxType.transfer ? toAccount : null,
      memo: _memo.text.trim(),
      createdAt: e?.createdAt,
      recurId: e?.recurId,
      author: e?.author ?? l.author,
      raw: raw,
      time: time,
      card: card,
      hidden: hidden,
      cancelled: cancelled || (!cancelled && parseWon(_refund.text) >= amount && amount > 0),
      refunded: cancelled || parseWon(_refund.text) >= amount ? 0 : parseWon(_refund.text),
    );
    // 가게별 분류 기억은 가족과 같이 써서, 나만 보기 내역은 남기지 않아요
    if (t.type != TxType.transfer && !t.hidden) unawaited(l.rememberCategory(t.type, t.memo, t.category));
    final review = widget.review;
    if (review != null) {
      await l.saveTxn(t);
      review.onNext();
      return;
    }
    final nav = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(widget.hostContext);
    if (repeat && e == null) {
      await l.addRecurring(t); // 반복 규칙이 오늘까지의 내역을 만들어요
      l.selectDay(date);
    } else {
      await l.saveTxn(t);
    }
    nav.pop();
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 2),
          content: Text(e != null ? '수정했어요.' : (repeat ? '매월 ${date.day}일에 반복해서 기록할게요.' : '저장했어요.')),
        ),
      );
  }

  /// ‘이런 알림 기록 안 하기’: 제외 규칙을 추가하고, 고르면 이 내역도 지워요.
  Future<void> _block() async {
    final e = widget.existing;
    final nav = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final host = widget.hostContext;
    final del = await showBlockDialog(context, raw, canDelete: e != null);
    if (!mounted || del == null) return;
    if (del && e != null) {
      final review = widget.review;
      if (review != null) {
        await l.deleteTxn(e.id);
        review.onNext();
      } else {
        nav.pop();
        if (host.mounted) deleteWithUndo(host, e);
      }
      return;
    }
    messenger.showSnackBar(const SnackBar(behavior: SnackBarBehavior.floating, content: Text('다음부터 이런 알림은 기록하지 않아요.')));
  }

  /// 자동 기록 확인: 삭제 / 건너뛰기 / 확인(남은 개수)
  Widget _reviewButtons() {
    final r = widget.review!;
    const h = Size(0, 52);
    return Row(
      children: [
        Expanded(
          child: OutlinedButton.icon(
            key: const Key('reviewDelete'),
            style: OutlinedButton.styleFrom(foregroundColor: AppColors.expense(context), minimumSize: h),
            onPressed: () async {
              await l.deleteTxn(widget.existing!.id);
              r.onNext();
            },
            icon: const Icon(Icons.delete_outline, size: 20),
            label: const Text('삭제'),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: OutlinedButton.icon(
            key: const Key('reviewSkip'),
            style: OutlinedButton.styleFrom(minimumSize: h),
            onPressed: r.onNext,
            icon: const Icon(Icons.redo, size: 20),
            label: const Text('건너뛰기'),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: FilledButton(
            key: const Key('reviewOk'),
            style: FilledButton.styleFrom(backgroundColor: AppColors.band(context), minimumSize: h),
            onPressed: _save,
            child: Text('확인 (${r.remaining})', style: const TextStyle(fontSize: 16)),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final cats = [
      ...categoriesFor(type),
      if (type != TxType.transfer && category.isNotEmpty && !categoriesFor(type).any((c) => c.name == category))
        Category(category, transferColor),
    ];
    final accountItems = [for (final a in l.accounts) DropdownMenuItem(value: a.id, child: Text(a.name))];
    final ids = l.accounts.map((a) => a.id).toSet();
    final label = TextStyle(color: cs.onSurfaceVariant, fontSize: 15);

    Widget field(String name, Widget child) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          SizedBox(width: 76, child: Text(name, style: label)),
          Expanded(child: child),
        ],
      ),
    );

    return Padding(
      padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.of(context).viewInsets.bottom),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.existing == null)
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  key: const Key('fromMessage'),
                  onPressed: _fromMessage,
                  icon: const Icon(Icons.sms_outlined, size: 18),
                  label: const Text('결제 문자로 입력'),
                ),
              ),
            SegmentedButton<TxType>(
              segments: [for (final t in TxType.values) ButtonSegment(value: t, label: Text(t.label))],
              selected: {type},
              showSelectedIcon: false,
              style: ButtonStyle(
                foregroundColor: WidgetStateProperty.resolveWith(
                  (s) => s.contains(WidgetState.selected) ? AppColors.forType(context, type) : null,
                ),
              ),
              onSelectionChanged: (s) => setState(() {
                type = s.first;
                _fixCategory();
              }),
            ),
            const SizedBox(height: 8),
            field(
              '날짜',
              Row(
                children: [
                  Expanded(
                    child: InkWell(
                      key: const Key('date'),
                      onTap: _pickDate,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        child: Text(
                          '${date.year}. ${date.month}. ${date.day}. (${weekdayOf(date)})',
                          style: const TextStyle(fontSize: 16),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  ),
                  InkWell(
                    key: const Key('time'),
                    onTap: _pickTime,
                    borderRadius: BorderRadius.circular(8),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 4),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.schedule, size: 18, color: cs.onSurfaceVariant),
                          const SizedBox(width: 4),
                          Text(
                            time.isEmpty ? '시간' : time,
                            style: TextStyle(fontSize: 16, color: time.isEmpty ? cs.onSurfaceVariant : null),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            field(
              '금액',
              TextField(
                key: const Key('amount'),
                controller: _amount,
                autofocus: widget.existing == null,
                keyboardType: TextInputType.number,
                textAlign: TextAlign.right,
                inputFormatters: [ThousandsFormatter()],
                style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800),
                decoration: InputDecoration(
                  hintText: '0',
                  suffixText: '원',
                  border: const UnderlineInputBorder(),
                  errorText: error,
                ),
                onChanged: (_) => error == null ? null : setState(() => error = null),
              ),
            ),
            if (type != TxType.transfer) ...[
              Padding(
                padding: const EdgeInsets.only(top: 12, bottom: 8),
                child: Text('분류', style: label),
              ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final c in cats)
                    GestureDetector(
                      // 직접 추가한 분류는 길게 눌러 지워요
                      onLongPress: l.isCustomCategory(type, c.name) ? () => _removeCategory(c.name) : null,
                      child: ChoiceChip(
                        showCheckmark: false,
                        avatar: Dot(c.color, size: 8),
                        label: Text(c.name),
                        selected: c.name == category,
                        onSelected: (_) => setState(() => category = c.name),
                      ),
                    ),
                  ActionChip(
                    key: const Key('addCategory'),
                    avatar: const Icon(Icons.add, size: 16),
                    label: const Text('추가'),
                    onPressed: _addCategory,
                  ),
                ],
              ),
              const SizedBox(height: 8),
            ],
            field(
              type == TxType.transfer ? '보내는 곳' : '계좌',
              DropdownButtonFormField<String>(
                key: ValueKey('from$type'),
                initialValue: ids.contains(account) ? account : null,
                items: accountItems,
                decoration: const InputDecoration(border: UnderlineInputBorder()),
                onChanged: (v) => setState(() => account = v ?? account),
              ),
            ),
            if (card.isNotEmpty && type != TxType.transfer)
              Padding(
                padding: const EdgeInsets.only(left: 76, bottom: 4),
                child: Text(
                  '알림의 카드: $card',
                  key: const Key('cardHint'),
                  style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant, fontSize: 12),
                ),
              ),
            if (type == TxType.transfer)
              field(
                '받는 곳',
                DropdownButtonFormField<String>(
                  initialValue: ids.contains(toAccount) ? toAccount : null,
                  items: accountItems,
                  decoration: const InputDecoration(border: UnderlineInputBorder()),
                  onChanged: (v) => setState(() => toAccount = v),
                ),
              ),
            field(
              '메모',
              TextField(
                key: const Key('memo'),
                controller: _memo,
                maxLength: 40,
                decoration: const InputDecoration(
                  hintText: '예: 점심, 마트 장보기',
                  border: UnderlineInputBorder(),
                  counterText: '',
                ),
              ),
            ),
            if (raw.isNotEmpty) RawMessage(raw, onReparse: _reparse, onBlock: _block),
            if (widget.review == null && _canHide)
              SwitchListTile(
                key: const Key('hidden'),
                contentPadding: EdgeInsets.zero,
                value: hidden,
                onChanged: (v) => setState(() => hidden = v),
                secondary: Icon(hidden ? Icons.lock_outline : Icons.lock_open_outlined),
                title: const Text('나만 보기'),
                subtitle: const Text('가족에게 안 보이고 이 기기에만 저장돼요. 앱을 지우거나 다시 로그인하면 사라져요'),
              ),
            if (widget.existing != null && widget.review == null && type != TxType.transfer)
              SwitchListTile(
                key: const Key('cancelled'),
                contentPadding: EdgeInsets.zero,
                value: cancelled,
                onChanged: (v) => setState(() => cancelled = v),
                title: const Text('취소된 결제'),
                subtitle: const Text('목록에 줄을 그어 남기고, 합계·통계·잔액에서는 빼요'),
              ),
            if (widget.existing != null && widget.review == null && type == TxType.expense && !cancelled)
              field(
                '부분 취소',
                TextField(
                  key: const Key('refund'),
                  controller: _refund,
                  keyboardType: TextInputType.number,
                  textAlign: TextAlign.right,
                  inputFormatters: [ThousandsFormatter()],
                  decoration: const InputDecoration(hintText: '0', suffixText: '원', helperText: '돌려받은 금액만큼 합계에서 빼요'),
                ),
              ),
            if (widget.existing == null)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: repeat,
                onChanged: (v) => setState(() => repeat = v),
                title: const Text('매월 반복'),
                subtitle: Text('매월 ${date.day}일에 자동으로 기록해요 (월세, 구독료, 급여 등)'),
              ),
            const SizedBox(height: 12),
            if (widget.review != null)
              _reviewButtons()
            else
              Row(
                children: [
                  if (widget.existing != null)
                    TextButton(
                      style: TextButton.styleFrom(foregroundColor: AppColors.expense(context)),
                      onPressed: () {
                        Navigator.pop(context);
                        deleteWithUndo(widget.hostContext, widget.existing!);
                      },
                      child: const Text('삭제'),
                    ),
                  const Spacer(),
                  TextButton(onPressed: () => Navigator.pop(context), child: const Text('취소')),
                  const SizedBox(width: 8),
                  FilledButton(
                    key: const Key('save'),
                    style: FilledButton.styleFrom(
                      backgroundColor: AppColors.band(context),
                      minimumSize: const Size(120, 48),
                    ),
                    onPressed: _save,
                    child: const Text('저장', style: TextStyle(fontSize: 16)),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

/// 받은 결제 문자·알림 원문.
class RawMessage extends StatelessWidget {
  const RawMessage(this.text, {super.key, this.onReparse, this.onBlock});
  final String text;

  /// ‘이런 알림 기록 안 하기’
  final VoidCallback? onBlock;

  /// ‘다시 읽기’: 고쳐진 인식 규칙으로 금액·가게·분류를 다시 채워요.
  final VoidCallback? onReparse;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      key: const Key('rawMessage'),
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
      decoration: BoxDecoration(color: cs.surfaceContainerHighest, borderRadius: BorderRadius.circular(12)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.sms_outlined, size: 16, color: cs.onSurfaceVariant),
              const SizedBox(width: 6),
              Text('받은 결제 알림', style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13)),
              const Spacer(),
              if (onReparse != null)
                TextButton(
                  key: const Key('reparse'),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  onPressed: onReparse,
                  child: const Text('다시 읽기'),
                ),
            ],
          ),
          const SizedBox(height: 6),
          SelectableText(text, style: TextStyle(color: cs.onSurfaceVariant, fontSize: 14, height: 1.4)),
          if (onBlock != null)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                key: const Key('blockThis'),
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  foregroundColor: cs.onSurfaceVariant,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                ),
                onPressed: onBlock,
                icon: const Icon(Icons.block, size: 16),
                label: const Text('이런 알림 기록 안 하기'),
              ),
            ),
        ],
      ),
    );
  }
}

class _PasteDialog extends StatefulWidget {
  const _PasteDialog();

  @override
  State<_PasteDialog> createState() => _PasteDialogState();
}

class _PasteDialogState extends State<_PasteDialog> {
  final _c = TextEditingController();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('결제 문자로 입력'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text('카드 결제 문자나 알림을 복사해서 붙여 넣으세요. 금액·가게·날짜를 채워 드려요.'),
        const SizedBox(height: 12),
        TextField(
          key: const Key('pasteField'),
          controller: _c,
          autofocus: true,
          minLines: 4,
          maxLines: 8,
          decoration: const InputDecoration(hintText: '예: 신한카드(1234)승인 홍*동 12,500원(일시불)12/07 12:34 스타벅스'),
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () async {
              try {
                final d = await Clipboard.getData(Clipboard.kTextPlain);
                if (d?.text != null) setState(() => _c.text = d!.text!);
              } catch (_) {}
            },
            icon: const Icon(Icons.content_paste, size: 18),
            label: const Text('복사한 내용 붙여넣기'),
          ),
        ),
      ],
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('취소')),
      FilledButton(
        key: const Key('pasteOk'),
        onPressed: () => Navigator.pop(context, _c.text),
        child: const Text('채우기'),
      ),
    ],
  );
}
