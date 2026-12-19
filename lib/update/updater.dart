import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../data/store.dart';
import '../version.dart';

/// 새 버전 정보 (Releases 의 version.json).
class UpdateInfo {
  const UpdateInfo({required this.version, required this.build, required this.sha256, this.notes = ''});
  final String version;
  final int build;
  final String sha256;
  final String notes;

  static UpdateInfo? parse(String? json) {
    if (json == null || json.trim().isEmpty) return null;
    try {
      final m = jsonDecode(json) as Map<String, dynamic>;
      final build = (m['build'] as num?)?.toInt() ?? 0;
      final sha = (m['sha256'] as String?) ?? '';
      if (build <= 0 || sha.isEmpty) return null;
      return UpdateInfo(
        version: (m['version'] as String?) ?? '',
        build: build,
        sha256: sha,
        notes: (m['notes'] as String?) ?? '',
      );
    } catch (_) {
      return null;
    }
  }
}

/// 받는 중 상태.
class UpdateProgress {
  const UpdateProgress(this.state, {this.got = 0, this.total = 0, this.error = '', this.installError = ''});
  final String state; // idle | downloading | done | error
  final int got;
  final int total;
  final String error;

  /// 설치 화면까지 갔는데 설치가 끝나지 않았어요 (삼성 자동 차단, 취소 등).
  final String installError;
}

/// Android 쪽 (받기·확인·설치). 테스트에서는 가짜로 바꿔요.
abstract class UpdatePlatform {
  Future<String?> fetchInfo();
  Future<bool> canInstall();
  Future<void> openInstallSettings();
  Future<void> startDownload(String sha256);
  Future<UpdateProgress> progress();

  /// 설치 화면을 띄워요. 문제가 있으면 이유.
  Future<String?> install();

  /// 설정 → 보안 및 개인정보 보호 (삼성 ‘자동 차단’ 끄는 곳).
  Future<void> openSecuritySettings();
}

class ChannelUpdatePlatform implements UpdatePlatform {
  static const _ch = MethodChannel('gagyebu/update');

  @override
  Future<String?> fetchInfo() => _ch.invokeMethod<String>('info');
  @override
  Future<bool> canInstall() async => await _ch.invokeMethod<bool>('canInstall') ?? false;
  @override
  Future<void> openInstallSettings() => _ch.invokeMethod('installSettings');
  @override
  Future<void> startDownload(String sha256) => _ch.invokeMethod('download', {'sha256': sha256});
  @override
  Future<UpdateProgress> progress() async {
    final m = await _ch.invokeMapMethod<String, dynamic>('progress') ?? {};
    return UpdateProgress(
      (m['state'] as String?) ?? 'idle',
      got: (m['got'] as num?)?.toInt() ?? 0,
      total: (m['total'] as num?)?.toInt() ?? 0,
      error: (m['error'] as String?) ?? '',
      installError: (m['installError'] as String?) ?? '',
    );
  }

  @override
  Future<String?> install() => _ch.invokeMethod<String>('install');
  @override
  Future<void> openSecuritySettings() => _ch.invokeMethod('securitySettings');
}

/// 앱 안 업데이트. Android 설치형 앱에서만 만들어요 (웹앱은 열 때마다 새 버전).
class AppUpdater {
  AppUpdater(
    this.platform,
    this.store, {
    int? currentBuild,
    DateTime Function()? clock,
    this.installWatch = const Duration(minutes: 3),
  }) : currentBuild = currentBuild ?? int.tryParse(appBuild) ?? 0,
       clock = clock ?? DateTime.now;
  final UpdatePlatform platform;

  /// 설치 화면을 띄운 뒤 설치가 막혔는지 지켜보는 시간.
  final Duration installWatch;
  final LedgerStore store;
  final int currentBuild;
  final DateTime Function() clock;

  static const _checkedKey = 'update.checkedOn';

  /// 새 버전이 있으면 그 정보. [daily] 면 하루 한 번만 확인해요 (앱을 열 때).
  Future<UpdateInfo?> check({bool daily = false}) async {
    final now = clock();
    final today = '${now.year}-${now.month}-${now.day}';
    if (daily && await store.getSetting(_checkedKey) == today) return null;
    final info = UpdateInfo.parse(await platform.fetchInfo());
    if (info == null) return null; // 못 받았으면 다음에 다시
    await store.setSetting(_checkedKey, today);
    return info.build > currentBuild ? info : null;
  }
}

/// 앱에서 쓰는 업데이트 도우미. Android 설치형 앱일 때만 main 에서 넣어요.
AppUpdater? appUpdater;

/// 앱을 열 때: 하루 한 번 확인해서 새 버전이 있으면 물어봐요.
Future<void> maybeAskUpdate(BuildContext context) async {
  final u = appUpdater;
  if (u == null) return;
  final info = await u.check(daily: true);
  if (info == null || !context.mounted) return;
  await askUpdate(context, u, info);
}

