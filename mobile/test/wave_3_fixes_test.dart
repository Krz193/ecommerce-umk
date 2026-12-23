import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/core/router/app_router.dart';
import 'package:mobile/features/product/models/category_model.dart';
import 'package:mobile/features/product/providers/category_provider.dart';
import 'package:mobile/features/product/seller_create_product_page.dart';
import 'package:mobile/features/store/models/store_model.dart';
import 'package:mobile/features/store/providers/store_provider.dart';
import 'package:mobile/features/store/seller_edit_store_page.dart';
import 'package:mobile/features/store/seller_onboarding_page.dart';
import 'package:mobile/main.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  group('Wave 3 Low Fixes', () {
    tearDown(() {
      clearRouterRoleCache();
    });

    test('router role cache expires after 5-minute TTL and clears on auth change', () {
      final fetchedAt = DateTime(2026, 12, 10, 5, 0, 0);
      setRouterRoleCacheForTest(
        userId: 'user-1',
        role: 'seller',
        fetchedAt: fetchedAt,
      );

      expect(
        getCachedRouterRoleForTest(
          'user-1',
          now: fetchedAt.add(const Duration(minutes: 4, seconds: 59)),
        ),
        'seller',
      );
      expect(
        getCachedRouterRoleForTest(
          'user-1',
          now: fetchedAt.add(const Duration(minutes: 5)),
        ),
        isNull,
      );

      clearRouterRoleCache();
      expect(
        getCachedRouterRoleForTest(
          'user-1',
          now: fetchedAt.add(const Duration(seconds: 10)),
        ),
        isNull,
      );

      expect(
        shouldClearRouterRoleCacheOnAuthChange(AuthChangeEvent.tokenRefreshed),
        isTrue,
      );
      expect(
        shouldClearRouterRoleCacheOnAuthChange(AuthChangeEvent.userUpdated),
        isTrue,
      );
      expect(
        shouldClearRouterRoleCacheOnAuthChange(AuthChangeEvent.initialSession),
        isFalse,
      );
      expect(
        shouldInvalidateOnAuthChange(
          event: AuthChangeEvent.tokenRefreshed,
          previousUserId: 'user-1',
          nextUserId: 'user-1',
        ),
        isFalse,
      );
    });

    testWidgets(
      'SellerCreateProductPage rejects >19-digit price/stock/weight without FormatException',
      (tester) async {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              categoriesProvider.overrideWith(
                (ref) async => [
                  CategoryModel(
                    id: 'cat-1',
                    name: 'Makanan',
                    slug: 'makanan',
                  ),
                ],
              ),
            ],
            child: const MaterialApp(home: SellerCreateProductPage()),
          ),
        );
        await tester.pumpAndSettle();

        const over19Digits = '99999999999999999999';
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Nama Produk'),
          'Keripik',
        );
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Harga Jual (Rp)'),
          over19Digits,
        );
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Jumlah Stok Awal'),
          over19Digits,
        );
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Berat Produk (gram)'),
          over19Digits,
        );

        final submitFinder = find.text('Simpan Draf & Lanjut ke Foto');
        await tester.ensureVisible(submitFinder);
        await tester.tap(submitFinder);
        await tester.pumpAndSettle();

        expect(
          find.text('Harga tidak valid (maksimal Rp 1.000.000.000)'),
          findsOneWidget,
        );
        expect(find.text('Stok tidak valid (maksimal 1.000.000)'), findsOneWidget);
        expect(
          find.text('Berat produk tidak valid (maksimal 1.000.000 gram)'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'SellerEditStorePage enforces 5-digit postal code',
      (tester) async {
        final store = StoreModel(
          id: 'store-1',
          ownerId: 'owner-1',
          name: 'Toko Uji',
          slug: 'toko-uji',
          description: 'Deskripsi',
          phone: '08123456789',
          address: 'Jl. Uji No. 1',
          biteshipAreaId: 'ID-AREA-1',
          province: 'Bali',
          city: 'Denpasar',
          district: 'Denpasar Selatan',
          postalCode: '80227',
          status: 'active',
        );

        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(home: SellerEditStorePage(store: store)),
          ),
        );
        await tester.pumpAndSettle();

        final editPostalField = find.widgetWithText(
          TextFormField,
          'Kode Pos Toko',
        );
        await tester.ensureVisible(editPostalField);
        await tester.pumpAndSettle();
        await tester.enterText(editPostalField, '');
        await tester.enterText(editPostalField, '12a3456');
        await tester.pump();
        expect(
          tester.widget<TextFormField>(editPostalField).controller!.text,
          '12345',
        );

        await tester.enterText(editPostalField, '123');
        final saveStoreBtn = find.text('Simpan Perubahan Toko');
        await tester.ensureVisible(saveStoreBtn);
        await tester.tap(saveStoreBtn);
        await tester.pumpAndSettle();
        expect(
          find.text('Kode pos harus terdiri dari 5 digit angka'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'SellerOnboardingPage enforces 5-digit postal code',
      (tester) async {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              myStoreProvider.overrideWith((ref) async => null),
            ],
            child: const MaterialApp(home: SellerOnboardingPage()),
          ),
        );
        await tester.pumpAndSettle();

        final onboardingPostalField = find.widgetWithText(
          TextFormField,
          'Kode Pos',
        );
        await tester.ensureVisible(onboardingPostalField);
        await tester.pumpAndSettle();
        await tester.enterText(onboardingPostalField, '98x7654');
        await tester.pump();
        expect(
          tester.widget<TextFormField>(onboardingPostalField).controller!.text,
          '98765',
        );

        await tester.enterText(onboardingPostalField, '987');
        final submitOnboardingBtn = find.text('Buka Toko');
        await tester.ensureVisible(submitOnboardingBtn);
        await tester.tap(submitOnboardingBtn);
        await tester.pumpAndSettle();
        expect(
          find.text('Kode pos harus terdiri dari 5 digit angka'),
          findsOneWidget,
        );
      },
    );
  });
}
