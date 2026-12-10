import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../push/vapid.dart';
import '../push/web_push.dart';
import '../sync/sync_service.dart';
import 'format.dart';

/// 가족 가계부 화면: 웹앱(아이폰)에서 ‘결제 알림 받기’.
/// 가족 폰이 결제를 자동으로 기록하면 ‘아빠 결제 · 동네김밥 8,000원’처럼 알림이 와요.
class PushCard extends StatefulWidget {
  const PushCard({super.key, this.web = kIsWeb});

  /// 테스트에서 웹처럼 보이게.
  final bool web;

  @override
  State<PushCard> createState() => _PushCardState();
}

class _PushCardState extends State<PushCard> {
  PushState? _state;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (widget.web) pushState().then((s) => mounted ? setState(() => _state = s) : null);
  }

  Future<void> _on() async {
    final s = context.read<SyncService>();
    setState(() {
      _busy = true;
      _error = null;
    });
    // 권한 묻기는 누른 그 순간에 시작해야 해요 (iOS)
    final (sub, err) = await pushSubscribe(vapidPublicKey);
    if (sub != null) {
      try {
        await s.remote.savePushSub(s.household!.id, sub.endpoint, sub.p256dh, sub.auth);
      } catch (e) {
        _error = '서버에 등록하지 못했어요. 잠시 뒤 다시 해 주세요.';
      }
    } else {
      _error = err;
    }
    final st = await pushState();
    if (mounted) {
      setState(() {
        _state = _error == null ? st : (st == PushState.denied ? st : PushState.off);
        _busy = false;
      });
    }
  }

  Future<void> _off() async {
    final s = context.read<SyncService>();
    setState(() => _busy = true);
    final ep = await pushUnsubscribe();
    if (ep != null) {
      try {
        await s.remote.removePushSub(ep);
      } catch (_) {}
    }
    final st = await pushState();
    if (mounted) {
      setState(() {
        _state = st;
        _busy = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final st = _state;
    if (!widget.web || st == null || st == PushState.unsupported) return const SizedBox.shrink();
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    final on = st == PushState.on;
    final (String sub, Widget? action) = switch (st) {
      PushState.needsHomeScreen => ('사파리 아래 공유 버튼 → ‘홈 화면에 추가’ 한 앱에서 켤 수 있어요.', null),
      PushState.denied => ('알림이 꺼져 있어요. 아이폰 설정 → 알림 → 가계부에서 허용해 주세요.', null),
      PushState.on => (
        '가족 폰이 결제를 자동으로 기록하면 ‘어디서 얼마’를 알려 줘요.',
        TextButton(key: const Key('pushOff'), onPressed: _busy ? null : _off, child: const Text('끄기')),
      ),
      _ => (
        '가족 폰이 결제를 자동으로 기록하면 ‘어디서 얼마’를 알려 줘요.',
        FilledButton(key: const Key('pushOn'), onPressed: _busy ? null : _on, child: const Text('켜기')),
      ),
    };
    return Container(
      key: const Key('pushCard'),
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
      decoration: BoxDecoration(color: AppColors.soft(context), borderRadius: BorderRadius.circular(14)),
      child: Row(
        children: [
          Icon(
            on ? Icons.notifications_active_outlined : Icons.notifications_none,
            color: on ? AppColors.band(context) : muted,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(on ? '결제 알림 받는 중' : '결제 알림 받기', style: const TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(height: 2),
                Text(_error ?? sub, style: TextStyle(color: _error != null ? AppColors.expense(context) : muted)),
              ],
            ),
          ),
          ?action,
        ],
      ),
    );
  }
}
