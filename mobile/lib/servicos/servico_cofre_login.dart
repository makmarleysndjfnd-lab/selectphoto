import 'dart:convert';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class SavedLoginAccount {
  final String identifier;
  final String password;
  final String displayName;
  final String role;
  final DateTime lastUsedAt;

  const SavedLoginAccount({
    required this.identifier,
    required this.password,
    required this.displayName,
    required this.role,
    required this.lastUsedAt,
  });

  String get normalizedKey => LoginVaultService.normalizeIdentifier(identifier);

  Map<String, dynamic> toJson() => {
        'identifier': identifier,
        'password': password,
        'displayName': displayName,
        'role': role,
        'lastUsedAt': lastUsedAt.toIso8601String(),
      };

  static SavedLoginAccount? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    final identifier = (raw['identifier'] ?? '').toString().trim();
    final password = (raw['password'] ?? '').toString();
    if (identifier.isEmpty || password.isEmpty) return null;
    return SavedLoginAccount(
      identifier: identifier,
      password: password,
      displayName: (raw['displayName'] ?? '').toString().trim(),
      role: (raw['role'] ?? '').toString().trim(),
      lastUsedAt: DateTime.tryParse((raw['lastUsedAt'] ?? '').toString()) ??
          DateTime.fromMillisecondsSinceEpoch(0),
    );
  }
}

class LoginVaultService {
  static const String _storageKey = 'lumora_saved_accounts_v1';
  static const int _maxAccounts = 8;

  static const FlutterSecureStorage _storage = FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
    iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock),
  );

  static String normalizeIdentifier(String raw) {
    final trimmed = raw.trim();
    if (trimmed.contains('@')) {
      return trimmed.toLowerCase();
    }
    final digits = trimmed.replaceAll(RegExp(r'\D'), '');
    return digits.isNotEmpty ? digits : trimmed.toLowerCase();
  }

  static String formatRoleLabel(String role) {
    switch (role.toUpperCase()) {
      case 'SUPER_ADMIN':
        return 'SuperAdmin';
      case 'COMPANY_ADMIN':
      case 'ADMIN':
        return 'Admin';
      case 'SUPERVISOR':
        return 'Supervisor';
      case 'SELLER':
        return 'Vendedor';
      case 'PHOTOGRAPHER':
        return 'Fotógrafo';
      default:
        return role.isEmpty ? 'Conta' : role;
    }
  }

  static String maskIdentifier(String raw) {
    final trimmed = raw.trim();
    if (trimmed.contains('@')) {
      final parts = trimmed.split('@');
      if (parts.length == 2 && parts[0].length > 2) {
        return '${parts[0].substring(0, 2)}•••@${parts[1]}';
      }
      return trimmed;
    }
    final digits = trimmed.replaceAll(RegExp(r'\D'), '');
    if (digits.length == 11) {
      return '${digits.substring(0, 3)}.•••.•••-${digits.substring(9)}';
    }
    return trimmed;
  }

  Future<List<SavedLoginAccount>> loadAccounts() async {
    try {
      final raw = await _storage.read(key: _storageKey);
      if (raw == null || raw.trim().isEmpty) return [];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return [];
      final items = decoded
          .map(SavedLoginAccount.fromJson)
          .whereType<SavedLoginAccount>()
          .toList();
      items.sort((a, b) => b.lastUsedAt.compareTo(a.lastUsedAt));
      return items;
    } catch (_) {
      return [];
    }
  }

  Future<void> saveAccount({
    required String identifier,
    required String password,
    String? displayName,
    String? role,
  }) async {
    final cleanId = identifier.trim();
    if (cleanId.isEmpty || password.isEmpty) return;

    try {
      final existing = await loadAccounts();
      final key = normalizeIdentifier(cleanId);
      existing.removeWhere((item) => item.normalizedKey == key);
      existing.insert(
        0,
        SavedLoginAccount(
          identifier: cleanId,
          password: password,
          displayName: (displayName ?? '').trim(),
          role: (role ?? '').trim(),
          lastUsedAt: DateTime.now(),
        ),
      );
      final limited = existing.take(_maxAccounts).toList();
      await _storage.write(
        key: _storageKey,
        value: jsonEncode(limited.map((e) => e.toJson()).toList()),
      );
    } catch (_) {
      // Falha silenciosa no cofre não deve bloquear o login do usuário
    }
  }

  Future<void> removeAccount(String identifier) async {
    try {
      final existing = await loadAccounts();
      final key = normalizeIdentifier(identifier);
      existing.removeWhere((item) => item.normalizedKey == key);
      await _storage.write(
        key: _storageKey,
        value: jsonEncode(existing.map((e) => e.toJson()).toList()),
      );
    } catch (_) {}
  }

  Future<void> clearAll() async {
    try {
      await _storage.delete(key: _storageKey);
    } catch (_) {}
  }
}
