import 'package:material_ui/material_ui.dart';

import 'screens/connect_screen.dart';
import 'state/app_settings.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const LanBeamMobileApp());
}

class LanBeamMobileApp extends StatefulWidget {
  const LanBeamMobileApp({super.key});

  @override
  State<LanBeamMobileApp> createState() => _LanBeamMobileAppState();
}

class _LanBeamMobileAppState extends State<LanBeamMobileApp> {
  static const _brandBlue = Color(0xFF2155CD);
  static const _brandBlueDark = Color(0xFF5B8DEF);
  final AppSettings _settings = AppSettings();

  @override
  void initState() {
    super.initState();
    _settings.load();
  }

  @override
  void dispose() {
    _settings.dispose();
    super.dispose();
  }

  ThemeData _buildTheme(Brightness brightness) {
    final isDark = brightness == Brightness.dark;
    final surfaceColor = isDark ? const Color(0xFF191B20) : const Color(0xFFFFFFFF);
    final scaffoldBg = isDark ? const Color(0xFF111215) : const Color(0xFFF6F6F3);
    final outlineColor = isDark ? const Color(0xFF2A2D36) : const Color(0xFFE4E4DD);
    final subtleColor = isDark ? const Color(0xFF22252C) : const Color(0xFFEFEFEB);

    final scheme = ColorScheme.fromSeed(
      seedColor: _brandBlue,
      brightness: brightness,
      primary: isDark ? _brandBlueDark : _brandBlue,
      onPrimary: isDark ? const Color(0xFF0B1426) : Colors.white,
      primaryContainer: isDark ? const Color(0xFF1E2B45) : const Color(0xFFEBF1FC),
      onPrimaryContainer: isDark ? const Color(0xFFD6E4FF) : const Color(0xFF173D99),
      surface: surfaceColor,
      surfaceContainerHighest: subtleColor,
      outlineVariant: outlineColor,
      error: isDark ? const Color(0xFFE05252) : const Color(0xFFC92A2A),
    );

    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: scaffoldBg,
      appBarTheme: AppBarTheme(
        backgroundColor: surfaceColor,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        shape: Border(bottom: BorderSide(color: outlineColor, width: 1)),
      ),
      cardTheme: CardThemeData(
        color: surfaceColor,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: surfaceColor,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: surfaceColor,
        surfaceTintColor: Colors.transparent,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: surfaceColor,
        surfaceTintColor: Colors.transparent,
        indicatorColor: scheme.primaryContainer,
      ),
      dividerTheme: DividerThemeData(color: outlineColor, thickness: 1, space: 1),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _settings,
      builder: (context, _) {
        return MaterialApp(
          title: 'LanBeam',
          debugShowCheckedModeBanner: false,
          themeMode: _settings.isDark ? ThemeMode.dark : ThemeMode.light,
          theme: _buildTheme(Brightness.light),
          darkTheme: _buildTheme(Brightness.dark),
          home: ConnectScreen(settings: _settings),
        );
      },
    );
  }
}
