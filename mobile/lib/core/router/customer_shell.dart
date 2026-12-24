import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:mobile/core/theme/app_colors.dart';

class CustomerShell extends StatelessWidget {
  final Widget child;

  const CustomerShell({super.key, required this.child});

  static const tabs = [
    _CustomerTab(
      label: 'Beranda',
      icon: Icons.home_outlined,
      activeIcon: Icons.home,
      path: '/home',
    ),
    _CustomerTab(
      label: 'Pesanan',
      icon: Icons.receipt_long_outlined,
      activeIcon: Icons.receipt_long,
      path: '/orders',
    ),
    _CustomerTab(
      label: 'Akun',
      icon: Icons.person_outline,
      activeIcon: Icons.person,
      path: '/account',
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final location = GoRouterState.of(context).matchedLocation;
    final currentIndex = selectedIndex(context);
    final isHome = location == '/home';

    return PopScope(
      canPop: isHome,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (context.canPop()) {
          context.pop();
          return;
        }
        if (location.startsWith('/account/')) {
          context.go('/account');
          return;
        }
        context.go('/home');
      },
      child: Scaffold(
        body: child,
        bottomNavigationBar: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(32),
                border: Border.all(color: AppColors.border),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.08),
                    blurRadius: 20,
                    offset: const Offset(0, 8),
                  ),
                ],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(32),
                child: NavigationBar(
                  selectedIndex: currentIndex,
                  onDestinationSelected: (index) {
                    final tab = tabs[index];

                    if (index == currentIndex) {
                      return;
                    }

                    context.go(tab.path);
                  },
                  destinations: tabs.map((tab) {
                    return NavigationDestination(
                      icon: Icon(tab.icon),
                      selectedIcon: Icon(tab.activeIcon),
                      label: tab.label,
                    );
                  }).toList(),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  int selectedIndex(BuildContext context) {
    final location = GoRouterState.of(context).matchedLocation;

    if (location.startsWith('/orders')) {
      return 1;
    }

    if (location.startsWith('/account')) {
      return 2;
    }

    return 0;
  }
}

class _CustomerTab {
  final String label;
  final IconData icon;
  final IconData activeIcon;
  final String path;

  const _CustomerTab({
    required this.label,
    required this.icon,
    required this.activeIcon,
    required this.path,
  });
}
