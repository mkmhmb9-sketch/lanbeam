import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Reactive app-wide theme & language settings persisted in SharedPreferences.
class AppSettings extends ChangeNotifier {
  static const _prefLang = 'lanbeam_pref_vi';
  static const _prefDark = 'lanbeam_pref_dark';

  bool _isVietnamese = true;
  bool _isDark = false;

  bool get isVietnamese => _isVietnamese;
  bool get isDark => _isDark;

  Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _isVietnamese = prefs.getBool(_prefLang) ?? true;
      _isDark = prefs.getBool(_prefDark) ?? false;
      notifyListeners();
    } catch (_) {}
  }

  Future<void> toggleLanguage() async {
    _isVietnamese = !_isVietnamese;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_prefLang, _isVietnamese);
    } catch (_) {}
  }

  Future<void> toggleTheme() async {
    _isDark = !_isDark;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_prefDark, _isDark);
    } catch (_) {}
  }
}
