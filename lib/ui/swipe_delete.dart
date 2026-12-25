import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../state/ledger.dart';
import 'format.dart';

/// 왼쪽으로 줄 너비의 70% 이상 밀고 놓으면 빨갛게 바뀌고, 3초 뒤 지워져요. 그 전에 [취소] 하면 원래대로.
/// 빠르게 튕기는 동작은 거리로 치지 않아요 (스크롤하다 스쳐서 지워지지 않게).
class SwipeToDelete extends StatefulWidget {
  const SwipeToDelete({super.key, required this.id, required this.child});
  final String id;
  final Widget child;

  static const threshold = 0.7;

  @override
  State<SwipeToDelete> createState() => _SwipeToDeleteState();
}

class _SwipeToDeleteState extends State<SwipeToDelete> with SingleTickerProviderStateMixin {
  /// 왼쪽으로 민 정도 (0 = 그대로, 1 = 줄 전체).
  late final _pull = AnimationController(vsync: this, duration: const Duration(milliseconds: 200));

  bool get _enough => _pull.value >= SwipeToDelete.threshold;

  @override
  void dispose() {
    _pull.dispose();
    super.dispose();
  }

  void _update(DragUpdateDetails d) {
    final before = _enough;
    _pull.value -= (d.primaryDelta ?? 0) / context.size!.width;
    if (_enough && !before) HapticFeedback.selectionClick();
  }

  void _end() {
    if (_enough) {
      context.read<Ledger>().scheduleDelete(widget.id);
      _pull.value = 0;
    } else {
      _pull.animateBack(0, curve: Curves.easeOut);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.watch<Ledger>();
    final red = AppColors.expense(context);
    if (l.isDeleting(widget.id)) {
      return Stack(
        children: [
          // 줄 높이가 그대로이게 자리만 차지해요
          Visibility(
            visible: false,
            maintainSize: true,
            maintainAnimation: true,
            maintainState: true,
            child: widget.child,
          ),
          Positioned.fill(
            child: Material(
              key: Key('deleting-${widget.id}'),
              color: red,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  const Text(
                    '3초 뒤 삭제돼요',
                    style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w700),
                  ),
                  Positioned(
                    top: 0,
                    bottom: 0,
                    right: 0,
                    child: InkWell(
                      key: Key('undelete-${widget.id}'),
                      onTap: () => l.cancelDelete(widget.id),
                      child: const SizedBox(
                        width: 84,
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(Icons.undo, color: Colors.white, size: 22),
                            Text('취소', style: TextStyle(color: Colors.white, fontSize: 13)),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      );
    }
    return GestureDetector(
      onHorizontalDragUpdate: _update,
      onHorizontalDragEnd: (_) => _end(),
      onHorizontalDragCancel: () => _pull.animateBack(0),
      child: AnimatedBuilder(
        animation: _pull,
        child: widget.child,
        builder: (context, child) => Stack(
          children: [
            if (_pull.value > 0)
              Positioned.fill(
                child: Container(
                  color: _enough ? red : Theme.of(context).colorScheme.outline,
                  alignment: Alignment.centerRight,
                  padding: const EdgeInsets.only(right: 24),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (_enough) const Text('놓으면 삭제  ', style: TextStyle(color: Colors.white, fontSize: 15)),
                      const Icon(Icons.delete_outline, color: Colors.white),
                    ],
                  ),
                ),
              ),
            FractionalTranslation(
              translation: Offset(-_pull.value, 0),
              child: _pull.value > 0
                  ? Material(color: Theme.of(context).scaffoldBackgroundColor, child: child)
                  : Material(type: MaterialType.transparency, child: child),
            ),
          ],
        ),
      ),
    );
  }
}
