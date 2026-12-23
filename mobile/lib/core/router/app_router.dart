import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:mobile/core/config/supabase_provider.dart';
import 'package:mobile/core/router/customer_shell.dart';
import 'package:mobile/core/router/router_refresh_stream.dart';
import 'package:mobile/features/account/account_page.dart';
import 'package:mobile/features/account/change_password_page.dart';
import 'package:mobile/features/account/edit_profile_page.dart';
import 'package:mobile/features/address/address_form_page.dart';
import 'package:mobile/features/address/address_list_page.dart';
import 'package:mobile/features/assistant/models/store_content_model.dart';
import 'package:mobile/features/assistant/screens/assistance_log_page.dart';
import 'package:mobile/features/assistant/screens/assistant_dashboard_page.dart';
import 'package:mobile/features/assistant/screens/assistant_donations_page.dart';
import 'package:mobile/features/assistant/screens/assistant_profile_page.dart';
import 'package:mobile/features/assistant/screens/store_content_form_page.dart';
import 'package:mobile/features/assistant/screens/store_content_list_page.dart';
import 'package:mobile/features/auth/login_page.dart';
import 'package:mobile/features/auth/register_page.dart';
import 'package:mobile/features/cart/cart_page.dart';
import 'package:mobile/features/donation/screens/buyer_donations_page.dart';
import 'package:mobile/features/donation/screens/donation_payment_page.dart';
import 'package:mobile/features/donation/services/buyer_donation_service.dart';
import 'package:mobile/features/feedback/screens/feedback_page.dart';
import 'package:mobile/features/flash_sale/screens/seller_flash_sale_page.dart';
import 'package:mobile/features/home/home_page.dart';
import 'package:mobile/features/logistics/logistics_partner_dashboard_page.dart';
import 'package:mobile/features/notification/screens/notification_list_page.dart';
import 'package:mobile/features/order/order_detail_page.dart';
import 'package:mobile/features/order/orders_page.dart';
import 'package:mobile/features/order/seller_order_detail_page.dart';
import 'package:mobile/features/order/seller_orders_page.dart';
import 'package:mobile/features/payment/payment_page.dart';
import 'package:mobile/features/product/product_detail_page.dart';
import 'package:mobile/features/product/seller_create_product_page.dart';
import 'package:mobile/features/product/seller_edit_product_page.dart';
import 'package:mobile/features/product/seller_products_page.dart';
import 'package:mobile/features/store/models/store_model.dart';
import 'package:mobile/features/store/seller_buyer_carts_page.dart';
import 'package:mobile/features/store/seller_edit_store_page.dart';
import 'package:mobile/features/store/seller_local_shipping_page.dart';
import 'package:mobile/features/store/seller_onboarding_page.dart';
import 'package:mobile/features/store/seller_recommendations_page.dart';
import 'package:mobile/features/store/seller_reviews_page.dart';
import 'package:mobile/features/store/seller_store_dashboard_page.dart';
import 'package:mobile/features/store/store_public_page.dart';
import 'package:mobile/features/training/screens/training_list_page.dart';
import 'package:mobile/features/voucher/screens/seller_voucher_list_page.dart';

String? _cachedRouterUserId;
String? _cachedRouterRole;
DateTime? _cachedRouterRoleFetchedAt;
const Duration _routerRoleCacheTtl = Duration(minutes: 5);

void clearRouterRoleCache() {
  _cachedRouterUserId = null;
  _cachedRouterRole = null;
  _cachedRouterRoleFetchedAt = null;
}

bool _isRouterRoleCacheValid(String userId, {DateTime? now}) {
  if (_cachedRouterUserId != userId ||
      _cachedRouterRole == null ||
      _cachedRouterRoleFetchedAt == null) {
    return false;
  }
  final current = now ?? DateTime.now();
  return current.difference(_cachedRouterRoleFetchedAt!) < _routerRoleCacheTtl;
}

