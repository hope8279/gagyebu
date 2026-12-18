import 'package:flutter/foundation.dart' show kIsWeb;

import 'update/updater.dart';

import 'package:cupertino_ui/cupertino_ui.dart' show GlobalCupertinoLocalizations;
import 'package:flutter_localizations/flutter_localizations.dart' show GlobalWidgetsLocalizations;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'dart:ui' show DartPluginRegistrant;

import 'capture/android_capture.dart';
import 'capture/background.dart';
import 'capture/capture.dart';
import 'capture/perf_alerts.dart';
import 'data/prefs_store.dart';
import 'data/sqlite_store.dart';
import 'data/store.dart';
import 'state/ledger.dart';
import 'sync/remote.dart';
import 'sync/supabase_remote.dart';
import 'sync/sync_service.dart';
import 'ui/format.dart';
import 'ui/home.dart';

/// Android: 앱이 꺼져 있을 때 결제 알림이 오면 화면 없이 이것만 실행돼요 (PaymentListener → BackgroundRunner).
@pragma('vm:entry-point')
Future<void> captureMain() async {
  WidgetsFlutterBinding.ensureInitialized();
  DartPluginRegistrant.ensureInitialized();
  await BackgroundCapture().start();
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // 휴대폰 앱은 SQLite, 웹 앱(아이폰 홈 화면 앱)은 브라우저 저장공간에 저장해요.
  final LedgerStore store = kIsWeb ? PrefsStore() : SqliteStore();
  final ledger = Ledger(store);
  SyncRemote remote;
  try {
    remote = await createRemote();
  } catch (_) {
    remote = NoRemote();
  }
  final sync = SyncService(remote, ledger);
  final capture = AndroidCapture(Capturer(ledger));
  // Android 설치형 앱: 앱 안 업데이트 (Releases 에서 새 버전 받기)
  if (capture.supported) appUpdater = AppUpdater(ChannelUpdatePlatform(), store);
  runApp(GagyebuApp(ledger: ledger, sync: sync, capture: capture));

  await ledger.load(runRecurringNow: false);
  await sync.init(); // 가족 가계부면 연결부터
  await ledger.runRecurring(); // 그다음 반복 거래 (가족 폰과 겹치지 않게)
  ledger.refresh();
  // 백그라운드에서 기록이 끝나면 화면 쪽도 다시 읽어요
  capture.onReload = () async {
    await ledger.reloadFromStore();
    await sync.reloadOutbox();
  };
  // 카드 실적: 가족과 맞춘 다음 확인해서, 새로 알릴 게 있으면 이 폰과 가족에게 알려요 (Android 앱만)
  Future<void> perfCheck() async {
    if (!capture.supported) return;
    await sync.sync();
    final n = await runPerfCheck(ledger, local: capture.notifyLocal);
    if (n > 0) await sync.flushNotifications();
  }

  capture.afterDrain = perfCheck;
  await capture.init(); // Android: 아직 처리 안 된 결제 알림이 있으면 처리
  await perfCheck();
  // 앱으로 돌아올 때마다: 결제 알림 처리 → 가족과 맞추기 → 카드 실적
  AppLifecycleListener(onResume: () => capture.refresh().then((_) => perfCheck()).then((_) => sync.sync()));
}

ThemeData buildTheme(Brightness b) {
  final scheme = ColorScheme.fromSeed(seedColor: AppColors.green, brightness: b);
  final dark = b == Brightness.dark;
  return ThemeData(
    colorScheme: scheme.copyWith(
      surface: dark ? const Color(0xFF0C120F) : Colors.white,
      primary: dark ? const Color(0xFF3DDC97) : AppColors.green,
    ),
    scaffoldBackgroundColor: dark ? const Color(0xFF0C120F) : Colors.white,
    dividerTheme: DividerThemeData(color: dark ? const Color(0xFF212925) : const Color(0xFFE7E9EB), space: 1),
    inputDecorationTheme: const InputDecorationTheme(border: OutlineInputBorder()),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: dark ? const Color(0xFF0C120F) : Colors.white,
      indicatorColor: AppColors.green.withValues(alpha: .16),
    ),
  );
}

class GagyebuApp extends StatelessWidget {
  GagyebuApp({super.key, required this.ledger, SyncService? sync, AndroidCapture? capture})
    : sync = sync ?? SyncService(NoRemote(), ledger),
      capture = capture ?? AndroidCapture(Capturer(ledger), supported: false);
  final Ledger ledger;
  final SyncService sync;
  final AndroidCapture capture;

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: ledger),
        ChangeNotifierProvider.value(value: sync),
        ChangeNotifierProvider.value(value: capture),
      ],
      child: MaterialApp(
        title: '나의 가계부',
        debugShowCheckedModeBanner: false,
        theme: buildTheme(Brightness.light),
        darkTheme: buildTheme(Brightness.dark),
        locale: const Locale('ko', 'KR'),
        supportedLocales: const [Locale('ko', 'KR')],
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        home: const HomeScreen(),
      ),
    );
  }
}
