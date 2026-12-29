import 'package:material_ui/material_ui.dart';

import 'screens/connect_screen.dart';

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
  bool _isVietnamese = true;
  bool _isDark = false;

  static const _brandBlue = Color(0xFF1B5FE6);

  ThemeData _buildTheme(Brightness brightness) {
    final isDark = brightness == Brightness.dark;
    final scheme = ColorScheme.fromSeed(
      seedColor: _brandBlue,
      brightness: brightness,
      primary: isDark ? const Color(0xFF4F8BFF) : _brandBlue,
      surface: isDark ? const Color(0xFF181A1F) : const Color(0xFFFFFFFF),
    );
    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: isDark ? const Color(0xFF101113) : const Color(0xFFF5F5F2),
      appBarTheme: AppBarTheme(
        backgroundColor: isDark ? const Color(0xFF181A1F) : const Color(0xFFFFFFFF),
        surfaceTintColor: Colors.transparent,
        elevation: 0,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'LanBeam',
      debugShowCheckedModeBanner: false,
      themeMode: _isDark ? ThemeMode.dark : ThemeMode.light,
      theme: _buildTheme(Brightness.light),
      darkTheme: _buildTheme(Brightness.dark),
      home: ConnectScreen(
        isVietnamese: _isVietnamese,
        onToggleLanguage: () => setState(() => _isVietnamese = !_isVietnamese),
        isDark: _isDark,
        onToggleTheme: () => setState(() => _isDark = !_isDark),
      ),
    );
  }
}