@visibleForTesting
void setRouterRoleCacheForTest({
  required String userId,
  required String role,
  required DateTime fetchedAt,
}) {
  _cachedRouterUserId = userId;
  _cachedRouterRole = role;
  _cachedRouterRoleFetchedAt = fetchedAt;
}

@visibleForTesting
String? getCachedRouterRoleForTest(String userId, {DateTime? now}) {
  return _isRouterRoleCacheValid(userId, now: now) ? _cachedRouterRole : null;
}

bool _isRoleAllowedForLocation(String location, String? role) {
  if (role == 'admin') return true;

  if (location == '/logistics/ekspedisi') {
    return role == 'ekspedisi';
  }
  if (location == '/logistics/ojek') {
    return role == 'ojek';
  }
  if (location.startsWith('/assistant')) {
    return role == 'assistant';
  }
  if (location == '/seller/onboarding') {
    return role == 'buyer' || role == 'seller';
  }
  if (location.startsWith('/seller')) {
    return role == 'seller' || role == 'assistant';
  }

  return true;
}

Future<String?> _resolveUserRole(String userId, {bool forceRefresh = false}) async {
  if (!forceRefresh && _isRouterRoleCacheValid(userId)) {
    return _cachedRouterRole;
  }

  try {
    final row = await supabase
        .from('users')
        .select('role')
        .eq('id', userId)
        .maybeSingle();
    final role = row?['role']?.toString();
    _cachedRouterUserId = userId;
    _cachedRouterRole = role;
    _cachedRouterRoleFetchedAt = DateTime.now();
    return role;
  } catch (_) {
    return _isRouterRoleCacheValid(userId) ? _cachedRouterRole : null;
  }
}

String? _pendingDeepLinkLocation;

@visibleForTesting
void clearPendingDeepLink() {
  _pendingDeepLinkLocation = null;
}

@visibleForTesting
String? resolveDonationAuthRedirect({
  required bool isLoggedIn,
  required String matchedLocation,
  required Uri uri,
}) {
  final isAuthRoute = matchedLocation == '/login' || matchedLocation == '/register';
  final normalizedDonation = normalizeDonationDeepLink(uri);
  final donationTarget = normalizedDonation ??
      (uri.path == '/donations/pay' &&
              uri.queryParameters['storeId']?.trim().isNotEmpty == true
          ? Uri(
              path: '/donations/pay',
              queryParameters: uri.queryParameters,
            ).toString()
          : null);

  if (matchedLocation == '/') {
    return isLoggedIn ? '/home' : '/login';
  }

  if (!isLoggedIn && !isAuthRoute) {
    if (donationTarget != null) {
      _pendingDeepLinkLocation = donationTarget;
    }
    return '/login';
  }

  if (isLoggedIn && isAuthRoute) {
    final pendingTarget = _pendingDeepLinkLocation;
    if (pendingTarget != null) {
      _pendingDeepLinkLocation = null;
      return pendingTarget;
    }
    return '/home';
  }

  if (isLoggedIn && normalizedDonation != null) {
    return normalizedDonation;
  }

  return null;
}

@visibleForTesting
String? normalizeDonationDeepLink(Uri uri) {
  final hasStoreId = uri.queryParameters['storeId']?.trim().isNotEmpty == true;
  if (hasStoreId && (uri.path == '/donate' || uri.path == '/pay')) {
    return Uri(
      path: '/donations/pay',
      queryParameters: uri.queryParameters,
    ).toString();
  }
  return null;
}

@visibleForTesting
class RouteBackFallbackScope extends StatelessWidget {
  final String fallbackLocation;
  final Widget child;

  const RouteBackFallbackScope({
    super.key,
    required this.fallbackLocation,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final canPop = context.canPop();
    return PopScope(
      canPop: canPop,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          context.go(fallbackLocation);
        }
      },
      child: child,
    );
  }
}

