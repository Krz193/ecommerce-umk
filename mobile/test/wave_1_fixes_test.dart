import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/features/account/account_page.dart';
import 'package:mobile/features/auth/models/app_user_model.dart';
import 'package:mobile/features/auth/providers/auth_provider.dart';
import 'package:mobile/features/auth/providers/saved_accounts_provider.dart';
import 'package:mobile/features/auth/services/auth_service.dart';
import 'package:mobile/features/store/providers/store_provider.dart';
import 'package:mobile/features/store/services/store_service.dart';

class _FakeAuthService extends Fake implements AuthService {
  int deleteAccountCalls = 0;
  Future<void> Function()? onDeleteAccount;

  @override
  Future<void> deleteAccount() async {
    deleteAccountCalls += 1;
    if (onDeleteAccount != null) {
      await onDeleteAccount!();
    }
  }
}

void main() {
  final testUser = AppUserModel(
    id: 'user-1',
    fullName: 'Sari Pembeli',
    email: 'sari@example.com',
    phone: '08123456789',
    avatarUrl: null,
    role: 'buyer',
  );

  group('Wave 1 Mobile Fixes', () {
    test(
      'StoreService.storeSelectColumns excludes sensitive payout and balance columns',
      () {
        const cols = StoreService.storeSelectColumns;
        expect(cols, isNot(contains('*')));
        expect(cols, isNot(contains('payout_account_name')));
        expect(cols, isNot(contains('payout_account_number')));
        expect(cols, isNot(contains('payout_provider')));
        expect(cols, isNot(contains('balance')));
      },
    );

    testWidgets(
      'AccountPage Hapus Akun requires HAPUS confirmation, guards double-submit, and shows success SnackBar',
      (tester) async {
        final fakeAuth = _FakeAuthService();
        final deleteCompleter = Completer<void>();
        fakeAuth.onDeleteAccount = () => deleteCompleter.future;

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appUserProvider.overrideWith((ref) async => testUser),
              myStoreProvider.overrideWith((ref) async => null),
              authServiceProvider.overrideWithValue(fakeAuth),
              savedAccountsProvider.overrideWith(() => SavedAccountsNotifier()),
            ],
            child: const MaterialApp(home: AccountPage()),
          ),
        );
        await tester.pumpAndSettle();

        await tester.scrollUntilVisible(
          find.text('Hapus Akun'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();

        expect(find.text('Hapus Akun'), findsOneWidget);
        await tester.tap(find.text('Hapus Akun'));
        await tester.pumpAndSettle();

        expect(find.text('Hapus Akun Permanen?'), findsOneWidget);

        final confirmButtonFinder = find.widgetWithText(
          ElevatedButton,
          'Hapus Akun',
        );
        expect(
          tester.widget<ElevatedButton>(confirmButtonFinder).onPressed,
          isNull,
        );

        await tester.enterText(find.byType(TextField), 'hapus');
        await tester.pump();
        expect(
          tester.widget<ElevatedButton>(confirmButtonFinder).onPressed,
          isNull,
        );

        await tester.enterText(find.byType(TextField), 'HAPUS');
        await tester.pump();
        expect(
          tester.widget<ElevatedButton>(confirmButtonFinder).onPressed,
          isNotNull,
        );

        await tester.tap(confirmButtonFinder);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(fakeAuth.deleteAccountCalls, 1);
        expect(find.text('Menghapus akun...'), findsOneWidget);

        // Tapping tile again while loading must be ignored (double-submit guard)
        await tester.tap(find.text('Hapus Akun'));
        await tester.pump();
        expect(fakeAuth.deleteAccountCalls, 1);

        deleteCompleter.complete();
        await tester.pumpAndSettle();

        expect(find.text('Akun Anda berhasil dihapus.'), findsOneWidget);
      },
    );

    testWidgets(
      'AccountPage Hapus Akun displays SnackBar error when deletion fails (e.g. 409 active orders)',
      (tester) async {
        final fakeAuth = _FakeAuthService()
          ..onDeleteAccount = () async {
            throw Exception(
              'Akun tidak dapat dihapus karena masih memiliki pesanan atau transaksi aktif.',
            );
          };

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appUserProvider.overrideWith((ref) async => testUser),
              myStoreProvider.overrideWith((ref) async => null),
              authServiceProvider.overrideWithValue(fakeAuth),
            ],
            child: const MaterialApp(home: AccountPage()),
          ),
        );
        await tester.pumpAndSettle();

        await tester.scrollUntilVisible(
          find.text('Hapus Akun'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Hapus Akun'));
        await tester.pumpAndSettle();

        await tester.enterText(find.byType(TextField), 'HAPUS');
        await tester.pump();

        await tester.tap(find.widgetWithText(ElevatedButton, 'Hapus Akun'));
        await tester.pumpAndSettle();

        expect(
          find.text(
            'Akun tidak dapat dihapus karena masih memiliki pesanan atau transaksi aktif.',
          ),
          findsOneWidget,
        );
        expect(find.text('Menghapus akun...'), findsNothing);
      },
    );
  });
}
