import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../modelos/company_features.dart';

/// Provedor global e offline-first das 32 funcionalidades da empresa autenticada.
/// Mantém sincronização instantânea com SharedPreferences, Login, Session e Heartbeat.
class CompanyFeaturesProvider with ChangeNotifier {
  static const String _prefsKey = 'lumora_company_features_v1';

  static final CompanyFeaturesProvider instance = CompanyFeaturesProvider._internal();

  factory CompanyFeaturesProvider() => instance;

  CompanyFeaturesProvider._internal();

  CompanyFeatures _current = CompanyFeatures.full();
  bool _loaded = false;

  CompanyFeatures get current => _current;
  String get planPreset => _current.planPreset;
  bool get soloMode => _current.soloMode;
  int get enabledCount => _current.enabledCount;
  int get totalCount => _current.totalCount;

  bool isEnabled(String key) => _current.isEnabled(key);

  Future<void> ensureLoaded() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefsKey);
      if (raw != null && raw.trim().isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) {
          _current = CompanyFeatures.fromSessionPayload(decoded);
          notifyListeners();
        }
      }
    } catch (_) {
      _current = CompanyFeatures.full();
    }
  }

  Future<void> applyFromPayload(Map<String, dynamic>? payload) async {
    if (payload == null) return;
    final hasFeatureData =
        payload.containsKey('companyFeatures') ||
        payload.containsKey('featureFlags') ||
        payload.containsKey('planPreset');
    if (!hasFeatureData) return;

    final next = CompanyFeatures.fromSessionPayload(payload);
    if (next == _current) return;

    _current = next;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefsKey, jsonEncode(next.toJson()));
    } catch (_) {}
  }

  Future<void> resetToFull() async {
    final full = CompanyFeatures.full();
    final changed = _current != full;
    _current = full;
    if (changed) {
      notifyListeners();
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_prefsKey);
    } catch (_) {}
  }
}
