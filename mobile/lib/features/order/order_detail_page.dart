import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mobile/core/config/supabase_provider.dart';
import 'package:mobile/core/theme/app_colors.dart';
import 'package:mobile/core/utils/currency_formatter.dart';
import 'package:mobile/core/utils/date_formatter.dart';
import 'package:mobile/core/utils/error_formatter.dart';
import 'package:mobile/features/order/models/order_detail_model.dart';
import 'package:mobile/features/order/providers/order_detail_provider.dart';
import 'package:mobile/features/order/providers/order_status_provider.dart';
import 'package:mobile/features/order/providers/orders_provider.dart';
import 'package:mobile/features/order/providers/refund_request_provider.dart';
import 'package:mobile/features/order/widgets/order_error_view.dart';
import 'package:mobile/features/order/widgets/refund_request_dialog.dart';
import 'package:mobile/features/order/widgets/shipment_tracking_section.dart';
import 'package:mobile/features/product/providers/product_provider.dart';
import 'package:mobile/features/product/providers/product_review_providers.dart';
import 'package:mobile/features/product/widgets/product_review_dialog.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

bool isOrderEligibleForBuyerRefund({
  required String status,
  required String paymentStatus,
}) {
  return const ['processing', 'shipped', 'completed'].contains(status) &&
      paymentStatus == 'paid';
}

class OrderDetailPage extends ConsumerStatefulWidget {
  final String orderId;

  const OrderDetailPage({super.key, required this.orderId});

  @override
  ConsumerState<OrderDetailPage> createState() => _OrderDetailPageState();
}

