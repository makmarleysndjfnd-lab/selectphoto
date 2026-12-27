import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../config/app_config.dart';

class SettingsProvider with ChangeNotifier {
  ThemeMode _themeMode = ThemeMode.dark;
  String _serverUrl = AppConfig.serverUrl;

  // ROI Default Parameters
  double _hotelCostPerPersonDay = 70.0;
  double _foodCostPerPersonDay = 50.0;
  double _fuelCostPerKm = 0.60;
  double _productCost = 21.0;
  double _defaultTicket = 150.0;
  int _defaultFichasPerDay = 30;

  ThemeMode get themeMode => _themeMode;
  bool get isDarkMode => _themeMode == ThemeMode.dark;
  String get themeModeLabel {
    switch (_themeMode) {
      case ThemeMode.system:
        return 'Automático (Sistema)';
      case ThemeMode.light:
        return 'Claro';
      case ThemeMode.dark:
        return 'Escuro';
    }
  }
  String get serverUrl => _serverUrl;

  double get hotelCostPerPersonDay => _hotelCostPerPersonDay;
  double get foodCostPerPersonDay => _foodCostPerPersonDay;
  double get fuelCostPerKm => _fuelCostPerKm;
  double get productCost => _productCost;
  double get defaultTicket => _defaultTicket;
  int get defaultFichasPerDay => _defaultFichasPerDay;

  bool _loaded = false;

  SettingsProvider() {
    ensureLoaded();
  }

  Future<void> ensureLoaded() async {
    if (_loaded) return;
    await _loadSettings();
    _loaded = true;
  }

  Future<void> _loadSettings() async {
    final prefs = await SharedPreferences.getInstance();
    final savedThemeMode = prefs.getString('themeMode');
    if (savedThemeMode == 'system') {
      _themeMode = ThemeMode.system;
    } else if (savedThemeMode == 'light') {
      _themeMode = ThemeMode.light;
    } else if (savedThemeMode == 'dark') {
      _themeMode = ThemeMode.dark;
    } else {
      final legacyDark = prefs.getBool('isDarkMode') ?? true;
      _themeMode = legacyDark ? ThemeMode.dark : ThemeMode.light;
    }
    
    // Limpeza mandatória de chave serverUrl legada em SharedPreferences em modo release
    if (kReleaseMode) {
      if (prefs.containsKey('serverUrl')) {
        await prefs.remove('serverUrl');
      }
      _serverUrl = AppConfig.serverUrl;
    } else {
      final savedUrl = prefs.getString('serverUrl');
      if (savedUrl != null && savedUrl.trim().isNotEmpty) {
        try {
          _serverUrl = AppConfig.validateUrl(savedUrl, isRelease: false);
        } catch (_) {
          _serverUrl = AppConfig.serverUrl;
        }
      } else {
        _serverUrl = AppConfig.serverUrl;
      }
    }

    _hotelCostPerPersonDay = prefs.getDouble('hotelCostPerPersonDay') ?? 70.0;
    _foodCostPerPersonDay = prefs.getDouble('foodCostPerPersonDay') ?? 50.0;
    _fuelCostPerKm = prefs.getDouble('fuelCostPerKm') ?? 0.60;
    _productCost = prefs.getDouble('productCost') ?? 21.0;
    _defaultTicket = prefs.getDouble('defaultTicket') ?? 150.0;
    _defaultFichasPerDay = prefs.getInt('defaultFichasPerDay') ?? 30;

    notifyListeners();
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    _themeMode = mode;
    final prefs = await SharedPreferences.getInstance();
    final raw = mode == ThemeMode.system
        ? 'system'
        : (mode == ThemeMode.light ? 'light' : 'dark');
    await prefs.setString('themeMode', raw);
    await prefs.setBool('isDarkMode', mode != ThemeMode.light);
    notifyListeners();
  }

  Future<void> setDarkMode(bool value) async {
    await setThemeMode(value ? ThemeMode.dark : ThemeMode.light);
  }

  Future<void> setServerUrl(String url) async {
    // Bloqueia qualquer alteração em release mode
    if (kReleaseMode) {
      return;
    }
    final validated = AppConfig.validateUrl(url, isRelease: false);
    _serverUrl = validated;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('serverUrl', validated);
    notifyListeners();
  }

  Future<void> resetToDefaultServerUrl() async {
    if (kReleaseMode) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('serverUrl');
    _serverUrl = AppConfig.serverUrl;
    notifyListeners();
  }

  Future<void> updateRoiSettings({
    required double hotelCost,
    required double foodCost,
    required double fuelKmCost,
    required double prodCost,
    required double ticket,
    required int fichasPerDay,
  }) async {
    _hotelCostPerPersonDay = hotelCost;
    _foodCostPerPersonDay = foodCost;
    _fuelCostPerKm = fuelKmCost;
    _productCost = prodCost;
    _defaultTicket = ticket;
    _defaultFichasPerDay = fichasPerDay;

    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble('hotelCostPerPersonDay', hotelCost);
    await prefs.setDouble('foodCostPerPersonDay', foodCost);
    await prefs.setDouble('fuelCostPerKm', fuelKmCost);
    await prefs.setDouble('productCost', prodCost);
    await prefs.setDouble('defaultTicket', ticket);
    await prefs.setInt('defaultFichasPerDay', fichasPerDay);

    notifyListeners();
  }
}
