import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:cupertino_ui/cupertino_ui.dart' show GlobalCupertinoLocalizations;
import 'package:flutter_localizations/flutter_localizations.dart' show GlobalWidgetsLocalizations;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'data/sqlite_store.dart';
import 'data/store.dart';
import 'state/ledger.dart';
import 'ui/format.dart';
import 'ui/home.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  // 휴대폰에서는 SQLite 에 저장. 웹(미리보기)에서는 메모리에만 둬요.
  final LedgerStore store = kIsWeb ? MemoryStore() : SqliteStore();
  runApp(GagyebuApp(ledger: Ledger(store)..load()));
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
  const GagyebuApp({super.key, required this.ledger});
  final Ledger ledger;

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider.value(
      value: ledger,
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
