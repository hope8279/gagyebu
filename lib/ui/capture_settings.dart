import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../capture/android_capture.dart';
import '../capture/filters.dart';
import '../state/ledger.dart';

/// 자산 탭 → 결제 알림 자동 인식 → 알림 설정.
Future<void> openCaptureSettings(BuildContext context) {
  final ledger = context.read<Ledger>();
  final capture = context.read<AndroidCapture>();
  return Navigator.of(context)
      .push(
        MaterialPageRoute(
          builder: (_) => MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: ledger),
              ChangeNotifierProvider.value(value: capture),
            ],
            child: const CaptureSettingsScreen(),
          ),
        ),
      )
      .then((_) => capture.refreshMissed());
}

class CaptureSettingsScreen extends StatelessWidget {
  const CaptureSettingsScreen({super.key});

  @override
  Widget build(BuildContext context) => DefaultTabController(
    length: 3,
    child: Scaffold(
      appBar: AppBar(
        title: const Text('알림 설정'),
        bottom: const TabBar(
          tabs: [
            Tab(text: '금융 앱 알림'),
            Tab(text: '제외 발신자'),
            Tab(text: '제외 문구'),
          ],
        ),
      ),
      body: const TabBarView(children: [_AppsTab(), _BlockTab(phrases: false), _BlockTab(phrases: true)]),
    ),
  );
}

// ───────────────────────── 금융 앱 알림

class _AppsTab extends StatefulWidget {
  const _AppsTab();

  @override
  State<_AppsTab> createState() => _AppsTabState();
}

class _AppsTabState extends State<_AppsTab> {
  List<CaptureApp>? _apps;

  AndroidCapture get _c => context.read<AndroidCapture>();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    List<CaptureApp> apps;
    try {
      apps = await _c.apps();
    } catch (_) {
      apps = [];
    }
    if (mounted) setState(() => _apps = apps);
  }

  Future<void> _toggle(CaptureApp a, bool on) async {
    setState(() {
      a.enabled = on;
      a.missed = 0;
    });
    await _c.setApp(a.pkg, on);
  }

  /// 이 앱은 앞으로 놓친 알림을 세지 않아요.
  Future<void> _ignore(CaptureApp a) async {
    setState(() => a.missed = 0);
    await _c.ignoreMissed(a.pkg);
  }

  Future<void> _clearMissed() async {
    setState(() {
      for (final a in _apps ?? <CaptureApp>[]) {
        a.missed = 0;
      }
    });
    await _c.clearMissed();
  }

  Future<void> _add() async {
    List<CaptureApp> all;
    try {
      all = await _c.apps(all: true);
    } catch (_) {
      all = [];
    }
    final shown = {for (final a in _apps ?? <CaptureApp>[]) a.pkg};
    final rest = all.where((a) => !shown.contains(a.pkg)).toList();
    if (!mounted) return;
    final picked = await showModalBottomSheet<CaptureApp>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => SizedBox(
        height: MediaQuery.of(ctx).size.height * 0.75,
        child: Column(
          children: [
            const Padding(
              padding: EdgeInsets.only(bottom: 8),
              child: Text('알림을 볼 앱 추가', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
            ),
            Expanded(
              child: rest.isEmpty
                  ? const Center(child: Text('추가할 앱이 없어요.'))
                  : ListView(
                      children: [
                        for (final a in rest)
                          ListTile(
                            key: Key('pick-${a.pkg}'),
                            leading: _AppIcon(a),
                            title: Text(a.label),
                            onTap: () => Navigator.pop(ctx, a),
                          ),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
    if (picked == null) return;
    await _c.setApp(picked.pkg, true);
    picked.enabled = true;
    setState(() => _apps = [...?_apps, picked]);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.watch<AndroidCapture>();
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    final apps = _apps;
    return Scaffold(
      floatingActionButton: FloatingActionButton(
        key: const Key('addApp'),
        tooltip: '앱 추가',
        onPressed: _add,
        child: const Icon(Icons.add),
      ),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 96),
        children: [
          ListTile(
            leading: Icon(
              c.enabled ? Icons.notifications_active_outlined : Icons.notifications_off_outlined,
              color: c.enabled ? Colors.green : muted,
            ),
            title: const Text('알림 접근 권한'),
            subtitle: Text(c.enabled ? '허용됨' : '꺼져 있어요. 눌러서 허용해 주세요.'),
            trailing: const Icon(Icons.chevron_right),
            onTap: c.openSettings,
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Text(
              '켜 둔 앱의 알림만 읽어요. 나머지 앱의 알림은 내용을 보지 않고 버려요. 카드 결제 문자를 받으려면 문자 앱을 켜 두세요.',
              style: TextStyle(color: muted, fontSize: 14, height: 1.5),
            ),
          ),
          if (apps == null)
            const Padding(
              padding: EdgeInsets.all(32),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (apps.isEmpty)
            const Padding(
              padding: EdgeInsets.all(32),
              child: Center(child: Text('금융 앱을 찾지 못했어요. + 로 추가해 주세요.')),
            )
          else ...[
            if (apps.any((a) => !a.enabled && a.missed > 0))
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 8, 0),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '꺼진 앱에서 결제처럼 보이는 알림이 왔어요. 카드 앱이면 켜고, 아니면 무시해 주세요.',
                        style: TextStyle(color: muted, fontSize: 13),
                      ),
                    ),
                    TextButton(key: const Key('clearMissed'), onPressed: _clearMissed, child: const Text('모두 확인')),
                  ],
                ),
              ),
            for (final a in apps)
              SwitchListTile(
                key: Key('app-${a.pkg}'),
                secondary: _AppIcon(a),
                title: Text(a.label),
                subtitle: !a.enabled && a.missed > 0
                    ? Row(
                        children: [
                          Flexible(
                            child: Text(
                              '결제처럼 보이는 알림 ${a.missed}건',
                              style: TextStyle(color: Theme.of(context).colorScheme.error),
                            ),
                          ),
                          TextButton(
                            key: Key('ignore-${a.pkg}'),
                            style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                            onPressed: () => _ignore(a),
                            child: const Text('무시'),
                          ),
                        ],
                      )
                    : a.kind == 'sms'
                    ? const Text('문자')
                    : null,
                value: a.enabled,
                onChanged: (v) => _toggle(a, v),
              ),
          ],
        ],
      ),
    );
  }
}

