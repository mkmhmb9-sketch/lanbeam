import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
  static const _prefLang = 'lanbeam_pref_vi';
  static const _prefDark = 'lanbeam_pref_dark';
  static const _brandBlue = Color(0xFF1B5FE6);

  bool _isVietnamese = true;
  bool _isDark = false;

  @override
  void initState() {
    super.initState();
    _loadPrefs();
  }

  Future<void> _loadPrefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!mounted) return;
      setState(() {
        _isVietnamese = prefs.getBool(_prefLang) ?? true;
        _isDark = prefs.getBool(_prefDark) ?? false;
      });
    } catch (_) {}
  }

  Future<void> _toggleLanguage() async {
    final next = !_isVietnamese;
    setState(() => _isVietnamese = next);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_prefLang, next);
    } catch (_) {}
  }

  Future<void> _toggleTheme() async {
    final next = !_isDark;
    setState(() => _isDark = next);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_prefDark, next);
    } catch (_) {}
  }

  ThemeData _buildTheme(Brightness brightness) {
    final isDark = brightness == Brightness.dark;
    final scheme = ColorScheme.fromSeed(
      seedColor: _brandBlue,
      brightness: brightness,
      primary: isDark ? const Color(0xFF4F8BFF) : _brandBlue,
      surface: isDark ? const Color(0xFF181A1F) : const Color(0xFFFFFFFF),
      outlineVariant: isDark ? const Color(0xFF2B2F39) : const Color(0xFFE3E3DC),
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
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: isDark ? const Color(0xFF181A1F) : const Color(0xFFFFFFFF),
        surfaceTintColor: Colors.transparent,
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
        onToggleLanguage: _toggleLanguage,
        isDark: _isDark,
        onToggleTheme: _toggleTheme,
      ),
    );
  }
}
