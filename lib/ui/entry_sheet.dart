import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../models/models.dart';
import '../state/ledger.dart';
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

class EntryForm extends StatefulWidget {
  const EntryForm({super.key, this.existing, this.date, required this.hostContext});
  final Txn? existing;
  final DateTime? date;

  /// 시트가 닫힌 뒤 되돌리기 알림을 띄울 화면.
  final BuildContext hostContext;

  @override
  State<EntryForm> createState() => _EntryFormState();
}

class _EntryFormState extends State<EntryForm> {
  late final Ledger l = context.read<Ledger>();
  late TxType type;
  late DateTime date;
  late String category;
  late String account;
  String? toAccount;
  bool repeat = false;
  String? error;
  final _amount = TextEditingController();
  final _memo = TextEditingController();

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    type = e?.type ?? TxType.expense;
    date = e?.date ?? widget.date ?? _defaultDate();
    category = e?.category ?? '';
    _fixCategory();
    final ids = l.accounts.map((a) => a.id).toList();
    account = e?.accountId ?? (ids.contains('card') ? 'card' : (ids.isEmpty ? '' : ids.first));
    toAccount = e?.toAccountId ?? ids.firstWhere((i) => i != account, orElse: () => account);
    if (e != null) {
      _amount.text = won(e.amount);
      _memo.text = e.memo;
    }
  }

  DateTime _defaultDate() => l.isCurrentMonth ? l.today : l.month;

  void _fixCategory() {
    final cats = categoriesFor(type);
    if (cats.isNotEmpty && !cats.any((c) => c.name == category)) category = cats.first.name;
  }

  @override
  void dispose() {
    _amount.dispose();
    _memo.dispose();
    super.dispose();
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
    );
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

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final cats = categoriesFor(type);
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
              InkWell(
                key: const Key('date'),
                onTap: _pickDate,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Row(
                    children: [
                      Text(
                        '${date.year}. ${date.month}. ${date.day}. (${weekdayOf(date)})',
                        style: const TextStyle(fontSize: 16),
                      ),
                      const Spacer(),
                      Icon(Icons.calendar_today_outlined, size: 20, color: cs.onSurfaceVariant),
                    ],
                  ),
                ),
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
                    ChoiceChip(
                      showCheckmark: false,
                      avatar: Dot(c.color, size: 8),
                      label: Text(c.name),
                      selected: c.name == category,
                      onSelected: (_) => setState(() => category = c.name),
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
            if (widget.existing == null)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: repeat,
                onChanged: (v) => setState(() => repeat = v),
                title: const Text('매월 반복'),
                subtitle: Text('매월 ${date.day}일에 자동으로 기록해요 (월세, 구독료, 급여 등)'),
              ),
            const SizedBox(height: 12),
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
