import 'package:flutter_test/flutter_test.dart';
import 'package:gagyebu/data/store.dart';
import 'package:gagyebu/main.dart';
import 'package:gagyebu/state/ledger.dart';
import 'package:gagyebu/update/updater.dart';
import 'package:material_ui/material_ui.dart';

class FakeUpdatePlatform implements UpdatePlatform {
  String? info = '{"version":"9.9.9","build":200,"sha256":"abc","notes":"새 기능"}';
  bool allowed = true;
  int infoCalls = 0;
  bool openedSettings = false;
  String? downloadedSha;
  int polls = 0;
  bool installed = false;
  String? installError;
  UpdateProgress finish = const UpdateProgress('done', got: 10, total: 10);
  int installs = 0;
  bool openedSecurity = false;

  /// 설치 화면 뒤 결과: 비어 있지 않으면 설치가 막힌 것 (자동 차단 등).
  String blocked = '';

  @override
  Future<String?> fetchInfo() async {
    infoCalls++;
    return info;
  }

  @override
  Future<bool> canInstall() async => allowed;
  @override
  Future<void> openInstallSettings() async => openedSettings = true;
  @override
  Future<void> startDownload(String sha256) async => downloadedSha = sha256;
  @override
  Future<UpdateProgress> progress() async {
    if (installs > 0) return UpdateProgress('done', got: 10, total: 10, installError: blocked);
    return ++polls < 2 ? const UpdateProgress('downloading', got: 5, total: 10) : finish;
  }

  @override
  Future<String?> install() async {
    installed = true;
    installs++;
    return installError;
  }

  @override
  Future<void> openSecuritySettings() async => openedSecurity = true;
}