final appRouter = GoRouter(
  initialLocation: '/login',

  refreshListenable: RouterRefreshStream(supabase.auth.onAuthStateChange),

  redirect: (context, state) async {
    final session = supabase.auth.currentSession;

    final isLoggedIn = session != null;

    if (!isLoggedIn) {
      clearRouterRoleCache();
    }

    final loc = state.matchedLocation;

    final donationRedirect = resolveDonationAuthRedirect(
      isLoggedIn: isLoggedIn,
      matchedLocation: loc,
      uri: state.uri,
    );
    if (donationRedirect != null) {
      return donationRedirect;
    }

    final requiresRoleCheck =
        loc.startsWith('/logistics') ||
        loc.startsWith('/assistant') ||
        loc.startsWith('/seller');

    if (isLoggedIn && requiresRoleCheck) {
      var role = await _resolveUserRole(session.user.id);
      if (!_isRoleAllowedForLocation(loc, role)) {
        // Re-fetch once in case user just completed legitimate role onboarding
        role = await _resolveUserRole(session.user.id, forceRefresh: true);
        if (!_isRoleAllowedForLocation(loc, role)) {
          return '/home';
        }
      }
    }

    return null;
  },

  routes: [
    GoRoute(path: '/login', builder: (context, state) => const LoginPage()),

    GoRoute(
      path: '/register',
      builder: (context, state) {
        return const RouteBackFallbackScope(
          fallbackLocation: '/login',
          child: RegisterPage(),
        );
      },
    ),

    ShellRoute(
      builder: (context, state, child) {
        return CustomerShell(child: child);
      },
      routes: [
        GoRoute(path: '/home', builder: (context, state) => const HomePage()),

        GoRoute(
          path: '/orders',
          builder: (context, state) {
            return const OrdersPage();
          },
        ),

        GoRoute(
          path: '/account',
          builder: (context, state) {
            return const AccountPage();
          },
        ),

        GoRoute(
          path: '/account/edit',
          builder: (context, state) {
            return const EditProfilePage();
          },
        ),

        GoRoute(
          path: '/account/change-password',
          builder: (context, state) {
            return const ChangePasswordPage();
          },
        ),

        GoRoute(
          path: '/feedback',
          builder: (context, state) {
            return const FeedbackPage();
          },
        ),
      ],
    ),

    GoRoute(
      path: '/donations',
      builder: (context, state) => const RouteBackFallbackScope(
        fallbackLocation: '/home',
        child: BuyerDonationsPage(),
      ),
    ),
    GoRoute(
      path: '/donations/pay',
      builder: (context, state) {
        final qp = state.uri.queryParameters;
        final initialDonation = state.extra is BuyerDonationRecord
            ? state.extra as BuyerDonationRecord
            : null;
        return DonationPaymentPage(
          storeId: qp['storeId'] ?? initialDonation?.storeId ?? '',
          storeName: qp['storeName'] ?? initialDonation?.storeName,
          contentId: qp['contentId'] ?? initialDonation?.contentId,
          contentTitle: qp['contentTitle'] ?? initialDonation?.contentTitle,
          donationId: qp['donationId'] ?? initialDonation?.id,
          editMode: qp['edit'] == '1',
          initialDonation: initialDonation,
        );
      },
    ),

    GoRoute(
      path: '/cart',
      builder: (context, state) => const RouteBackFallbackScope(
        fallbackLocation: '/home',
        child: CartPage(),
      ),
    ),

    GoRoute(
      path: '/products/:id',
      builder: (context, state) {
        final productId = state.pathParameters['id']!;
        return ProductDetailPage(productId: productId);
      },
    ),

    GoRoute(
      path: '/stores/:id',
      builder: (context, state) {
        final storeId = state.pathParameters['id']!;
        return StorePublicPage(storeId: storeId);
      },
    ),

    GoRoute(
      path: '/addresses',
      builder: (context, state) {
        return const AddressListPage();
      },
    ),

    GoRoute(
      path: '/addresses/create',
      builder: (context, state) {
        return const AddressFormPage();
      },
    ),

    GoRoute(
      path: '/addresses/:id/edit',
      builder: (context, state) {
        final addressId = state.pathParameters['id']!;
        return AddressFormPage(addressId: addressId);
      },
    ),

    GoRoute(
      path: '/edit-profile',
      builder: (context, state) => const EditProfilePage(),
    ),

    GoRoute(
      path: '/seller/edit-store',
      builder: (context, state) {
        final store = state.extra is StoreModel ? state.extra as StoreModel : null;
        if (store == null) {
          return Scaffold(
            appBar: AppBar(title: const Text('Edit Toko')),
            body: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('Data toko tidak ditemukan.'),
                  const SizedBox(height: 12),
                  ElevatedButton(
                    onPressed: () => context.go('/seller/store'),
                    child: const Text('Kembali ke Toko'),
                  ),
                ],
              ),
            ),
          );
        }
        return SellerEditStorePage(store: store);
      },
    ),

    GoRoute(
      path: '/seller/onboarding',
      builder: (context, state) {
        return const RouteBackFallbackScope(
          fallbackLocation: '/account',
          child: SellerOnboardingPage(),
        );
      },
    ),

    GoRoute(
      path: '/seller/store',
      builder: (context, state) {
        return const RouteBackFallbackScope(
          fallbackLocation: '/account',
          child: SellerStoreDashboardPage(),
        );
      },
    ),

    GoRoute(
      path: '/seller/reports',
      builder: (context, state) {
        return const SellerStoreReportsPage();
      },
    ),

    GoRoute(
      path: '/seller/buyer-carts',
      builder: (context, state) {
        final storeId = state.uri.queryParameters['storeId'];
        return SellerBuyerCartsPage(storeId: storeId);
      },
    ),

    GoRoute(
      path: '/seller/recommendations',
      builder: (context, state) {
        final storeId = state.uri.queryParameters['storeId'];
        return SellerRecommendationsPage(storeId: storeId);
      },
    ),

    GoRoute(
      path: '/seller/vouchers',
      builder: (context, state) {
        final storeId = state.uri.queryParameters['storeId'];
        return SellerVoucherListPage(storeId: storeId);
      },
    ),

    GoRoute(
      path: '/seller/flash-sales',
      builder: (context, state) {
        final storeId = state.uri.queryParameters['storeId'];
        return SellerFlashSalePage(storeId: storeId);
      },
    ),

    GoRoute(
      path: '/seller/local-shipping',
      builder: (context, state) {
        final storeId = state.uri.queryParameters['storeId'];
        return SellerLocalShippingPage(storeId: storeId);
      },
    ),

    GoRoute(
      path: '/notifications',
      builder: (context, state) => const NotificationListPage(),
    ),

    GoRoute(
      path: '/seller/content-monitoring',
      builder: (context, state) {
        final storeId = state.uri.queryParameters['storeId'] ?? '';
        final storeName = state.uri.queryParameters['storeName'];
        return StoreContentListPage(
          storeId: storeId,
          storeName: storeName,
          isReadOnly: true,
        );
      },
    ),

    GoRoute(
      path: '/seller/products',
      builder: (context, state) {
        return const RouteBackFallbackScope(
          fallbackLocation: '/seller/store',
          child: SellerProductsPage(),
        );
      },
    ),

    GoRoute(
      path: '/seller/products/create',
      builder: (context, state) {
        return const SellerCreateProductPage();
      },
    ),

    GoRoute(
      path: '/seller/products/:id/edit',
      builder: (context, state) {
        final productId = state.pathParameters['id']!;
        return SellerEditProductPage(productId: productId);
      },
    ),

    GoRoute(
      path: '/seller/orders',
      builder: (context, state) {
        return const SellerOrdersPage();
      },
    ),

    GoRoute(
      path: '/seller/orders/:id',
      builder: (context, state) {
        final orderId = state.pathParameters['id']!;
        return SellerOrderDetailPage(orderId: orderId);
      },
    ),

    GoRoute(
      path: '/seller/reviews',
      builder: (context, state) {
        return const SellerReviewsPage();
      },
    ),

    GoRoute(
      path: '/orders/:id',
      builder: (context, state) {
        final orderId = state.pathParameters['id']!;
        return RouteBackFallbackScope(
          fallbackLocation: '/orders',
          child: OrderDetailPage(orderId: orderId),
        );
      },
    ),

    GoRoute(
      path: '/store/:id',
      builder: (context, state) {
        final storeId = state.pathParameters['id']!;
        return StorePublicPage(storeId: storeId);
      },
    ),

    GoRoute(
      path: '/payment',
      builder: (context, state) {
        final extra = state.extra;
        if (extra is! Map<String, dynamic> ||
            extra['order'] is! Map<String, dynamic> ||
            extra['payment'] is! Map<String, dynamic> ||
            extra['midtrans'] is! Map<String, dynamic>) {
          return Scaffold(
            appBar: AppBar(title: const Text('Pembayaran')),
            body: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('Sesi pembayaran tidak ditemukan.'),
                  const SizedBox(height: 12),
                  ElevatedButton(
                    onPressed: () => context.go('/orders'),
                    child: const Text('Lihat Pesanan'),
                  ),
                ],
              ),
            ),
          );
        }
        return PaymentPage(
          order: extra['order'] as Map<String, dynamic>,
          payment: extra['payment'] as Map<String, dynamic>,
          midtrans: extra['midtrans'] as Map<String, dynamic>,
        );
      },
    ),

    GoRoute(
      path: '/assistant/dashboard',
      builder: (context, state) => const AssistantDashboardPage(),
    ),
    GoRoute(
      path: '/assistant/donations',
      builder: (context, state) {
        final storeId = state.uri.queryParameters['storeId'];
        return AssistantDonationsPage(storeId: storeId);
      },
    ),
    GoRoute(
      path: '/assistant/profile',
      builder: (context, state) => const AssistantProfilePage(),
    ),
    GoRoute(
      path: '/assistant/logs',
      builder: (context, state) {
        final storeId = state.uri.queryParameters['storeId'];
        return AssistanceLogPage(storeId: storeId);
      },
    ),
    GoRoute(
      path: '/assistant/contents',
      builder: (context, state) {
        final storeId = state.uri.queryParameters['storeId'] ?? '';
        final storeName = state.uri.queryParameters['storeName'];
        return StoreContentListPage(storeId: storeId, storeName: storeName);
      },
    ),
    GoRoute(
      path: '/assistant/contents/create',
      builder: (context, state) {
        final storeId = state.uri.queryParameters['storeId'] ?? '';
        return StoreContentFormPage(storeId: storeId);
      },
    ),
    GoRoute(
      path: '/assistant/contents/edit/:id',
      builder: (context, state) {
        final storeId = state.uri.queryParameters['storeId'] ?? '';
        final existingContent = state.extra is StoreContentModel
            ? state.extra as StoreContentModel
            : null;
        return StoreContentFormPage(
          storeId: storeId,
          existingContent: existingContent,
        );
      },
    ),
    GoRoute(
      path: '/trainings',
      builder: (context, state) => const TrainingListPage(),
    ),
    GoRoute(
      path: '/logistics/ekspedisi',
      builder: (context, state) =>
          const LogisticsPartnerDashboardPage(partnerMode: 'ekspedisi'),
    ),
    GoRoute(
      path: '/logistics/ojek',
      builder: (context, state) =>
          const LogisticsPartnerDashboardPage(partnerMode: 'ojek'),
    ),
  ],
);
