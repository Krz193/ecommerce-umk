import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:mobile/core/config/supabase_provider.dart';
import 'package:mobile/core/router/app_router.dart';
import 'package:mobile/features/notification/models/push_payload.dart';
import 'package:mobile/features/notification/services/fcm_token_sync.dart';
import 'package:mobile/features/notification/services/notification_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _channelId = 'high_importance';
const _channelName = 'Notifikasi Penting';
const _channelDescription =
    'Notifikasi pesanan, transaksi, dan pengumuman penting';
const _permissionAskedKey = 'notif_permission_asked';

bool isSupportedPushPlatform(TargetPlatform platform, {bool isWeb = kIsWeb}) {
  return !isWeb &&
      (platform == TargetPlatform.android || platform == TargetPlatform.iOS);
}

bool isNotificationPermissionAuthorized(AuthorizationStatus status) {
  return status == AuthorizationStatus.authorized ||
      status == AuthorizationStatus.provisional;
}

@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  try {
    await Firebase.initializeApp();
  } catch (_) {
    // OS renders notification block directly when app is background/terminated.
  }
}

class PushNotificationService {
  PushNotificationService._();

  static final PushNotificationService instance = PushNotificationService._();

  final FlutterLocalNotificationsPlugin _localNotifications =
      FlutterLocalNotificationsPlugin();
  final NotificationService _notificationService = NotificationService();

  FcmTokenSync? _tokenSync;
  StreamSubscription<AuthState>? _authSub;
  PushPayload? _pendingPayload;
  bool _initialized = false;
  bool _isActive = false;
  bool _hasAuthorizedPermission = false;

  bool get isActive => _isActive;