class _AppIcon extends StatelessWidget {
  const _AppIcon(this.app);
  final CaptureApp app;

  @override
  Widget build(BuildContext context) {
    final icon = app.icon;
    if (icon != null && icon.isNotEmpty) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: Image.memory(icon, width: 36, height: 36, gaplessPlayback: true),
      );
    }
    return CircleAvatar(radius: 18, child: Text(app.label.isEmpty ? '?' : app.label.substring(0, 1)));
  }
}

// ───────────────────────── 제외 발신자 / 제외 문구

class _BlockTab extends StatefulWidget {
  const _BlockTab({required this.phrases});
  final bool phrases;

  @override
  State<_BlockTab> createState() => _BlockTabState();
}

class _BlockTabState extends State<_BlockTab> {
  CaptureFilters? _f;

  @override
  void initState() {
    super.initState();
    CaptureFilters.load(context.read<Ledger>().store).then((f) {
      if (mounted) setState(() => _f = f);
    });
  }

  List<String> get _list => widget.phrases ? _f!.phrases : _f!.senders;

  Future<void> _edit([int? index]) async {
    final store = context.read<Ledger>().store;
    final v = await _askText(
      context,
      title: widget.phrases ? '제외 문구' : '제외 발신자',
      hint: widget.phrases ? '예: 결제예정금액, 카드대금;납부' : '예: 1588-0000, 보험사 이름, 앱 이름',
      initial: index == null ? '' : _list[index],
    );
    if (v == null || v.isEmpty) return;
    setState(() {
      if (index == null) {
        if (!_list.contains(v)) _list.add(v);
      } else {
        _list[index] = v;
      }
    });
    await _f!.save(store);
  }

