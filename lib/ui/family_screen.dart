import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../state/ledger.dart';
import '../sync/sync_service.dart';
import 'format.dart';
import 'push_card.dart';

/// 자산 탭 맨 위에 보이는 가족 공유 상태 카드.
class FamilyCard extends StatelessWidget {
  const FamilyCard({super.key, this.inBox = false});

  /// 설정 화면의 상자 안: 테두리 없이 한 줄로.
  final bool inBox;

  @override
  Widget build(BuildContext context) {
    final s = context.watch<SyncService>();
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    final h = s.household;
    final (icon, title, sub) = switch (s.status) {
      _ when h == null => (Icons.group_add_outlined, '가족과 같이 쓰기', '한 가계부에 가족이 함께 기록해요'),
      SyncStatus.error => (Icons.cloud_off_outlined, h.name, s.lastError ?? '동기화하지 못했어요'),
      SyncStatus.syncing => (Icons.cloud_sync_outlined, h.name, '맞추는 중…'),
      _ => (
        Icons.cloud_done_outlined,
        h.name,
        '${s.memberNames.isEmpty ? h.displayName : s.memberNames.join(', ')}${s.pending > 0 ? ' · 보낼 기록 ${s.pending}건' : ''}',
      ),
    };
    final tile = ListTile(
      key: const Key('familyCard'),
      leading: Icon(icon, color: s.status == SyncStatus.error ? AppColors.expense(context) : AppColors.band(context)),
      title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
      subtitle: Text(sub, style: TextStyle(color: muted)),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const FamilyScreen())),
    );
    if (inBox) return tile;
    return Card(
      margin: const EdgeInsets.fromLTRB(16, 16, 16, 0),
      elevation: 0,
      color: AppColors.soft(context),
      child: tile,
    );
  }
}

class FamilyScreen extends StatefulWidget {
  const FamilyScreen({super.key});

  @override
  State<FamilyScreen> createState() => _FamilyScreenState();
}

class _FamilyScreenState extends State<FamilyScreen> {
  final _email = TextEditingController();
  final _pw = TextEditingController();
  final _name = TextEditingController();
  final _code = TextEditingController();
  final _hhName = TextEditingController(text: '우리 집 가계부');
  bool signUpMode = true;
  bool busy = false;