  Future<void> initialize() async {
    if (_initialized) return;

    if (!isSupportedPushPlatform(defaultTargetPlatform)) {
      _initialized = true;
      _isActive = false;
      return;
    }

    try {
      await Firebase.initializeApp();
      FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);

      const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
      const darwinInit = DarwinInitializationSettings(
        requestAlertPermission: false,
        requestBadgePermission: false,
        requestSoundPermission: false,
      );
      await _localNotifications.initialize(
        settings: const InitializationSettings(
          android: androidInit,
          iOS: darwinInit,
        ),
        onDidReceiveNotificationResponse: (response) {
          final payload = PushPayload.fromJsonString(response.payload);
          if (payload != null) {
            _handleTap(payload);
          }
        },
      );

      const channel = AndroidNotificationChannel(
        _channelId,
        _channelName,
        description: _channelDescription,
        importance: Importance.high,
      );
      await _localNotifications
          .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin>()
          ?.createNotificationChannel(channel);

      FirebaseMessaging.onMessage.listen(_onForegroundMessage);
      FirebaseMessaging.onMessageOpenedApp.listen((message) {
        _handleTap(PushPayload.fromData(message.data));
      });

      final initialMessage =
          await FirebaseMessaging.instance.getInitialMessage();
      if (initialMessage != null) {
        _pendingPayload = PushPayload.fromData(initialMessage.data);
      }

      final launchDetails =
          await _localNotifications.getNotificationAppLaunchDetails();
      if (launchDetails != null && launchDetails.didNotificationLaunchApp) {
        final localPayload = PushPayload.fromJsonString(
          launchDetails.notificationResponse?.payload,
        );
        if (localPayload != null) {
          _pendingPayload ??= localPayload;
        }
      }

      final platform =
          defaultTargetPlatform == TargetPlatform.iOS ? 'ios' : 'android';
      _tokenSync = FcmTokenSync(
        // FCM HTTP v1 `message.token` expects the FCM registration token
        // rather than the Firebase Installation ID from `register()`.
        // ignore: deprecated_member_use
        getToken: () => FirebaseMessaging.instance.getToken(),
        // ignore: deprecated_member_use
        onTokenRefresh: FirebaseMessaging.instance.onTokenRefresh,
        // ignore: deprecated_member_use
        deleteToken: () => FirebaseMessaging.instance.deleteToken(),
        registerToken: (token) => supabase.rpc(
          'register_fcm_token',
          params: {'p_token': token, 'p_platform': platform},
        ),
        unregisterToken: (token) => supabase.rpc(
          'unregister_fcm_token',
          params: {'p_token': token},
        ),
        isSignedIn: () =>
            supabase.auth.currentSession != null && _hasAuthorizedPermission,
      );
      _tokenSync!.listenTokenRefresh();

      _authSub = supabase.auth.onAuthStateChange.listen(_onAuthStateChange);
      _isActive = true;

      if (supabase.auth.currentSession != null) {
        await _onSignedInSession();
      }
    } catch (err) {
      if (kDebugMode) {
        debugPrint('PushNotificationService disabled: $err');
      }
      _isActive = false;
    } finally {
      _initialized = true;
    }
  }

  Future<void> _onAuthStateChange(AuthState state) async {
    if (!_isActive || state.session == null) return;
    if (state.event == AuthChangeEvent.signedIn ||
        state.event == AuthChangeEvent.initialSession) {
      await _onSignedInSession();
    }
  }

  Future<void> _onSignedInSession() async {
    final authorized = await _requestAndCheckPermission();
    _hasAuthorizedPermission = authorized;
    if (authorized) {
      await _tokenSync?.syncCurrentToken();
    }

    final pending = _pendingPayload;
    if (pending != null) {
      _pendingPayload = null;
      _navigateAndMarkRead(pending);
    }
  }

  Future<bool> _requestAndCheckPermission() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final asked = prefs.getBool(_permissionAskedKey) ?? false;
      final NotificationSettings settings;
      if (!asked) {
        await prefs.setBool(_permissionAskedKey, true);
        settings = await FirebaseMessaging.instance.requestPermission(
          alert: true,
          badge: true,
          sound: true,
        );
      } else {
        settings = await FirebaseMessaging.instance.getNotificationSettings();
      }
      return isNotificationPermissionAuthorized(settings.authorizationStatus);
    } catch (_) {
      // Permission failure should never disrupt login flow
      return false;
    }
  }

  Future<void> _onForegroundMessage(RemoteMessage message) async {
    final title = message.notification?.title ??
        message.data['title']?.toString() ??
        'Notifikasi';
    final body =
        message.notification?.body ?? message.data['body']?.toString() ?? '';
    final payload = PushPayload.fromData(message.data);

    await _localNotifications.show(
      id: message.hashCode,
      title: title,
      body: body,
      notificationDetails: const NotificationDetails(
        android: AndroidNotificationDetails(
          _channelId,
          _channelName,
          channelDescription: _channelDescription,
          importance: Importance.high,
          priority: Priority.high,
          icon: '@mipmap/ic_launcher',
        ),
        iOS: DarwinNotificationDetails(
          presentAlert: true,
          presentBadge: true,
          presentSound: true,
        ),
      ),
      payload: payload.toJsonString(),
    );
  }

  void _handleTap(PushPayload payload) {
    if (supabase.auth.currentSession == null) {
      _pendingPayload = payload;
      return;
    }
    _navigateAndMarkRead(payload);
  }

  void _navigateAndMarkRead(PushPayload payload) {
    final id = payload.notificationId;
    if (id != null && id.isNotEmpty) {
      _notificationService.markAsRead(id).catchError((_) {});
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      final route = payload.route;
      if (notificationShellRoutes.contains(route)) {
        appRouter.go(route);
      } else {
        appRouter.go('/home');
        appRouter.push(route);
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  Future<void> revokeOnLogout() async {
    if (!_isActive || _tokenSync == null) return;
    await _tokenSync!.revokeOnLogout();
  }

  Future<void> dispose() async {
    await _authSub?.cancel();
    _authSub = null;
    await _tokenSync?.dispose();
  }
}