  Future<void> _remove(int i) async {
    setState(() => _list.removeAt(i));
    await _f!.save(context.read<Ledger>().store);
  }

  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    if (_f == null) return const Center(child: CircularProgressIndicator());
    final list = _list;
    return Scaffold(
      floatingActionButton: FloatingActionButton(
        key: Key(widget.phrases ? 'addPhrase' : 'addSender'),
        tooltip: '추가',
        onPressed: _edit,
        child: const Icon(Icons.add),
      ),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 96),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Text(
              widget.phrases
                  ? '이 문구가 들어간 알림은 기록하지 않아요. 띄어쓰기는 무시해요.\n‘;’로 이으면 모든 문구가 다 들어 있을 때만 제외해요. 예: 카드대금;납부'
                  : '이 번호나 이름이 보낸 알림은 기록하지 않아요.\n숫자만 적으면 번호가 똑같을 때만, 글자는 보낸 사람이나 앱 이름에 들어 있으면 제외해요.',
              style: TextStyle(color: muted, fontSize: 14, height: 1.5),
            ),
          ),
          if (list.isEmpty)
            const Padding(
              padding: EdgeInsets.all(32),
              child: Center(child: Text('아직 없어요. + 로 추가해 주세요.')),
            )
          else
            for (var i = 0; i < list.length; i++)
              ListTile(
                key: Key('block-${list[i]}'),
                title: Text(list[i]),
                onTap: () => _edit(i),
                trailing: IconButton(tooltip: '삭제', icon: const Icon(Icons.close), onPressed: () => _remove(i)),
              ),
        ],
      ),
    );
  }
}

Future<String?> _askText(BuildContext context, {required String title, required String hint, String initial = ''}) {
  final c = TextEditingController(text: initial);
  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: TextField(
        key: const Key('blockInput'),
        controller: c,
        autofocus: true,
        decoration: InputDecoration(hintText: hint),
        onSubmitted: (v) => Navigator.pop(ctx, v.trim()),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('취소')),
        FilledButton(onPressed: () => Navigator.pop(ctx, c.text.trim()), child: const Text('저장')),
      ],
    ),
  );
}

// ───────────────────────── ‘이런 알림 기록 안 하기’

/// 받은 결제 알림을 보고 제외 규칙을 바로 추가해요.
/// 돌려주는 값: 저장했으면 ‘이 내역도 삭제’ 선택 여부, 취소면 null.
Future<bool?> showBlockDialog(BuildContext context, String raw, {bool canDelete = true}) async {
  final store = context.read<Ledger>().store;
  final lines = raw.split('\n').map((s) => s.trim()).where((s) => s.isNotEmpty).toList();
  final sender = TextEditingController(text: lines.length > 1 ? lines.first : '');
  final phrase = TextEditingController();
  var delete = canDelete;
  final r = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) => AlertDialog(
        title: const Text('이런 알림 기록 안 하기'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('둘 중 하나만 적어도 돼요. 설정은 이 폰에만 저장돼요.'),
              const SizedBox(height: 12),
              TextField(
                key: const Key('blockSender'),
                controller: sender,
                decoration: const InputDecoration(labelText: '보낸 사람 (번호·이름·앱)'),
              ),
              const SizedBox(height: 8),
              TextField(
                key: const Key('blockPhrase'),
                controller: phrase,
                decoration: const InputDecoration(labelText: '들어 있는 문구', hintText: '예: 결제예정, 카드대금;납부'),
              ),
              if (canDelete)
                CheckboxListTile(
                  key: const Key('blockDelete'),
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  value: delete,
                  onChanged: (v) => set(() => delete = v ?? false),
                  title: const Text('이 내역도 삭제'),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('취소')),
          FilledButton(key: const Key('blockSave'), onPressed: () => Navigator.pop(ctx, true), child: const Text('저장')),
        ],
      ),
    ),
  );
  if (r != true) return null;
  final s = sender.text.trim();
  final p = phrase.text.trim();
  if (s.isEmpty && p.isEmpty) return null;
  final f = await CaptureFilters.load(store);
  if (s.isNotEmpty && !f.senders.contains(s)) f.senders.add(s);
  if (p.isNotEmpty && !f.phrases.contains(p)) f.phrases.add(p);
  await f.save(store);
  return delete;
}
