import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:go_router/go_router.dart';

import 'package:mobile/core/theme/app_colors.dart';
import 'package:mobile/core/utils/currency_formatter.dart';
import 'package:mobile/core/utils/date_formatter.dart';

import 'package:mobile/features/order/providers/orders_provider.dart';

class OrdersPage extends ConsumerStatefulWidget {
  const OrdersPage({super.key});

  @override
  ConsumerState<OrdersPage> createState() => _OrdersPageState();
}

class _OrdersPageState extends ConsumerState<OrdersPage>
    with WidgetsBindingObserver {
  Timer? refreshTimer;
  DateTime? lastResumeRefresh;
  String _selectedFilter = 'all';

  bool hasPendingOrders(List<dynamic> orders) {
    return orders.any((order) => order.paymentStatus == 'pending');
  }

  void startPolling() {
    if (refreshTimer?.isActive == true) {
      return;
    }

    refreshTimer = Timer.periodic(const Duration(seconds: 20), (_) {
      if (kDebugMode) {
        debugPrint('refreshing orders page');
      }

      ref.invalidate(ordersProvider);
    });
  }

  void stopPolling() {
    refreshTimer?.cancel();
    refreshTimer = null;
  }

  @override
  void initState() {
    super.initState();

    WidgetsBinding.instance.addObserver(this);

    Future.microtask(() {
      ref.invalidate(ordersProvider);
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);

    stopPolling();

    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      final now = DateTime.now();

      if (lastResumeRefresh != null &&
          now.difference(lastResumeRefresh!).inSeconds < 3) {
        return;
      }

      lastResumeRefresh = now;

      if (kDebugMode) {
        debugPrint('app resumed -> refresh orders');
      }

      ref.invalidate(ordersProvider);
    }
  }

  Color getStatusColor(String status) {
    switch (status) {
      case 'paid':
      case 'completed':
        return Colors.green;

      case 'shipped':
        return Colors.blue;

      case 'confirmed':
      case 'processing':
        return Colors.teal;

      case 'pending':
        return Colors.orange;

      case 'expired':
      case 'failed':
      case 'cancelled':
        return Colors.red;

      default:
        return Colors.grey;
    }
  }

  Color getOrderChipColor(dynamic order) {
    if (order.status == 'cancelled') {
      return Colors.red;
    }
    if (order.paymentStatus == 'expired' || order.paymentStatus == 'failed') {
      return Colors.red;
    }
    if (order.paymentStatus == 'pending') {
      return Colors.orange;
    }
    if (order.status == 'completed') {
      return Colors.green;
    }
    if (order.status == 'shipped') {
      return Colors.blue;
    }
    if (order.status == 'confirmed' || order.status == 'processing') {
      return Colors.teal;
    }
    return getStatusColor(order.paymentStatus);
  }

  String notificationText(dynamic order) {
    if (order.status == 'cancelled') {
      return 'Pesanan ${order.orderNumber} dibatalkan';
    }

    if (order.paymentStatus == 'pending') {
      return 'Selesaikan pembayaran untuk pesanan ${order.orderNumber}';
    }

    if (order.status == 'confirmed') {
      return 'Pesanan ${order.orderNumber} telah dikonfirmasi';
    }

    if (order.paymentStatus == 'paid' && order.status == 'processing') {
      return 'Pesanan ${order.orderNumber} sedang disiapkan oleh penjual';
    }

    if (order.status == 'shipped') {
      return 'Pesanan ${order.orderNumber} sedang dalam pengiriman';
    }

    if (order.status == 'completed') {
      return 'Pesanan ${order.orderNumber} telah selesai';
    }

    if (order.paymentStatus == 'expired' || order.paymentStatus == 'failed') {
      return 'Pembayaran pesanan ${order.orderNumber} tidak selesai';
    }

    return 'Status pesanan ${order.orderNumber} diperbarui';
  }

  String displayStatus(dynamic order) {
    if (order.status == 'cancelled') {
      return 'Dibatalkan';
    }

    if (order.paymentStatus == 'pending') {
      return 'Menunggu Pembayaran';
    }

    if (order.status == 'confirmed') {
      return 'Dikonfirmasi';
    }

    if (order.paymentStatus == 'paid' && order.status == 'processing') {
      return 'Diproses Penjual';
    }

    if (order.status == 'shipped') {
      return 'Dikirim';
    }

    if (order.status == 'completed') {
      return 'Selesai';
    }

    if (order.paymentStatus == 'expired') {
      return 'Pembayaran Kadaluarsa';
    }

    if (order.paymentStatus == 'failed') {
      return 'Pembayaran Gagal';
    }

    return order.status;
  }

  int _progressStep(dynamic order) {
    if (order.status == 'completed') return 3;
    if (order.status == 'shipped') return 2;
    if (order.status == 'confirmed' || order.status == 'processing') return 1;
    if (order.paymentStatus == 'pending') return 1;
    return 0;
  }

  bool _matchesFilter(dynamic order) {
    switch (_selectedFilter) {
      case 'pending':
        return order.status != 'cancelled' && order.paymentStatus == 'pending';
      case 'processing':
        return order.status == 'confirmed' ||
            (order.paymentStatus == 'paid' && order.status == 'processing');
      case 'shipped':
        return order.status == 'shipped';
      case 'completed':
        return order.status == 'completed';
      case 'cancelled':
        return order.status == 'cancelled' ||
            order.paymentStatus == 'expired' ||
            order.paymentStatus == 'failed';
      default:
        return true;
    }
  }

  String _orderCtaLabel(dynamic order) {
    if (order.status == 'cancelled' ||
        order.paymentStatus == 'expired' ||
        order.paymentStatus == 'failed') {
      return 'Lihat Detail';
    }
    if (order.paymentStatus == 'pending') return 'Bayar / Cek';
    if (order.status == 'shipped') return 'Lacak Paket';
    return 'Lihat Detail';
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<AsyncValue<List<dynamic>>>(ordersProvider, (_, next) {
      next.whenData((orders) {
        if (hasPendingOrders(orders)) {
          startPolling();
        } else {
          stopPolling();
        }
      });
    });

    final ordersAsync = ref.watch(ordersProvider);
    const filterItems = [
      ('all', 'Semua'),
      ('pending', 'Belum Bayar'),
      ('processing', 'Diproses'),
      ('shipped', 'Dikirim'),
      ('completed', 'Selesai'),
      ('cancelled', 'Batal'),
    ];

    return Scaffold(
      appBar: AppBar(title: const Text('Pesanan Saya')),

      body: ordersAsync.when(
        data: (orders) {
          if (orders.isEmpty) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 64,
                      height: 64,
                      decoration: const BoxDecoration(
                        color: AppColors.primaryLight,
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.receipt_long_outlined,
                        size: 32,
                        color: AppColors.primaryHover,
                      ),
                    ),
                    const SizedBox(height: 12),
                    const Text(
                      'Belum Ada Pesanan',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      'Yuk mulai belanja produk lokal UMK pilihan Anda.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: AppColors.textSecondary),
                    ),
                    const SizedBox(height: 16),
                    ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.ctaDark,
                      ),
                      onPressed: () => context.go('/home'),
                      child: const Text('Mulai Belanja'),
                    ),
                  ],
                ),
              ),
            );
          }

          final filteredOrders = orders.where(_matchesFilter).toList();

          return RefreshIndicator(
            onRefresh: () => ref.refresh(ordersProvider.future),

            child: CustomScrollView(
              slivers: [
                SliverToBoxAdapter(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                    child: Row(
                      children: filterItems.map((entry) {
                        final selected = _selectedFilter == entry.$1;
                        return Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: ChoiceChip(
                            label: Text(entry.$2),
                            showCheckmark: false,
                            selected: selected,
                            selectedColor: AppColors.ctaDark,
                            labelStyle: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: selected
                                  ? Colors.white
                                  : AppColors.textPrimary,
                            ),
                            onSelected: (_) {
                              setState(() => _selectedFilter = entry.$1);
                            },
                          ),
                        );
                      }).toList(),
                    ),
                  ),
                ),

                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                  sliver: filteredOrders.isEmpty
                      ? const SliverToBoxAdapter(
                          child: Padding(
                            padding: EdgeInsets.symmetric(vertical: 48),
                            child: Center(
                              child: Text(
                                'Tidak ada pesanan pada status ini.',
                                style: TextStyle(
                                  color: AppColors.textSecondary,
                                ),
                              ),
                            ),
                          ),
                        )
                      : SliverList.separated(
                          itemCount: filteredOrders.length + 1,
                          separatorBuilder: (_, _) =>
                              const SizedBox(height: 12),
                          itemBuilder: (context, index) {
                            if (index == 0) {
                              return buildStatusNotice(filteredOrders.first);
                            }

                            final order = filteredOrders[index - 1];
                            final chipColor = getOrderChipColor(order);
                            final step = _progressStep(order);
                            final ctaLabel = _orderCtaLabel(order);
                            final isPendingPay =
                                order.status != 'cancelled' &&
                                order.paymentStatus == 'pending';

                            return InkWell(
                              borderRadius: BorderRadius.circular(20),
                              onTap: () {
                                context.push('/orders/${order.id}');
                              },
                              child: Container(
                                padding: const EdgeInsets.all(16),
                                decoration: BoxDecoration(
                                  color: AppColors.surface,
                                  borderRadius: BorderRadius.circular(20),
                                  border: Border.all(color: AppColors.border),
                                  boxShadow: [
                                    BoxShadow(
                                      color: Colors.black.withValues(
                                        alpha: 0.03,
                                      ),
                                      blurRadius: 10,
                                      offset: const Offset(0, 3),
                                    ),
                                  ],
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Expanded(
                                          child: Text(
                                            order.orderNumber,
                                            style: const TextStyle(
                                              fontSize: 14,
                                              fontWeight: FontWeight.bold,
                                              color: AppColors.textPrimary,
                                            ),
                                          ),
                                        ),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 10,
                                            vertical: 4,
                                          ),
                                          decoration: BoxDecoration(
                                            color: chipColor.withValues(
                                              alpha: 0.14,
                                            ),
                                            borderRadius: BorderRadius.circular(
                                              999,
                                            ),
                                          ),
                                          child: Text(
                                            displayStatus(order),
                                            style: TextStyle(
                                              fontSize: 11,
                                              color: chipColor,
                                              fontWeight: FontWeight.bold,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 6),
                                    Text(
                                      DateFormatter.formatDateTime(
                                        order.createdAt.toString(),
                                      ),
                                      style: const TextStyle(
                                        fontSize: 12,
                                        color: AppColors.textSecondary,
                                      ),
                                    ),
                                    if (step > 0) ...[
                                      const SizedBox(height: 12),
                                      Row(
                                        children: [
                                          for (var s = 1; s <= 3; s++) ...[
                                            Expanded(
                                              child: Container(
                                                height: 5,
                                                decoration: BoxDecoration(
                                                  color: s <= step
                                                      ? AppColors.primary
                                                      : AppColors.surfaceMuted,
                                                  borderRadius:
                                                      BorderRadius.circular(
                                                        999,
                                                      ),
                                                ),
                                              ),
                                            ),
                                            if (s < 3) const SizedBox(width: 6),
                                          ],
                                        ],
                                      ),
                                    ],
                                    const SizedBox(height: 12),
                                    const Divider(height: 1),
                                    const SizedBox(height: 12),
                                    Row(
                                      children: [
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              const Text(
                                                'Total Belanja',
                                                style: TextStyle(
                                                  fontSize: 11,
                                                  color:
                                                      AppColors.textSecondary,
                                                ),
                                              ),
                                              Text(
                                                CurrencyFormatter.format(
                                                  order.totalAmount,
                                                ),
                                                style: const TextStyle(
                                                  fontSize: 15,
                                                  fontWeight: FontWeight.bold,
                                                  color: AppColors.textPrimary,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 14,
                                            vertical: 8,
                                          ),
                                          decoration: BoxDecoration(
                                            color: isPendingPay
                                                ? AppColors.primary
                                                : AppColors.ctaDark,
                                            borderRadius: BorderRadius.circular(
                                              999,
                                            ),
                                          ),
                                          child: Text(
                                            ctaLabel,
                                            style: const TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w700,
                                              color: Colors.white,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                ),
              ],
            ),
          );
        },

        error: (error, stackTrace) {
          return Center(child: Text(error.toString()));
        },

        loading: () {
          return const Center(child: CircularProgressIndicator());
        },
      ),
    );
  }

  Widget buildStatusNotice(dynamic order) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.primaryLight,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.primary.withValues(alpha: 0.2)),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.notifications_none_rounded,
            color: AppColors.primaryHover,
            size: 20,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              notificationText(order),
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: AppColors.textPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
