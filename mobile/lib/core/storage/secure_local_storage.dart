import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Validates that the client-side Supabase key is publishable (`anon`) and
/// never a privileged `service_role` or `sb_secret_` credential.
void validateClientSupabaseKey(String key) {
  final trimmed = key.trim();
  if (trimmed.isEmpty) {
    throw StateError('SUPABASE_ANON_KEY tidak boleh kosong.');
  }

  if (trimmed.startsWith('sb_secret_')) {
    throw StateError(
      'Konfigurasi tidak aman: sb_secret_ key dilarang dipasang di aplikasi mobile.',
    );
  }

  final parts = trimmed.split('.');
  if (parts.length == 3) {
    try {
      final normalized = base64Url.normalize(parts[1]);
      final payloadJson = utf8.decode(base64Url.decode(normalized));
      final payload = jsonDecode(payloadJson);
      if (payload is Map && payload['role']?.toString() == 'service_role') {
        throw StateError(
          'Konfigurasi tidak aman: service_role JWT dilarang dipasang di aplikasi mobile.',
        );
      }
    } catch (err) {
      if (err is StateError) rethrow;
    }
  }
}

/// Resolves Supabase URL and anon key giving precedence to compile-time
/// `--dart-define` values over `.env` fallback, then validates the key.
({String url, String anonKey}) resolveSupabaseConfig({
  required String definedUrl,
  required String definedAnonKey,
  required Map<String, String> envMap,
}) {
  final url = definedUrl.trim().isNotEmpty
      ? definedUrl.trim()
      : (envMap['SUPABASE_URL'] ?? '').trim();
  final anonKey = definedAnonKey.trim().isNotEmpty
      ? definedAnonKey.trim()
      : (envMap['SUPABASE_ANON_KEY'] ?? '').trim();

  if (url.isEmpty) {
    throw StateError('SUPABASE_URL tidak boleh kosong.');
  }

  validateClientSupabaseKey(anonKey);
  return (url: url, anonKey: anonKey);
}

/// Encrypted [LocalStorage] implementation for Supabase Auth session tokens.
/// Migrates any legacy plaintext session from [SharedPreferences] once on init
/// and removes the plaintext entry immediately.
class SecureLocalStorage extends LocalStorage {
  SecureLocalStorage({
    FlutterSecureStorage? secureStorage,
    this.storageKey = supabasePersistSessionKey,
  }) : _secureStorage = secureStorage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _secureStorage;
  final String storageKey;

  @override
  Future<void> initialize() async {
    if (kIsWeb) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!prefs.containsKey(storageKey)) {
        return;
      }

      final legacySession = prefs.getString(storageKey);
      await prefs.remove(storageKey);

      if (legacySession != null && legacySession.isNotEmpty) {
        final existing = await _secureStorage.read(key: storageKey);
        if (existing == null || existing.isEmpty) {
          await _secureStorage.write(key: storageKey, value: legacySession);
        }
      }
    } catch (_) {
      // Best-effort legacy cleanup without blocking app startup
    }
  }

  @override
  Future<bool> hasAccessToken() async {
    final value = await _secureStorage.read(key: storageKey);
    return value != null && value.isNotEmpty;
  }

  @override
  Future<String?> accessToken() {
    return _secureStorage.read(key: storageKey);
  }

  @override
  Future<void> persistSession(String persistSessionString) {
    return _secureStorage.write(key: storageKey, value: persistSessionString);
  }

  @override
  Future<void> removePersistedSession() {
    return _secureStorage.delete(key: storageKey);
  }
}
