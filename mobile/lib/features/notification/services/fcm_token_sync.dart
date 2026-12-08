import 'dart:async';

/// Manages synchronizing the device FCM token with the backend and revoking it
/// on logout. Dependencies are injected so token-lifecycle behavior can be
/// unit-tested without Firebase platform channels.
class FcmTokenSync {
  final Future<String?> Function() _getToken;
  final Stream<String> _onTokenRefresh;
  final Future<void> Function() _deleteToken;
  final Future<void> Function(String token) _registerToken;
  final Future<void> Function(String token) _unregisterToken;
  final bool Function() _isSignedIn;
  final Duration _timeout;

  StreamSubscription<String>? _refreshSubscription;

  FcmTokenSync({
    required Future<String?> Function() getToken,
    required Stream<String> onTokenRefresh,
    required Future<void> Function() deleteToken,
    required Future<void> Function(String token) registerToken,
    required Future<void> Function(String token) unregisterToken,
    required bool Function() isSignedIn,
    Duration timeout = const Duration(seconds: 8),
  })  : _getToken = getToken,
        _onTokenRefresh = onTokenRefresh,
        _deleteToken = deleteToken,
        _registerToken = registerToken,
        _unregisterToken = unregisterToken,
        _isSignedIn = isSignedIn,
        _timeout = timeout;

  Future<void> syncCurrentToken() async {
    if (!_isSignedIn()) return;
    try {
      final token = await _getToken().timeout(_timeout);
      if (token == null || token.trim().isEmpty || !_isSignedIn()) return;
      await _registerToken(token.trim()).timeout(_timeout);
    } catch (_) {
      // Best-effort sync; avoid blocking auth or app startup
    }
  }

  void listenTokenRefresh() {
    _refreshSubscription?.cancel();
    _refreshSubscription = _onTokenRefresh.listen((token) async {
      if (!_isSignedIn() || token.trim().isEmpty) return;
      try {
        await _registerToken(token.trim()).timeout(_timeout);
      } catch (_) {
        // Ignore transient failure; next session launch will re-sync
      }
    });
  }

  /// Unregisters the token from the backend while the auth session is still
  /// active, then deletes the local FCM token. Never throws or blocks logout.
  Future<void> revokeOnLogout() async {
    try {
      final token = await _getToken().timeout(_timeout);
      if (token != null && token.trim().isNotEmpty) {
        await _unregisterToken(token.trim()).timeout(_timeout);
      }
    } catch (_) {
      // Best-effort: proceed to deleteToken even if backend call fails/times out
    }

    try {
      await _deleteToken().timeout(_timeout);
    } catch (_) {
      // Best-effort: never block user signOut
    }
  }

  Future<void> dispose() async {
    await _refreshSubscription?.cancel();
    _refreshSubscription = null;
  }
}
