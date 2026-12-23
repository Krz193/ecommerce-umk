import 'dart:async';

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/features/notification/models/push_payload.dart';
import 'package:mobile/features/notification/services/fcm_token_sync.dart';
import 'package:mobile/features/notification/services/push_notification_service.dart';

void main() {
  group('resolveNotificationRoute', () {
    test('returns /notifications for null, empty, relative, or external URLs', () {
      expect(resolveNotificationRoute(null), '/notifications');
      expect(resolveNotificationRoute(''), '/notifications');
      expect(resolveNotificationRoute('   '), '/notifications');
      expect(resolveNotificationRoute('orders'), '/notifications');
      expect(resolveNotificationRoute('https://evil.com'), '/notifications');
      expect(resolveNotificationRoute('//evil.com'), '/notifications');
      expect(resolveNotificationRoute('/x://y'), '/notifications');
    });

    test('trims and preserves valid internal routes', () {
      expect(resolveNotificationRoute('  /orders/1 '), '/orders/1');
      expect(resolveNotificationRoute('/home'), '/home');
    });
  });

  group('PushPayload', () {
    test('parses data with missing/non-string fields and round-trips JSON', () {
      final payload = PushPayload.fromData({
        'notification_id': 123,
        'target_route': '/orders/abc',
        'category': null,
        'type': 'order_shipped',
      });

      expect(payload.notificationId, '123');
      expect(payload.route, '/orders/abc');
      expect(payload.category, 'system');
      expect(payload.type, 'order_shipped');

      final restored = PushPayload.fromJsonString(payload.toJsonString());
      expect(restored, isNotNull);
      expect(restored!.notificationId, '123');
      expect(restored.route, '/orders/abc');
      expect(restored.category, 'system');
      expect(restored.type, 'order_shipped');
    });

    test('fromJsonString returns null on invalid JSON', () {
      expect(PushPayload.fromJsonString(null), isNull);
      expect(PushPayload.fromJsonString('{bad json'), isNull);
    });
  });

  group('FcmTokenSync', () {
    test('registers token on sync when signed in', () async {
      final calls = <String>[];
      final controller = StreamController<String>.broadcast();
      addTearDown(controller.close);

      final sync = FcmTokenSync(
        getToken: () async => '  tok-123  ',
        onTokenRefresh: controller.stream,
        deleteToken: () async => calls.add('delete'),
        registerToken: (token) async => calls.add('register:$token'),
        unregisterToken: (token) async => calls.add('unregister:$token'),
        isSignedIn: () => true,
      );

      await sync.syncCurrentToken();
      expect(calls, ['register:tok-123']);
    });

    test('skips registration when signed out or token is null', () async {
      final calls = <String>[];
      final controller = StreamController<String>.broadcast();
      addTearDown(controller.close);

      var signedIn = false;
      String? token = 'tok-123';
      final sync = FcmTokenSync(
        getToken: () async => token,
        onTokenRefresh: controller.stream,
        deleteToken: () async => calls.add('delete'),
        registerToken: (t) async => calls.add('register:$t'),
        unregisterToken: (t) async => calls.add('unregister:$t'),
        isSignedIn: () => signedIn,
      );

      await sync.syncCurrentToken();
      signedIn = true;
      token = null;
      await sync.syncCurrentToken();
      expect(calls, isEmpty);
    });

    test('registers refreshed token while signed in', () async {
      final calls = <String>[];
      final controller = StreamController<String>();
      addTearDown(controller.close);

      final sync = FcmTokenSync(
        getToken: () async => 'tok-1',
        onTokenRefresh: controller.stream,
        deleteToken: () async {},
        registerToken: (t) async => calls.add('register:$t'),
        unregisterToken: (t) async {},
        isSignedIn: () => true,
      );

      sync.listenTokenRefresh();
      controller.add('tok-2');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await sync.dispose();

      expect(calls, ['register:tok-2']);
    });

    test('revokeOnLogout calls unregister before deleteToken', () async {
      final calls = <String>[];
      final controller = StreamController<String>.broadcast();
      addTearDown(controller.close);

      final sync = FcmTokenSync(
        getToken: () async => 'tok-abc',
        onTokenRefresh: controller.stream,
        deleteToken: () async => calls.add('delete'),
        registerToken: (t) async {},
        unregisterToken: (t) async => calls.add('unregister:$t'),
        isSignedIn: () => true,
      );

      await sync.revokeOnLogout();
      expect(calls, ['unregister:tok-abc', 'delete']);
    });

    test('revokeOnLogout completes and still deletes when unregister throws or times out', () async {
      final calls = <String>[];
      final controller = StreamController<String>.broadcast();
      addTearDown(controller.close);

      final syncThrow = FcmTokenSync(
        getToken: () async => 'tok-err',
        onTokenRefresh: controller.stream,
        deleteToken: () async => calls.add('delete-after-throw'),
        registerToken: (t) async {},
        unregisterToken: (t) async => throw Exception('network down'),
        isSignedIn: () => true,
      );
      await syncThrow.revokeOnLogout();

      final syncTimeout = FcmTokenSync(
        getToken: () async => 'tok-slow',
        onTokenRefresh: controller.stream,
        deleteToken: () async => calls.add('delete-after-timeout'),
        registerToken: (t) async {},
        unregisterToken: (t) async => Completer<void>().future,
        isSignedIn: () => true,
        timeout: const Duration(milliseconds: 30),
      );
      await syncTimeout.revokeOnLogout();

      expect(calls, ['delete-after-throw', 'delete-after-timeout']);
    });
  });

  group('PushNotificationService platform & permission helpers', () {
    test('isSupportedPushPlatform enables Android and iOS on non-web only', () {
      expect(
        isSupportedPushPlatform(TargetPlatform.android, isWeb: false),
        isTrue,
      );
      expect(
        isSupportedPushPlatform(TargetPlatform.iOS, isWeb: false),
        isTrue,
      );
      expect(
        isSupportedPushPlatform(TargetPlatform.android, isWeb: true),
        isFalse,
      );
      expect(
        isSupportedPushPlatform(TargetPlatform.iOS, isWeb: true),
        isFalse,
      );
      expect(
        isSupportedPushPlatform(TargetPlatform.windows, isWeb: false),
        isFalse,
      );
    });

    test('isNotificationPermissionAuthorized accepts authorized/provisional only', () {
      expect(
        isNotificationPermissionAuthorized(AuthorizationStatus.authorized),
        isTrue,
      );
      expect(
        isNotificationPermissionAuthorized(AuthorizationStatus.provisional),
        isTrue,
      );
      expect(
        isNotificationPermissionAuthorized(AuthorizationStatus.denied),
        isFalse,
      );
      expect(
        isNotificationPermissionAuthorized(AuthorizationStatus.notDetermined),
        isFalse,
      );
    });
  });
}
