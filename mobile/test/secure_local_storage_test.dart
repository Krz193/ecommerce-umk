import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/core/storage/secure_local_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

String _buildMockJwt(String role) {
  final header = base64Url.encode(utf8.encode('{"alg":"HS256","typ":"JWT"}')).replaceAll('=', '');
  final payload = base64Url.encode(utf8.encode('{"role":"$role"}')).replaceAll('=', '');
  return '$header.$payload.signature';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('validateClientSupabaseKey & resolveSupabaseConfig', () {
    test('accepts sb_publishable_ and anon JWT keys', () {
      expect(
        () => validateClientSupabaseKey('sb_publishable_demo_key'),
        returnsNormally,
      );
      expect(
        () => validateClientSupabaseKey(_buildMockJwt('anon')),
        returnsNormally,
      );
    });

    test('rejects empty, sb_secret_, and service_role JWT keys', () {
      expect(() => validateClientSupabaseKey('   '), throwsStateError);
      expect(
        () => validateClientSupabaseKey('sb_secret_forbidden'),
        throwsStateError,
      );
      expect(
        () => validateClientSupabaseKey(_buildMockJwt('service_role')),
        throwsStateError,
      );
    });

    test('prefers --dart-define values over .env map', () {
      final config = resolveSupabaseConfig(
        definedUrl: 'https://prod.supabase.co',
        definedAnonKey: 'sb_publishable_prod',
        envMap: {
          'SUPABASE_URL': 'https://dev.supabase.co',
          'SUPABASE_ANON_KEY': 'sb_publishable_dev',
        },
      );

      expect(config.url, equals('https://prod.supabase.co'));
      expect(config.anonKey, equals('sb_publishable_prod'));
    });

    test('falls back to .env map when --dart-define is empty', () {
      final config = resolveSupabaseConfig(
        definedUrl: '',
        definedAnonKey: '',
        envMap: {
          'SUPABASE_URL': 'https://dev.supabase.co',
          'SUPABASE_ANON_KEY': 'sb_publishable_dev',
        },
      );

      expect(config.url, equals('https://dev.supabase.co'));
      expect(config.anonKey, equals('sb_publishable_dev'));
    });
  });

  group('SecureLocalStorage', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
    });

    test('migrates legacy SharedPreferences session and deletes plaintext entry', () async {
      SharedPreferences.setMockInitialValues({
        supabasePersistSessionKey: '{"access_token":"legacy-jwt"}',
      });

      final storage = SecureLocalStorage();
      await storage.initialize();

      expect(await storage.hasAccessToken(), isTrue);
      expect(
        await storage.accessToken(),
        equals('{"access_token":"legacy-jwt"}'),
      );

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.containsKey(supabasePersistSessionKey), isFalse);
    });

    test('persists and removes session in encrypted storage only', () async {
      final storage = SecureLocalStorage();
      await storage.initialize();

      await storage.persistSession('{"access_token":"fresh-jwt"}');
      expect(await storage.hasAccessToken(), isTrue);
      expect(await storage.accessToken(), equals('{"access_token":"fresh-jwt"}'));

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.containsKey(supabasePersistSessionKey), isFalse);

      await storage.removePersistedSession();
      expect(await storage.hasAccessToken(), isFalse);
      expect(await storage.accessToken(), isNull);
    });
  });
}
