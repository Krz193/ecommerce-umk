import 'dart:async';
import 'dart:io';

import 'package:mobile/core/config/supabase_provider.dart';
import 'package:mobile/core/router/app_router.dart';
import 'package:mobile/core/utils/error_formatter.dart';
import 'package:mobile/features/auth/models/app_user_model.dart';
import 'package:mobile/features/auth/services/saved_account_service.dart';
import 'package:mobile/features/notification/services/push_notification_service.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class AuthService {
  final SupabaseClient _supabase;
  final SavedAccountService _savedAccountService;

  AuthService({
    SupabaseClient? supabaseClient,
    SavedAccountService? savedAccountService,
  }) : _supabase = supabaseClient ?? supabase,
       _savedAccountService = savedAccountService ?? SavedAccountService();

  // Current session
  Session? get currentSession => _supabase.auth.currentSession;

  // Current user
  User? get currentUser => _supabase.auth.currentUser;

  Future<AppUserModel?> getAppUser() async {
    final user = currentUser;

    if (user == null) {
      return null;
    }

    final response = await _supabase
        .from('users')
        .select('id, full_name, phone, avatar_url, role')
        .eq('id', user.id)
        .single();

    return AppUserModel.fromMap(response);
  }

  Future<AppUserModel> becomeSeller() async {
    final response = await _supabase.rpc('become_seller');

    return AppUserModel.fromMap(Map<String, dynamic>.from(response));
  }

  Future<AppUserModel> updateProfile({
    required String fullName,
    String? phone,
  }) async {
    final user = currentUser;

    if (user == null) {
      throw Exception('User not logged in');
    }

    try {
      final response = await _supabase
          .from('users')
          .update({'full_name': fullName, 'phone': blankToNull(phone)})
          .eq('id', user.id)
          .select('id, full_name, phone, avatar_url, role')
          .single();

      return AppUserModel.fromMap(response);
    } on PostgrestException catch (error) {
      throw Exception(error.message);
    }
  }

  String? blankToNull(String? value) {
    final trimmed = value?.trim();

    if (trimmed == null || trimmed.isEmpty) {
      return null;
    }

    return trimmed;
  }

  // Login
  Future<AuthResponse> signIn({
    required String email,
    required String password,
  }) async {
    return await _supabase.auth.signInWithPassword(
      email: email,
      password: password,
    );
  }

  // Register
  Future<AuthResponse> signUp({
    required String email,
    required String password,
    required String fullName,
  }) async {
    return await _supabase.auth.signUp(
      email: email,
      password: password,
      data: {'full_name': fullName},
    );
  }

  // Logout
  Future<void> signOut() async {
    await PushNotificationService.instance.revokeOnLogout();
    await _supabase.auth.signOut();
  }

  /// Self-service permanent account deletion via `delete-account` Edge Function.
  Future<void> deleteAccount() async {
    final user = currentUser;
    if (user == null) {
      throw Exception('Sesi Anda telah berakhir. Silakan masuk kembali.');
    }

    final userEmail = user.email;

    try {
      final response = await _supabase.functions
          .invoke('delete-account', body: {'confirmation': 'HAPUS'})
          .timeout(const Duration(seconds: 20));

      if (response.status != 200) {
        throw Exception(
          _extractDeleteAccountError(
            status: response.status,
            data: response.data,
          ),
        );
      }
    } on FunctionException catch (e) {
      throw Exception(
        _extractDeleteAccountError(
          status: e.status,
          data: e.details,
          reasonPhrase: e.reasonPhrase,
        ),
      );
    } on TimeoutException catch (e) {
      throw Exception(formatUserFriendlyError(e));
    } on SocketException catch (e) {
      throw Exception(formatUserFriendlyError(e));
    }

    try {
      await PushNotificationService.instance.revokeOnLogout();
    } catch (_) {
      // Best-effort push token revocation after account deletion
    }

    if (userEmail != null && userEmail.isNotEmpty) {
      await _savedAccountService.removeAccount(userEmail);
    }

    clearRouterRoleCache();

    try {
      await _supabase.auth.signOut();
    } catch (_) {
      await _supabase.auth.signOut(scope: SignOutScope.local);
    }
  }

  String _extractDeleteAccountError({
    int? status,
    dynamic data,
    String? reasonPhrase,
  }) {
    if (data is Map) {
      final msg = data['error'] ?? data['message'];
      if (msg != null && msg.toString().trim().isNotEmpty) {
        return msg.toString().trim();
      }
    } else if (data is String && data.trim().isNotEmpty) {
      return data.trim();
    }

    if (status == 409) {
      return 'Akun tidak dapat dihapus karena masih memiliki pesanan atau transaksi aktif.';
    }
    if (status == 401 || status == 403) {
      return 'Sesi Anda tidak valid. Silakan masuk kembali dan coba lagi.';
    }
    if (reasonPhrase != null && reasonPhrase.trim().isNotEmpty) {
      return reasonPhrase.trim();
    }

    return 'Gagal menghapus akun. Silakan coba lagi.';
  }

  // Auth state changes
  Stream<AuthState> get authStateChanges => _supabase.auth.onAuthStateChange;
}
