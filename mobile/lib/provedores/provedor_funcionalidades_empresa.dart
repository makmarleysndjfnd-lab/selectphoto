import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../modelos/company_features.dart';

/// Provedor global e offline-first das 32 funcionalidades da empresa autenticada.
/// Mantém sincronização instantânea com SharedPreferences, Login, Session e Heartbeat.
class CompanyFeaturesProvider with ChangeNotifier {
  static const String _prefsKey = 'lumora_company_features_v1';
  static const String _regimePrefsKey = 'lumora_operational_regime_v1';

  static final CompanyFeaturesProvider instance = CompanyFeaturesProvider._internal();

  factory CompanyFeaturesProvider() => instance;

  CompanyFeaturesProvider._internal();

  CompanyFeatures _current = CompanyFeatures.full();
  CompanyOperationalRegime _regime = CompanyOperationalRegime.defaults();
  bool _loaded = false;

  CompanyFeatures get current => _current;
  CompanyOperationalRegime get regime => _regime;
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
      bool changed = false;
      if (raw != null && raw.trim().isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) {
          _current = CompanyFeatures.fromSessionPayload(decoded);
          changed = true;
        }
      }
      final rawRegime = prefs.getString(_regimePrefsKey);
      if (rawRegime != null && rawRegime.trim().isNotEmpty) {
        final decodedRegime = jsonDecode(rawRegime);
        if (decodedRegime is Map<String, dynamic>) {
          _regime = CompanyOperationalRegime.fromJson(decodedRegime);
          changed = true;
        }
      }
      if (changed) notifyListeners();
    } catch (_) {
      _current = CompanyFeatures.full();
      _regime = CompanyOperationalRegime.defaults();
    }
  }

  Future<void> applyFromPayload(Map<String, dynamic>? payload) async {
    if (payload == null) return;
    bool changed = false;
    final prefs = await SharedPreferences.getInstance();

    final hasFeatureData =
        payload.containsKey('companyFeatures') ||
        payload.containsKey('featureFlags') ||
        payload.containsKey('planPreset');
    if (hasFeatureData) {
      final next = CompanyFeatures.fromSessionPayload(payload);
      if (next != _current) {
        _current = next;
        changed = true;
      }
      try {
        await prefs.setString(_prefsKey, jsonEncode(next.toJson()));
      } catch (_) {}
    }

    final rawRegime = payload['operationalRegime'];
    Map<String, dynamic>? regimeMap;
    if (rawRegime is Map) {
      regimeMap = rawRegime.map((k, v) => MapEntry(k.toString(), v));
    } else if (payload.containsKey('closingMode') ||
        payload.containsKey('requireSaleReceiptPhoto') ||
        payload.containsKey('minBookSalePriceEnabled')) {
      regimeMap = payload;
    }

    if (regimeMap != null) {
      final nextRegime = CompanyOperationalRegime.fromJson(regimeMap);
      if (nextRegime != _regime) {
        _regime = nextRegime;
        changed = true;
      }
      try {
        await prefs.setString(_regimePrefsKey, jsonEncode(nextRegime.toJson()));
      } catch (_) {}
    }

    if (changed) {
      notifyListeners();
    }
  }

  Future<void> resetToFull() async {
    final full = CompanyFeatures.full();
    final defRegime = CompanyOperationalRegime.defaults();
    final changed = _current != full || _regime != defRegime;
    _current = full;
    _regime = defRegime;
    if (changed) {
      notifyListeners();
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_prefsKey);
      await prefs.remove(_regimePrefsKey);
    } catch (_) {}
  }
}