  @override
  void dispose() {
    for (final c in [_email, _pw, _name, _code, _hhName]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _run(Future<void> Function() f) async {
    setState(() => busy = true);
    try {
      await f();
    } catch (_) {
      // 오류 문구는 SyncService.lastError 로 보여 줘요
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<SyncService>();
    final l = context.watch<Ledger>();
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;

    Widget body;
    if (!s.remote.configured) {
      body = _Explain(
        '이 앱에는 아직 동기화 서버가 연결되지 않았어요.\n'
        'README 의 ‘가족 동기화 서버 만들기’를 따라 Supabase 주소와 키를 넣고 다시 빌드하면 쓸 수 있어요.',
      );
    } else if (s.household != null) {
      final h = s.household!;
      body = ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(h.name, style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          Text('${s.remote.email ?? ''} · ${h.displayName}', style: TextStyle(color: muted)),
          const SizedBox(height: 20),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(color: AppColors.soft(context), borderRadius: BorderRadius.circular(14)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('가족 초대 코드', style: TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(height: 6),
                SelectableText(
                  h.code,
                  key: const Key('inviteCode'),
                  style: const TextStyle(fontSize: 34, fontWeight: FontWeight.w800, letterSpacing: 6),
                ),
                const SizedBox(height: 6),
                Text('가족이 앱에서 ‘초대 코드로 참여’에 이 코드를 넣으면 같은 가계부를 써요.', style: TextStyle(color: muted)),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  children: [
                    OutlinedButton.icon(
                      onPressed: () async {
                        await Clipboard.setData(ClipboardData(text: h.code));
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('초대 코드를 복사했어요.')));
                        }
                      },
                      icon: const Icon(Icons.copy, size: 18),
                      label: const Text('복사'),
                    ),
                    OutlinedButton.icon(
                      onPressed: () =>
                          SharePlus.instance.share(ShareParams(text: '‘나의 가계부’ 앱에서 초대 코드 ${h.code} 를 넣고 같이 써요.')),
                      icon: const Icon(Icons.ios_share, size: 18),
                      label: const Text('보내기'),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          const Text('구성원', style: TextStyle(fontWeight: FontWeight.w600)),
          for (final n in s.memberNames)
            ListTile(contentPadding: EdgeInsets.zero, leading: const Icon(Icons.person_outline), title: Text(n)),
          const PushCard(),
          const Divider(height: 32),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(s.status == SyncStatus.error ? Icons.cloud_off_outlined : Icons.cloud_done_outlined),
            title: Text(switch (s.status) {
              SyncStatus.syncing => '맞추는 중…',
              SyncStatus.error => '동기화하지 못했어요',
              _ => s.lastSync == null ? '아직 맞추지 않았어요' : '마지막 동기화 ${_ago(s.lastSync!)}',
            }),
            subtitle: Text(s.lastError ?? (s.pending > 0 ? '보낼 기록 ${s.pending}건' : '모든 기록이 가족과 같아요')),
            trailing: TextButton(onPressed: busy ? null : () => _run(s.sync), child: const Text('지금 맞추기')),
          ),
          const SizedBox(height: 12),
          TextButton(
            style: TextButton.styleFrom(foregroundColor: AppColors.expense(context)),
            onPressed: () async {
              final ok = await showDialog<bool>(
                context: context,
                builder: (c) => AlertDialog(
                  title: const Text('가족 가계부에서 나갈까요?'),
                  content: const Text('이 폰에는 지금까지의 기록이 남지만, 이후로는 가족과 맞춰지지 않아요.'),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('취소')),
                    FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('나가기')),
                  ],
                ),
              );
              if (ok == true) await _run(s.leave);
            },
            child: const Text('가족 가계부에서 나가기'),
          ),
        ],
      );
    } else if (!s.remote.signedIn) {
      body = ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text('가족이 각자 폰에서 적어도 한 가계부에 모여요.\n먼저 계정을 만들거나 로그인해 주세요.', style: TextStyle(color: muted, height: 1.5)),
          const SizedBox(height: 16),
          SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: true, label: Text('처음이에요')),
              ButtonSegment(value: false, label: Text('로그인')),
            ],
            selected: {signUpMode},
            showSelectedIcon: false,
            onSelectionChanged: (v) => setState(() => signUpMode = v.first),
          ),
          const SizedBox(height: 16),
          TextField(
            key: const Key('email'),
            controller: _email,
            keyboardType: TextInputType.emailAddress,
            autofillHints: const [AutofillHints.email],
            decoration: const InputDecoration(labelText: '이메일'),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('password'),
            controller: _pw,
            obscureText: true,
            autofillHints: const [AutofillHints.password],
            decoration: const InputDecoration(labelText: '비밀번호', helperText: '6자 이상'),
          ),
          if (s.lastError != null) Padding(padding: const EdgeInsets.only(top: 12), child: _Error(s.lastError!)),
          const SizedBox(height: 16),
          FilledButton(
            key: const Key('authSubmit'),
            onPressed: busy
                ? null
                : () => _run(() => signUpMode ? s.signUp(_email.text, _pw.text) : s.signIn(_email.text, _pw.text)),
            child: Text(signUpMode ? '계정 만들기' : '로그인'),
          ),
        ],
      );
    } else {
      body = ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text('${s.remote.email} 로 로그인했어요.', style: TextStyle(color: muted)),
          const SizedBox(height: 16),
          TextField(
            key: const Key('displayName'),
            controller: _name,
            maxLength: 10,
            decoration: const InputDecoration(labelText: '내 이름', hintText: '예: 아빠, 지민', helperText: '내역에 누가 적었는지로 보여요'),
          ),
          if (s.lastError != null) _Error(s.lastError!),
          const SizedBox(height: 16),
          _Section(
            title: '새 가족 가계부 만들기',
            body: l.hasSample ? '예시 데이터는 지우고 빈 가계부로 시작해요.' : '이 폰에 있는 기록을 그대로 올려요.',
            children: [
              TextField(
                controller: _hhName,
                decoration: const InputDecoration(labelText: '가계부 이름'),
              ),
              const SizedBox(height: 12),
              FilledButton(
                key: const Key('createHousehold'),
                onPressed: busy ? null : () => _named(() => s.createHousehold(_hhName.text, _name.text.trim())),
                child: const Text('만들기'),
              ),
            ],
          ),
          const SizedBox(height: 16),
          _Section(
            title: '초대 코드로 참여',
            body: '가족 가계부로 바뀌어요. 이 폰에 있던 기록은 지워져요.',
            children: [
              TextField(
                key: const Key('code'),
                controller: _code,
                textCapitalization: TextCapitalization.characters,
                decoration: const InputDecoration(labelText: '초대 코드 6자리'),
              ),
              const SizedBox(height: 12),
              FilledButton.tonal(
                key: const Key('joinHousehold'),
                onPressed: busy ? null : () => _named(() => s.joinHousehold(_code.text, _name.text.trim())),
                child: const Text('참여하기'),
              ),
            ],
          ),
          const SizedBox(height: 16),
          TextButton(
            onPressed: busy ? null : () => _run(s.remote.signOut).then((_) => setState(() {})),
            child: const Text('로그아웃'),
          ),
        ],
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('가족과 같이 쓰기'),
        bottom: busy
            ? const PreferredSize(preferredSize: Size.fromHeight(2), child: LinearProgressIndicator(minHeight: 2))
            : null,
      ),
      body: body,
    );
  }

  Future<void> _named(Future<void> Function() f) async {
    if (_name.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('내 이름을 먼저 적어 주세요.')));
      return;
    }
    await _run(f);
  }

  static String _ago(DateTime t) {
    final d = DateTime.now().difference(t);
    if (d.inMinutes < 1) return '방금';
    if (d.inHours < 1) return '${d.inMinutes}분 전';
    if (d.inDays < 1) return '${d.inHours}시간 전';
    return '${t.month}/${t.day}';
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.body, required this.children});
  final String title, body;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      border: Border.all(color: Theme.of(context).dividerTheme.color ?? Colors.grey),
      borderRadius: BorderRadius.circular(14),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
        const SizedBox(height: 4),
        Text(body, style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
        const SizedBox(height: 12),
        ...children,
      ],
    ),
  );
}

class _Error extends StatelessWidget {
  const _Error(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Text(text, style: TextStyle(color: AppColors.expense(context)));
}

class _Explain extends StatelessWidget {
  const _Explain(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(24),
    child: Text(text, style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant, height: 1.6)),
  );
}