class _OrderDetailPageState extends ConsumerState<OrderDetailPage>
    with WidgetsBindingObserver {
  Timer? refreshTimer;
  RealtimeChannel? orderRealtimeChannel;
  DateTime? lastResumeRefresh;
  bool isUpdating = false;
  bool isSubmittingRequest = false;
  bool isSyncingTracking = false;

  Future<void> syncTracking() async {
    if (isSyncingTracking) return;
    setState(() {
      isSyncingTracking = true;
    });
    try {
      await ref
          .read(orderStatusServiceProvider)
          .syncOrderTracking(orderId: widget.orderId);
      ref.invalidate(orderDetailProvider(widget.orderId));
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Status & riwayat pengiriman berhasil disinkronkan.'),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))),
      );
    } finally {
      if (mounted) {
        setState(() {
          isSyncingTracking = false;
        });
      }
    }
  }

  Future<void> confirmReceived() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Konfirmasi Pesanan Diterima?'),
        content: const Text(
          'Pastikan barang sudah diterima dalam kondisi baik. Status pesanan akan diselesaikan dan tidak dapat dibatalkan.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Batal'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Ya, Sudah Diterima'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    setState(() {
      isUpdating = true;
    });

    try {
      final service = ref.read(orderStatusServiceProvider);

      await service.confirmReceived(orderId: widget.orderId);

      if (!mounted) {
        return;
      }

      ref.invalidate(ordersProvider);
      ref.invalidate(orderDetailProvider(widget.orderId));

      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Pesanan telah selesai')));
    } catch (error) {
      if (!mounted) {
        return;
      }

      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(error.toString())));
    } finally {
      if (mounted) {
        setState(() {
          isUpdating = false;
        });
      }
    }
  }

  Future<void> cancelPendingOrder() async {
    if (isUpdating) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Batalkan Pesanan?'),
        content: const Text(
          'Tagihan Virtual Account akan dibatalkan dan stok produk akan dikembalikan. Anda dapat melakukan checkout ulang setelah pembatalan.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Tidak'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text(
              'Ya, Batalkan',
              style: TextStyle(color: Colors.white),
            ),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    setState(() {
      isUpdating = true;
    });

    try {
      await ref
          .read(orderStatusServiceProvider)
          .cancelPendingOrder(orderId: widget.orderId);

      if (!mounted) return;

      ref.invalidate(ordersProvider);
      ref.invalidate(orderDetailProvider(widget.orderId));
      ref.invalidate(productsProvider);

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Pesanan berhasil dibatalkan.')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(error.toString().replaceFirst('Exception: ', '')),
        ),
      );
    } finally {
      if (mounted) {
        setState(() {
          isUpdating = false;
        });
      }
    }
  }

  Future<void> showRefundRequestDialog(String orderId) async {
    final result = await showDialog<RefundRequestDialogResult>(
      context: context,
      builder: (context) {
        return const RefundRequestDialog();
      },
    );

    if (result == null) {
      return;
    }

    await submitRefundRequest(
      orderId: orderId,
      requestType: result.requestType,
      reason: result.reason,
    );
  }

  Future<void> submitRefundRequest({
    required String orderId,
    required String requestType,
    required String reason,
  }) async {
    setState(() {
      isSubmittingRequest = true;
    });

    try {
      final service = ref.read(refundRequestServiceProvider);

      await service.createRequest(
        orderId: orderId,
        requestType: requestType,
        requesterRole: 'buyer',
        reason: reason,
      );

      ref.invalidate(refundRequestsProvider(orderId));

      if (!mounted) {
        return;
      }

      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Pengajuan refund terkirim')));
    } catch (error) {
      if (!mounted) {
        return;
      }

      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(error.toString())));
    } finally {
      if (mounted) {
        setState(() {
          isSubmittingRequest = false;
        });
      }
    }
  }

  Color getStatusColor(String status) {
    switch (status) {
      case 'paid':
        return AppColors.success;
      case 'pending':
        return AppColors.primaryHover;
      case 'expired':
      case 'failed':
        return AppColors.error;
      default:
        return AppColors.textSecondary;
    }
  }

  String displayStatus(OrderDetailModel order) {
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
    if (order.status == 'cancelled') {
      return 'Dibatalkan';
    }
    if (order.paymentStatus == 'expired') {
      return 'Pembayaran Kedaluwarsa';
    }
    if (order.paymentStatus == 'failed') {
      return 'Pembayaran Gagal';
    }
    return order.status;
  }

  String orderNotice(OrderDetailModel order) {
    if (order.paymentStatus == 'pending') {
      return 'Payment is still pending. Complete payment before the order can be processed.';
    }
    if (order.status == 'confirmed') {
      return 'Payment received. Your order is confirmed and waiting for seller processing.';
    }
    if (order.paymentStatus == 'paid' && order.status == 'processing') {
      return 'Payment received. The seller can now prepare this order.';
    }
    if (order.status == 'shipped') {
      return 'Order has been shipped. Confirm receipt after the package arrives.';
    }
    if (order.status == 'completed') {
      return 'Order completed.';
    }
    if (order.status == 'cancelled') {
      return 'This order has been cancelled.';
    }
    if (order.paymentStatus == 'expired' || order.paymentStatus == 'failed') {
      return 'Payment was not completed for this order.';
    }
    return 'Order status updated.';
  }

  List<Map<String, dynamic>> buildTimeline(OrderDetailModel order) {
    final timeline = <Map<String, dynamic>>[];

    timeline.add({
      'title': 'Order Created',
      'date': order.createdAt,
      'completed': true,
    });

    if (order.paymentStatus == 'pending') {
      timeline.add({
        'title': 'Waiting Payment',
        'date': null,
        'completed': false,
      });
    }

    if (order.paymentStatus == 'paid') {
      timeline.add({
        'title': 'Payment Success',
        'date': order.paidAt,
        'completed': true,
      });

      timeline.add({
        'title': 'Processing',
        'date': order.paidAt,
        'completed': [
          'processing',
          'shipped',
          'completed',
        ].contains(order.status),
      });

      timeline.add({
        'title': 'Shipped',
        'date': order.shippedAt,
        'completed': ['shipped', 'completed'].contains(order.status),
      });

      timeline.add({
        'title': 'Completed',
        'date': order.completedAt,
        'completed': order.status == 'completed',
      });
    }

    if (order.paymentStatus == 'expired') {
      timeline.add({
        'title': 'Payment Expired',
        'date': order.payment?.expiredAt,
        'completed': true,
      });
    }

    if (order.paymentStatus == 'failed') {
      timeline.add({
        'title': 'Payment Failed',
        'date': null,
        'completed': true,
      });
    }

    return timeline;
  }

  bool shouldStopPolling(OrderDetailModel order) {
    return order.status == 'completed' ||
        order.status == 'cancelled' ||
        order.paymentStatus == 'expired' ||
        order.paymentStatus == 'failed';
  }

  void startPolling() {
    refreshTimer?.cancel();
    refreshTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (kDebugMode) {
        debugPrint('refreshing order detail');
      }
      ref.invalidate(orderDetailProvider(widget.orderId));
    });
  }

  void stopPolling() {
    refreshTimer?.cancel();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    startPolling();
    orderRealtimeChannel = supabase
        .channel('order_detail_live:${widget.orderId}')
        .onPostgresChanges(
          event: PostgresChangeEvent.update,
          schema: 'public',
          table: 'orders',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'id',
            value: widget.orderId,
          ),
          callback: (_) {
            if (mounted) {
              ref.invalidate(orderDetailProvider(widget.orderId));
            }
          },
        )
        .subscribe();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    stopPolling();
    if (orderRealtimeChannel != null) {
      supabase.removeChannel(orderRealtimeChannel!);
    }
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
        debugPrint('app resumed -> refresh order detail');
      }
      ref.invalidate(orderDetailProvider(widget.orderId));
    }
  }

  @override
  Widget build(BuildContext context) {
    final orderAsync = ref.watch(orderDetailProvider(widget.orderId));

    return Scaffold(
      appBar: AppBar(
        title: const Text('Order Detail'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'Refresh Status',
            onPressed: () {
              ref.invalidate(orderDetailProvider(widget.orderId));
            },
          ),
        ],
      ),
      body: orderAsync.when(
        data: (order) {
          final timeline = buildTimeline(order);
          final currentUserId = supabase.auth.currentUser?.id;
          final isBuyerOwner =
              order.userId == null ||
              (currentUserId != null && order.userId == currentUserId);

          if (shouldStopPolling(order)) {
            stopPolling();
          }

          return RefreshIndicator(
            onRefresh: () =>
                ref.refresh(orderDetailProvider(widget.orderId).future),
            child: ListView(
              padding: EdgeInsets.fromLTRB(
                24,
                24,
                24,
                24 + MediaQuery.paddingOf(context).bottom,
              ),
              children: [
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Text(
                              displayStatus(order),
                              style: const TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                          const Icon(Icons.notifications_none),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(orderNotice(order)),
                      const SizedBox(height: 16),
                      Text(
                        order.orderNumber,
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text(CurrencyFormatter.format(order.totalAmount)),
                      const SizedBox(height: 8),
                      Text(
                        DateFormatter.formatDateTime(
                          order.createdAt.toString(),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: getStatusColor(
                            order.paymentStatus,
                          ).withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          displayStatus(order),
                          style: TextStyle(
                            color: getStatusColor(order.paymentStatus),
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      if (isBuyerOwner &&
                          order.paymentStatus == 'pending' &&
                          order.payment != null) ...[
                        const SizedBox(height: 16),
                        SizedBox(
                          width: double.infinity,
                          child: ElevatedButton(
                            onPressed: () {
                              context.push(
                                '/payment',
                                extra: {
                                  'order': {
                                    'id': order.id,
                                    'order_number': order.orderNumber,
                                    'total_amount': order.totalAmount,
                                  },
                                  'payment': {
                                    'id': order.payment!.id,
                                    'status': order.payment!.status,
                                    'expired_at': order.payment!.expiredAt,
                                  },
                                  'midtrans': order.payment!.rawResponse,
                                },
                              );
                            },
                            child: const Text('Continue Payment'),
                          ),
                        ),
                        if (order.status == 'pending') ...[
                          const SizedBox(height: 10),
                          SizedBox(
                            width: double.infinity,
                            child: OutlinedButton(
                              style: OutlinedButton.styleFrom(
                                foregroundColor: Colors.red,
                                side: const BorderSide(color: Colors.red),
                              ),
                              onPressed: isUpdating ? null : cancelPendingOrder,
                              child: isUpdating
                                  ? const SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Text('Batalkan Pesanan'),
                            ),
                          ),
                        ],
                      ],
                      const SizedBox(height: 16),
                      buildShipmentProgress(order),
                      if (isBuyerOwner && order.status == 'shipped') ...[
                        const SizedBox(height: 16),
                        SizedBox(
                          width: double.infinity,
                          child: ElevatedButton(
                            onPressed: isUpdating ? null : confirmReceived,
                            child: isUpdating
                                ? const SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Text('Confirm Received'),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),

                const SizedBox(height: 24),
                SellerOriginDetailCard(order: order),
                const SizedBox(height: 24),
                buildReceipt(order),
                if (isBuyerOwner) ...[
                  const SizedBox(height: 24),
                  buildRefundRequestSection(order),
                ],
                const SizedBox(height: 24),

                const Text(
                  'Shipping Address',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 16),
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        order.shippingName,
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 8),
                      Text(order.shippingPhone),
                      const SizedBox(height: 8),
                      Text(order.shippingAddress),
                      if (order.shippingNotes != null &&
                          order.shippingNotes!.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          'Patokan: ${order.shippingNotes!}',
                          style: TextStyle(
                            fontSize: 13,
                            fontStyle: FontStyle.italic,
                            color: Colors.grey.shade700,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),

                const SizedBox(height: 24),
                const Text(
                  'Timeline',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 16),
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Column(
                    children: timeline.asMap().entries.map((entry) {
                      final index = entry.key;
                      final item = entry.value;
                      final isLast = index == timeline.length - 1;

                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Column(
                            children: [
                              Container(
                                width: 14,
                                height: 14,
                                decoration: BoxDecoration(
                                  color: item['completed']
                                      ? Colors.black
                                      : Colors.grey,
                                  shape: BoxShape.circle,
                                ),
                              ),
                              if (!isLast)
                                Container(
                                  width: 2,
                                  height: 64,
                                  color: Colors.grey.shade300,
                                ),
                            ],
                          ),
                          const SizedBox(width: 16),
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.only(bottom: 24),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    item['title'],
                                    style: const TextStyle(
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                  if (item['date'] != null) ...[
                                    const SizedBox(height: 4),
                                    Text(
                                      DateFormatter.formatDateTime(
                                        item['date'].toString(),
                                      ),
                                      style: TextStyle(
                                        color: Colors.grey.shade600,
                                        fontSize: 12,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ),
                        ],
                      );
                    }).toList(),
                  ),
                ),

                const SizedBox(height: 24),
                const Text(
                  'Items',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 16),
                ...order.items.map((item) {
                  return Container(
                    margin: const EdgeInsets.only(bottom: 16),
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (item.productThumbnail != null)
                          ClipRRect(
                            borderRadius: BorderRadius.circular(12),
                            child: Image.network(
                              item.productThumbnail!,
                              height: 160,
                              width: double.infinity,
                              fit: BoxFit.cover,
                              cacheWidth: 720,
                              gaplessPlayback: true,
                              filterQuality: FilterQuality.low,
                            ),
                          ),
                        if (item.productThumbnail != null)
                          const SizedBox(height: 12),
                        Text(
                          item.productName,
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        const SizedBox(height: 8),
                        Text(CurrencyFormatter.format(item.productPrice)),
                        const SizedBox(height: 8),
                        Text('Quantity: ${item.quantity}'),
                        const SizedBox(height: 8),
                        Text(
                          'Subtotal: ${CurrencyFormatter.format(item.subtotal)}',
                        ),
                        if (isBuyerOwner)
                          _OrderItemReviewButton(
                            orderId: order.id,
                            productId: item.productId,
                            isDeliveredOrCompleted: order.status == 'completed',
                          ),
                      ],
                    ),
                  );
                }),
              ],
            ),
          );
        },
        error: (error, stackTrace) {
          if (isNotFoundError(error)) {
            stopPolling();
          }
          return OrderErrorView(
            error: error,
            onRetry: () {
              startPolling();
              ref.invalidate(orderDetailProvider(widget.orderId));
            },
            onBack: () {
              if (context.canPop()) {
                context.pop();
              } else {
                context.go('/orders');
              }
            },
          );
        },
        loading: () {
          return const Center(child: CircularProgressIndicator());
        },
      ),
    );
  }

  Widget buildRefundRequestSection(OrderDetailModel order) {
    final requestsAsync = ref.watch(refundRequestsProvider(order.id));
    final canRequest = isOrderEligibleForBuyerRefund(
      status: order.status,
      paymentStatus: order.paymentStatus,
    );

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Cancellation / Refund Request',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          const Text(
            'Submit a request when this order needs manual cancellation or refund handling.',
          ),
          const SizedBox(height: 12),
          requestsAsync.when(
            data: (requests) {
              final hasActiveRequest = requests.any((request) {
                return request.isActive;
              });

              if (requests.isEmpty) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('No request submitted yet'),
                    if (canRequest) ...[
                      const SizedBox(height: 12),
                      buildSubmitRefundRequestButton(order.id),
                    ],
                  ],
                );
              }

              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children:
                    requests.map((request) {
                      return buildReceiptRow(
                        '${request.requestType} (${request.status})',
                        request.reason,
                      );
                    }).toList()..addAll([
                      if (hasActiveRequest) ...[
                        const SizedBox(height: 4),
                        const Text(
                          'Request is already submitted and waiting for admin handling.',
                          style: TextStyle(color: Colors.grey),
                        ),
                      ],
                      if (canRequest && !hasActiveRequest) ...[
                        const SizedBox(height: 12),
                        buildSubmitRefundRequestButton(order.id),
                      ],
                    ]),
              );
            },
            error: (error, stackTrace) {
              return Text(error.toString());
            },
            loading: () {
              return const LinearProgressIndicator();
            },
          ),
        ],
      ),
    );
  }

  Widget buildSubmitRefundRequestButton(String orderId) {
    return SizedBox(
      width: double.infinity,
      child: OutlinedButton.icon(
        onPressed: isSubmittingRequest
            ? null
            : () => showRefundRequestDialog(orderId),
        icon: isSubmittingRequest
            ? const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Icon(Icons.assignment_return_outlined),
        label: const Text('Submit Request'),
      ),
    );
  }

  Widget buildReceipt(OrderDetailModel order) {
    var subtotal = 0;

    for (final item in order.items) {
      subtotal += item.subtotal;
    }

    final shippingCost = order.totalAmount > subtotal
        ? order.totalAmount - subtotal
        : 0;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Invoice / Receipt',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 4),
          const Text(
            'Official order summary for this transaction.',
            style: TextStyle(color: Colors.grey),
          ),
          const SizedBox(height: 12),
          buildReceiptRow('Order Number', order.orderNumber),
          buildReceiptRow(
            'Order Date',
            DateFormatter.formatDateTime(order.createdAt.toString()),
          ),
          buildReceiptRow('Seller / Pengirim', order.effectiveOriginName),
          buildReceiptRow('Customer', order.shippingName),
          buildReceiptRow('Payment Status', order.paymentStatus),
          buildReceiptRow('Order Status', order.status),
          const Divider(height: 24),
          ...order.items.map((item) {
            return buildReceiptRow(
              '${item.productName} x${item.quantity}',
              CurrencyFormatter.format(item.subtotal),
            );
          }),
          const Divider(height: 24),
          buildReceiptRow('Subtotal', CurrencyFormatter.format(subtotal)),
          buildReceiptRow('Shipping', CurrencyFormatter.format(shippingCost)),
          const Divider(height: 24),
          buildReceiptRow(
            'Total',
            CurrencyFormatter.format(order.totalAmount),
            isStrong: true,
          ),
        ],
      ),
    );
  }

  String formatTrackingStatus(String? status) =>
      formatOrderTrackingStatus(status);

  Widget buildShipmentProgress(OrderDetailModel order) {
    final hasShipment =
        order.courierName != null ||
        order.shippingProvider != null ||
        order.waybillId != null;
    final isShipped = ['shipped', 'completed'].contains(order.status);
    final courierDisplay =
        order.courierName ?? order.shippingProvider ?? 'Kurir Standar';
    final waybillDisplay = order.waybillId ?? order.trackingNumber ?? '-';

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.grey.shade50,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.grey.shade200),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                order.isInstantCourier
                    ? Icons.two_wheeler
                    : Icons.local_shipping,
                color: order.isInstantCourier ? Colors.green : Colors.blue,
                size: 20,
              ),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'Status Pengiriman Logistik & GPS',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: order.isInstantCourier
                      ? Colors.green.shade100
                      : Colors.blue.shade100,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  order.isInstantCourier ? 'OJEK INSTANT' : 'EKSPEDISI',
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.bold,
                    color: order.isInstantCourier
                        ? Colors.green.shade900
                        : Colors.blue.shade900,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            isShipped
                ? 'Paket sedang dalam proses pengiriman.'
                : 'Menunggu penjual memproses dan mengirim pesanan.',
            style: TextStyle(color: Colors.grey.shade800, fontSize: 13),
          ),
          const SizedBox(height: 10),
          buildReceiptRow('Ekspedisi / Ojek', courierDisplay),
          buildReceiptRow('No. Resi / Tracking ID', waybillDisplay),
          if (order.driverName != null && order.driverName!.isNotEmpty)
            buildReceiptRow('Nama Driver', order.driverName!),
          if (order.driverPhone != null && order.driverPhone!.isNotEmpty)
            buildReceiptRow('No. Telepon Driver', order.driverPhone!),
          if (order.driverVehiclePlate != null &&
              order.driverVehiclePlate!.isNotEmpty)
            buildReceiptRow('Kendaraan / Plat', order.driverVehiclePlate!),
          if (order.trackingStatus != null && order.trackingStatus!.isNotEmpty)
            buildReceiptRow(
              'Status Logistik',
              formatTrackingStatus(order.trackingStatus),
            ),
          if (order.shippedAt != null)
            buildReceiptRow(
              'Waktu Dikirim',
              DateFormatter.formatDateTime(order.shippedAt.toString()),
            ),

          const SizedBox(height: 12),

          ShipmentMapAndTrackingCard(
            order: order,
            isSyncing: isSyncingTracking,
            onSyncTracking: syncTracking,
          ),

          const SizedBox(height: 12),

          ShipmentDriverContactCard(
            order: order,
            currentUserRole: 'buyer',
            onOrderMutated: () =>
                ref.invalidate(orderDetailProvider(widget.orderId)),
          ),

          if (!hasShipment) ...[
            const SizedBox(height: 8),
            const Text(
              'Detail kurir dan resi otomatis terupdate saat toko request pickup / kirim barang.',
              style: TextStyle(color: Colors.grey, fontSize: 12),
            ),
          ],
        ],
      ),
    );
  }

  Widget buildReceiptRow(String label, String value, {bool isStrong = false}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(flex: 2, child: Text(label)),
          const SizedBox(width: 12),
          Expanded(
            flex: 3,
            child: Text(
              value,
              textAlign: TextAlign.right,
              style: TextStyle(
                fontWeight: isStrong ? FontWeight.bold : FontWeight.normal,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _OrderItemReviewButton extends ConsumerWidget {
  final String orderId;
  final String productId;
  final bool isDeliveredOrCompleted;

  const _OrderItemReviewButton({
    required this.orderId,
    required this.productId,
    required this.isDeliveredOrCompleted,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!isDeliveredOrCompleted) return const SizedBox.shrink();

    final existingReview = productId.isEmpty
        ? null
        : ref
              .watch(
                orderProductReviewProvider((
                  productId: productId,
                  orderId: orderId,
                )),
              )
              .asData
              ?.value;

    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: SizedBox(
        width: double.infinity,
        child: ElevatedButton.icon(
          onPressed: () async {
            if (productId.isEmpty) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('ID Produk tidak ditemukan.')),
              );
              return;
            }
            await showDialog(
              context: context,
              builder: (context) => ProductReviewDialog(
                productId: productId,
                orderId: orderId,
                existingReview: existingReview,
              ),
            );
          },
          style: ElevatedButton.styleFrom(
            backgroundColor: existingReview != null
                ? AppColors.primaryLight
                : AppColors.primary,
            foregroundColor: existingReview != null
                ? AppColors.primaryHover
                : Colors.white,
            elevation: 0,
            minimumSize: const Size.fromHeight(48),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: existingReview != null
                  ? const BorderSide(color: AppColors.primary, width: 1.5)
                  : BorderSide.none,
            ),
          ),
          icon: Icon(
            existingReview != null
                ? Icons.edit_note_rounded
                : Icons.star_rate_rounded,
            size: 20,
          ),
          label: Text(
            existingReview != null
                ? 'Edit Ulasan Saya (${existingReview.rating}★)'
                : 'Beri Ulasan Produk Ini',
            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
          ),
        ),
      ),
    );
  }
}