void main() {
  var today = DateTime(2026, 12, 18, 9);

  tearDown(() => appUpdater = null);

  test('version.json 읽기: 빌드 번호·확인값이 없으면 무시', () {
    final i = UpdateInfo.parse('{"version":"0.7.2","build":150,"sha256":"ab12","notes":"고친 것"}')!;
    expect(i.version, '0.7.2');
    expect(i.build, 150);
    expect(UpdateInfo.parse('{"version":"0.7.2"}'), isNull);
    expect(UpdateInfo.parse('엉망'), isNull);
    expect(UpdateInfo.parse(null), isNull);
  });

  test('빌드 번호가 더 클 때만 새 버전, 앱을 열 때는 하루 한 번만 확인', () async {
    final p = FakeUpdatePlatform();
    final u = AppUpdater(p, MemoryStore(), currentBuild: 150, clock: () => today);
    expect((await u.check(daily: true))!.version, '9.9.9');
    expect(await u.check(daily: true), isNull); // 같은 날 두 번째
    expect(p.infoCalls, 1);
    expect(await u.check(), isNotNull); // 직접 확인은 언제든
    today = today.add(const Duration(days: 1));
    expect(await u.check(daily: true), isNotNull); // 다음 날
    final same = AppUpdater(p, MemoryStore(), currentBuild: 200, clock: () => today);
    expect(await same.check(), isNull);
  });

  test('못 받았으면 오늘 확인한 걸로 치지 않아요', () async {
    final p = FakeUpdatePlatform()..info = null;
    final u = AppUpdater(p, MemoryStore(), currentBuild: 150, clock: () => today);
    expect(await u.check(daily: true), isNull);
    p.info = '{"version":"9.9.9","build":200,"sha256":"abc"}';
    expect(await u.check(daily: true), isNotNull);
  });

  Future<FakeUpdatePlatform> pumpWithUpdater(
    WidgetTester tester, {
    bool allowed = true,
    Duration watch = Duration.zero,
    String blocked = '',
  }) async {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final p = FakeUpdatePlatform()
      ..allowed = allowed
      ..blocked = blocked;
    final store = MemoryStore();
    appUpdater = AppUpdater(p, store, currentBuild: 150, clock: () => today, installWatch: watch);
    final l = Ledger(store, clock: () => today);
    await l.load();
    await tester.pumpWidget(GagyebuApp(ledger: l));
    await tester.pumpAndSettle();
    return p;
  }

  testWidgets('앱을 열면 새 버전을 알려 주고, 업데이트를 누르면 받아서 설치 화면을 띄워요', (tester) async {
    final p = await pumpWithUpdater(tester);
    expect(find.text('새 버전 9.9.9이 있어요'), findsOneWidget);
    expect(find.textContaining('새 기능'), findsOneWidget);
    await tester.tap(find.byKey(const Key('doUpdate')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('새 버전 받는 중'), findsOneWidget);
    expect(p.downloadedSha, 'abc');
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    expect(find.text('새 버전 받는 중'), findsNothing);
    expect(p.installed, isTrue);
  });

  testWidgets('설치 허용이 안 되어 있으면 설정부터 열어요 (받지 않아요)', (tester) async {
    final p = await pumpWithUpdater(tester, allowed: false);
    await tester.tap(find.byKey(const Key('doUpdate')));
    await tester.pumpAndSettle();
    expect(find.text('설치 허용이 한 번 필요해요'), findsOneWidget);
    await tester.tap(find.text('설정 열기'));
    await tester.pumpAndSettle();
    expect(p.openedSettings, isTrue);
    expect(p.downloadedSha, isNull);
  });

  testWidgets('나중에를 누르면 닫히고, 자산 탭의 업데이트 확인으로 다시 볼 수 있어요', (tester) async {
    final p = await pumpWithUpdater(tester);
    await tester.tap(find.text('나중에'));
    await tester.pumpAndSettle();
    expect(find.text('새 버전 9.9.9이 있어요'), findsNothing);
    await tester.tap(find.text('자산'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('openSettings')));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.byKey(const Key('checkUpdate')), 300);
    await tester.tap(find.byKey(const Key('checkUpdate')));
    await tester.pumpAndSettle();
    expect(find.text('새 버전 9.9.9이 있어요'), findsOneWidget);
    expect(p.installed, isFalse);
  });

  testWidgets('설치 문제(서명 다름 등)는 이유를 알려 줘요', (tester) async {
    final p = await pumpWithUpdater(tester);
    p.installError = '서명이 달라서 설치하지 않았어요';
    await tester.tap(find.byKey(const Key('doUpdate')));
    await tester.pump();
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(milliseconds: 350));
    }
    await tester.pumpAndSettle();
    expect(find.text('서명이 달라서 설치하지 않았어요'), findsOneWidget);
  });

  testWidgets('웹앱·테스트처럼 업데이트 도우미가 없으면 버튼도 없어요', (tester) async {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final l = Ledger(MemoryStore(), clock: () => today);
    await l.load();
    await tester.pumpWidget(GagyebuApp(ledger: l));
    await tester.pumpAndSettle();
    await tester.tap(find.text('자산'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('openSettings')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('version')), findsOneWidget);
    expect(find.byKey(const Key('checkUpdate')), findsNothing);
  });

  testWidgets('자동 차단으로 설치가 막히면 보안 설정 열기와 다시 설치를 보여 줘요', (tester) async {
    final p = await pumpWithUpdater(tester, watch: const Duration(seconds: 2), blocked: 'blocked');
    await tester.tap(find.byKey(const Key('doUpdate')));
    await tester.pump();
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 350));
    }
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('installBlocked')), findsOneWidget);
    await tester.tap(find.byKey(const Key('openSecurity')));
    await tester.pump();
    expect(p.openedSecurity, isTrue);
    expect(find.byKey(const Key('installBlocked')), findsOneWidget); // 설정을 열어도 안내는 그대로
    // 자동 차단을 끄고 돌아와서 다시 설치 → 이번엔 설치됨 (앱이 다시 시작돼요)
    p.blocked = '';
    await tester.tap(find.byKey(const Key('reinstall')));
    await tester.pump();
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 600));
    }
    await tester.pumpAndSettle();
    expect(p.installs, 2);
    expect(find.byKey(const Key('installBlocked')), findsNothing);
  });
}
