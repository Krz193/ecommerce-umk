import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mobile/core/router/app_router.dart';
import 'package:mobile/core/router/customer_shell.dart';
import 'package:mobile/features/assistant/models/store_content_model.dart';
import 'package:mobile/features/assistant/screens/store_content_form_page.dart';
import 'package:mobile/features/donation/services/buyer_donation_service.dart';
import 'package:mobile/features/voucher/services/voucher_service.dart';

void main() {
  group('Donation Deep Links & HTTPS URLs (#3)', () {
    test('buildDonationPageLink returns HTTPS /donate URL when base is valid', () {
      final link = buildDonationPageLink(
        storeId: 'store-1',
        contentId: 'cnt-2',
        webBaseUrl: 'https://umk.example.com/',
      );
      expect(link, 'https://umk.example.com/donate?storeId=store-1&contentId=cnt-2');

      final subPathLink = buildDonationPageLink(
        storeId: 'store-1',
        webBaseUrl: 'https://umk.example.com/app/',
      );
      expect(subPathLink, 'https://umk.example.com/app/donate?storeId=store-1');
    });

    test('buildDonationPageLink falls back to umk://donations/pay when base is empty or invalid', () {
      expect(
        buildDonationPageLink(storeId: 'store-1', contentId: 'cnt-2', webBaseUrl: ''),
        'umk://donations/pay?storeId=store-1&contentId=cnt-2',
      );
      expect(
        buildDonationPageLink(storeId: 'store-1', webBaseUrl: 'ftp://invalid.host'),
        'umk://donations/pay?storeId=store-1',
      );
    });

    test('extractInternalDonationRoute parses HTTPS /donate and umk://donations/pay links', () {
      expect(
        extractInternalDonationRoute(
          'Dukung toko di https://umk.example.com/donate?storeId=s1&contentId=c1.',
        ),
        '/donations/pay?storeId=s1&contentId=c1',
      );
      expect(
        extractInternalDonationRoute(
          'Link aplikasi: umk://donations/pay?storeId=s2&contentId=c2!',
        ),
        '/donations/pay?storeId=s2&contentId=c2',
      );
      expect(
        extractInternalDonationRoute('https://umk.example.com/donate-now?storeId=s3'),
        isNull,
      );
      expect(
        extractInternalDonationRoute('https://instagram.com/p/abc'),
        isNull,
      );
    });

    test('normalizeDonationDeepLink normalizes /donate and /pay when storeId is present', () {
      expect(
        normalizeDonationDeepLink(
          Uri.parse('https://umk.example.com/donate?storeId=s1&contentId=c1'),
        ),
        '/donations/pay?storeId=s1&contentId=c1',
      );
      expect(
        normalizeDonationDeepLink(
          Uri.parse('umk://donations/pay?storeId=s2'),
        ),
        '/donations/pay?storeId=s2',
      );
      expect(
        normalizeDonationDeepLink(Uri.parse('https://umk.example.com/donate')),
        isNull,
      );
      expect(
        normalizeDonationDeepLink(Uri.parse('https://umk.example.com/home?storeId=s1')),
        isNull,
      );
    });
  });

  group('Voucher Edit Lock Logic (#2)', () {
    test('buildVoucherUpdatePayload omits immutable fields when usedCount > 0', () {
      final endDate = DateTime(2027, 1, 10, 23, 59, 59);
      final payload = buildVoucherUpdatePayload(
        usedCount: 2,
        code: 'HACKED-CODE',
        title: 'Promo Diperpanjang',
        scope: 'order',
        applicableProductIds: const ['prod-1'],
        discountType: 'percentage',
        discountValue: 99,
        maxDiscount: 500000,
        minPurchase: 0,
        startDate: DateTime(2026, 1, 1),
        endDate: endDate,
        usageLimit: 5,
        isActive: false,
        updatedAt: DateTime(2026, 12, 21),
      );

      expect(payload['title'], 'Promo Diperpanjang');
      expect(payload['end_date'], endDate.toIso8601String());
      expect(payload['usage_limit'], 5);
      expect(payload['is_active'], isFalse);
      expect(payload['applicable_product_ids'], ['prod-1']);

      expect(payload.containsKey('code'), isFalse);
      expect(payload.containsKey('scope'), isFalse);
      expect(payload.containsKey('discount_type'), isFalse);
      expect(payload.containsKey('discount_value'), isFalse);
      expect(payload.containsKey('max_discount'), isFalse);
      expect(payload.containsKey('min_purchase'), isFalse);
      expect(payload.containsKey('start_date'), isFalse);
    });

    test('buildVoucherUpdatePayload rejects usageLimit below usedCount', () {
      expect(
        () => buildVoucherUpdatePayload(
          usedCount: 3,
          title: 'Promo',
          usageLimit: 2,
          isActive: true,
        ),
        throwsArgumentError,
      );
    });

    test('buildVoucherUpdatePayload includes all fields when usedCount == 0', () {
      final startDate = DateTime(2026, 12, 25);
      final endDate = DateTime(2027, 1, 5);
      final payload = buildVoucherUpdatePayload(
        usedCount: 0,
        code: 'baru2027',
        title: 'Promo Awal Tahun',
        scope: 'product',
        applicableProductIds: const ['prod-1', 'prod-2'],
        discountType: 'percentage',
        discountValue: 15,
        maxDiscount: 25000,
        minPurchase: 50000,
        startDate: startDate,
        endDate: endDate,
        usageLimit: 10,
        isActive: true,
        updatedAt: DateTime(2026, 12, 21),
      );

      expect(payload['code'], 'BARU2027');
      expect(payload['scope'], 'product');
      expect(payload['applicable_product_ids'], ['prod-1', 'prod-2']);
      expect(payload['discount_type'], 'percentage');
      expect(payload['discount_value'], 15);
      expect(payload['max_discount'], 25000);
      expect(payload['min_purchase'], 50000);
      expect(payload['start_date'], startDate.toIso8601String());
      expect(payload['end_date'], endDate.toIso8601String());
      expect(payload['usage_limit'], 10);
      expect(payload['is_active'], isTrue);
    });
  });

  group('StoreContentModel Sync Fields (#4)', () {
    test('parses last_synced_at, sync_status, sync_error and maps labels', () {
      final synced = StoreContentModel.fromMap({
        'id': 'c1',
        'store_id': 's1',
        'created_by': 'u1',
        'title': 'Reel Produk',
        'sync_status': 'synced',
        'last_synced_at': '2026-12-21T06:00:00Z',
        'created_at': '2026-12-20T06:00:00Z',
        'updated_at': '2026-12-21T06:00:00Z',
      });
      expect(synced.syncStatus, 'synced');
      expect(synced.syncStatusLabel, 'Tersinkron');
      expect(synced.lastSyncedAt, isNotNull);
      expect(synced.syncError, isNull);

      final pending = StoreContentModel.fromMap({
        'id': 'c2',
        'store_id': 's1',
        'created_by': 'u1',
        'title': 'Postingan Baru',
        'created_at': '2026-12-20T06:00:00Z',
        'updated_at': '2026-12-20T06:00:00Z',
      });
      expect(pending.syncStatus, 'pending');
      expect(pending.syncStatusLabel, 'Menunggu API');

      final unsupported = StoreContentModel.fromMap({
        'id': 'c3',
        'store_id': 's1',
        'created_by': 'u1',
        'title': 'WA Status',
        'sync_status': 'unsupported',
        'sync_error': 'WhatsApp tidak mendukung API',
        'created_at': '2026-12-20T06:00:00Z',
        'updated_at': '2026-12-20T06:00:00Z',
      });
      expect(unsupported.syncStatusLabel, 'Tidak Didukung');
      expect(unsupported.syncError, 'WhatsApp tidak mendukung API');

      final failed = StoreContentModel.fromMap({
        'id': 'c4',
        'store_id': 's1',
        'created_by': 'u1',
        'title': 'IG Post',
        'sync_status': 'failed',
        'created_at': '2026-12-20T06:00:00Z',
        'updated_at': '2026-12-20T06:00:00Z',
      });
      expect(failed.syncStatusLabel, 'Gagal');
    });

    test('detectSocialPlatformFromUrl detects supported social platforms', () {
      expect(
        detectSocialPlatformFromUrl('https://www.youtube.com/watch?v=dQw4w9WgXcQ'),
        'youtube',
      );
      expect(
        detectSocialPlatformFromUrl('https://youtube.com/shorts/abc12345678'),
        'youtube',
      );
      expect(detectSocialPlatformFromUrl('https://youtu.be/dQw4w9WgXcQ'), 'youtube');
      expect(
        detectSocialPlatformFromUrl('https://www.instagram.com/reel/ClAO6QDKwfO/'),
        'instagram',
      );
      expect(
        detectSocialPlatformFromUrl('https://vt.tiktok.com/ZS123456/'),
        'tiktok',
      );
      expect(
        detectSocialPlatformFromUrl('https://www.facebook.com/watch/?v=12345'),
        'facebook',
      );
      expect(detectSocialPlatformFromUrl('https://fb.watch/abc123/'), 'facebook');
      expect(detectSocialPlatformFromUrl('https://wa.me/628123456789'), 'whatsapp');
      expect(
        detectSocialPlatformFromUrl('https://shopee.co.id/product/123'),
        isNull,
      );
      expect(
        detectSocialPlatformFromUrl('https://evil-youtube.com/watch?v=123'),
        isNull,
      );
    });
  });

  group('CustomerShell Back Button Handling (#5)', () {
    testWidgets('pressing back on /orders navigates to /home instead of popping', (tester) async {
      final router = GoRouter(
        initialLocation: '/orders',
        routes: [
          ShellRoute(
            builder: (context, state, child) => CustomerShell(child: child),
            routes: [
              GoRoute(
                path: '/home',
                builder: (context, state) => const Text('HOME_PAGE'),
              ),
              GoRoute(
                path: '/orders',
                builder: (context, state) => const Text('ORDERS_PAGE'),
              ),
              GoRoute(
                path: '/account',
                builder: (context, state) => const Text('ACCOUNT_PAGE'),
              ),
            ],
          ),
        ],
      );

      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.pumpAndSettle();

      expect(find.text('ORDERS_PAGE'), findsOneWidget);
      final navBar = tester.widget<NavigationBar>(find.byType(NavigationBar));
      final shellPopScopeFinder = find.descendant(
        of: find.byType(CustomerShell),
        matching: find.byWidgetPredicate((w) => w is PopScope),
      );
      expect(navBar.selectedIndex, 1);
      expect(tester.widget<PopScope>(shellPopScopeFinder.first).canPop, isFalse);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      expect(find.text('HOME_PAGE'), findsOneWidget);
      expect(tester.widget<PopScope>(shellPopScopeFinder.first).canPop, isTrue);
    });
  });
}