/// 자산 탭의 ‘업데이트 확인’.
Future<void> checkUpdateNow(BuildContext context) async {
  final u = appUpdater;
  if (u == null) return;
  final info = await u.check();
  if (!context.mounted) return;
  if (info == null) {
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('지금이 최신 버전이에요'), persist: false));
    return;
  }
  await askUpdate(context, u, info);
}

Future<void> askUpdate(BuildContext context, AppUpdater u, UpdateInfo info) async {
  final go = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text('새 버전 ${info.version}이 있어요'),
      content: Text(['지금 버전: $appVersionText', if (info.notes.isNotEmpty) '\n${info.notes}'].join('\n')),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('나중에')),
        FilledButton(key: const Key('doUpdate'), onPressed: () => Navigator.pop(c, true), child: const Text('업데이트')),
      ],
    ),
  );
  if (go != true || !context.mounted) return;
  await runUpdate(context, u, info);
}

/// 받기 → 설치 화면. 설치 허용이 안 되어 있으면 설정부터.
Future<void> runUpdate(BuildContext context, AppUpdater u, UpdateInfo info) async {
  final p = u.platform;
  if (!await p.canInstall()) {
    if (!context.mounted) return;
    final open = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('설치 허용이 한 번 필요해요'),
        content: const Text(
          '다음 화면에서 ‘나의 가계부’의 ‘이 출처 허용’(출처를 알 수 없는 앱 설치)을 켜고 돌아와서, '
          '다시 [업데이트]를 눌러 주세요.\n처음 한 번만 하면 돼요.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('취소')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('설정 열기')),
        ],
      ),
    );
    if (open == true) await p.openInstallSettings();
    return;
  }
  if (!context.mounted) return;
  await p.startDownload(info.sha256);
  if (!context.mounted) return;
  final done = await showDialog<UpdateProgress>(
    context: context,
    barrierDismissible: false,
    builder: (c) => _DownloadDialog(p),
  );
  if (!context.mounted || done == null) return;
  if (done.state != 'done') {
    _say(context, done.error.isEmpty ? '받지 못했어요. 잠시 뒤 다시 해 주세요' : done.error);
    return;
  }
  await _installAndWatch(context, u);
}

/// 설치 화면을 띄우고, 설치가 끝나지 않으면 (자동 차단 등) 안내해요.
/// 설치가 되면 앱이 새로 시작돼서 여기로 돌아오지 않아요.
Future<void> _installAndWatch(BuildContext context, AppUpdater u) async {
  final p = u.platform;
  final err = await p.install();
  if (!context.mounted) return;
  if (err != null) {
    _say(context, err);
    return;
  }
  // 설치 화면이 닫힐 때까지 기다려요
  final tries = u.installWatch.inMilliseconds ~/ 500;
  for (var i = 0; i < tries; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 500));
    if (!context.mounted) return;
    final s = await p.progress();
    if (s.installError.isEmpty) continue;
    if (!context.mounted) return;
    final again = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        key: const Key('installBlocked'),
        title: const Text('설치가 끝나지 않았어요'),
        content: const Text(
          '삼성 폰이면 ‘자동 차단’이 설치를 막았을 수 있어요.\n'
          '보안 설정 → 자동 차단을 잠시 끄고 돌아와서 [다시 설치]를 눌러 주세요. '
          '받아 둔 파일로 바로 설치해요.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('닫기')),
          TextButton(
            key: const Key('openSecurity'),
            onPressed: () => p.openSecuritySettings(),
            child: const Text('보안 설정 열기'),
          ),
          FilledButton(
            key: const Key('reinstall'),
            onPressed: () => Navigator.pop(c, true),
            child: const Text('다시 설치'),
          ),
        ],
      ),
    );
    if (again == true && context.mounted) await _installAndWatch(context, u);
    return;
  }
}

void _say(BuildContext context, String msg) =>
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg), persist: false));

class _DownloadDialog extends StatefulWidget {
  const _DownloadDialog(this.p);
  final UpdatePlatform p;

  @override
  State<_DownloadDialog> createState() => _DownloadDialogState();
}

class _DownloadDialogState extends State<_DownloadDialog> {
  Timer? _t;
  UpdateProgress _now = const UpdateProgress('downloading');

  @override
  void initState() {
    super.initState();
    _t = Timer.periodic(const Duration(milliseconds: 300), (_) => _poll());
  }

  Future<void> _poll() async {
    final s = await widget.p.progress();
    if (!mounted) return;
    if (s.state == 'done' || s.state == 'error') {
      _t?.cancel();
      Navigator.pop(context, s);
      return;
    }
    setState(() => _now = s);
  }

  @override
  void dispose() {
    _t?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ratio = _now.total > 0 ? _now.got / _now.total : null;
    String mb(int b) => (b / 1024 / 1024).toStringAsFixed(1);
    return AlertDialog(
      title: const Text('새 버전 받는 중'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LinearProgressIndicator(value: ratio, key: const Key('updateProgress')),
          const SizedBox(height: 8),
          Text(_now.total > 0 ? '${mb(_now.got)} / ${mb(_now.total)}MB' : '연결하는 중…'),
        ],
      ),
    );
  }
}
