import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../state/ledger.dart';
import 'entry_sheet.dart';

/// 결제 알림으로 자동 기록한 내역을 한 건씩 확인해요.
/// 받은 알림 원문을 보면서 분류·메모를 고치고, 삭제 / 건너뛰기 / 확인.
Future<void> openReview(BuildContext context) {
  final ledger = context.read<Ledger>();
  final messenger = ScaffoldMessenger.of(context);
  return Navigator.of(context)
      .push<int>(
        MaterialPageRoute(
          builder: (_) => ChangeNotifierProvider.value(value: ledger, child: const ReviewScreen()),
        ),
      )
      .then((left) {
        if (left == null) return;
        messenger
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              behavior: SnackBarBehavior.floating,
              content: Text(left == 0 ? '자동 기록을 모두 확인했어요.' : '건너뛴 $left건은 나중에 다시 확인할 수 있어요.'),
            ),
          );
      });
}

class ReviewScreen extends StatefulWidget {
  const ReviewScreen({super.key});

  @override
  State<ReviewScreen> createState() => _ReviewScreenState();
}

class _ReviewScreenState extends State<ReviewScreen> {
  late final Ledger l = context.read<Ledger>();

  /// 화면을 열 때의 목록 (확인하는 사이 순서가 바뀌지 않게).
  late final List<String> ids = [for (final t in l.toReview) t.id];
  final skipped = <String>{};
  int i = 0;

  void _next() {
    if (!mounted) return;
    final cur = ids[i];
    if (l.txnById(cur) case final t? when !t.checked) skipped.add(cur);
    setState(() => i++);
    _skipGone();
    if (i >= ids.length) Navigator.pop(context, skipped.length);
  }

  /// 그사이 지워졌거나 (가족이) 확인한 건 넘어가요.
  void _skipGone() {
    while (i < ids.length) {
      final t = l.txnById(ids[i]);
      if (t != null && !t.checked) break;
      i++;
    }
  }

  @override
  void initState() {
    super.initState();
    _skipGone();
  }

  @override
  Widget build(BuildContext context) {
    final t = i < ids.length ? l.txnById(ids[i]) : null;
    return Scaffold(
      appBar: AppBar(
        title: Text(t == null ? '자동 기록 확인' : '자동 기록 확인 (${i + 1}/${ids.length})'),
        actions: [
          IconButton(
            tooltip: '닫기',
            icon: const Icon(Icons.close),
            onPressed: () => Navigator.pop(context, skipped.length + ids.length - i),
          ),
        ],
      ),
      body: t == null
          ? const Center(child: Text('확인할 자동 기록이 없어요.'))
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.only(top: 12),
                child: EntryForm(
                  key: ValueKey(t.id),
                  existing: t,
                  hostContext: context,
                  review: ReviewStep(remaining: ids.length - i, onNext: _next),
                ),
              ),
            ),
    );
  }
}
