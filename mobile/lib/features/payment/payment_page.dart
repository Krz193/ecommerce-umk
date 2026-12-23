import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:mobile/core/utils/currency_formatter.dart';
import 'package:mobile/core/utils/date_formatter.dart';

import 'package:mobile/features/payment/providers/payment_provider.dart';
import 'package:mobile/features/cart/providers/cart_provider.dart';
import 'package:mobile/features/product/providers/product_provider.dart';
import 'package:mobile/features/order/providers/order_detail_provider.dart';
import 'package:mobile/features/order/providers/order_status_provider.dart';
import 'package:mobile/features/order/providers/orders_provider.dart';

import 'package:go_router/go_router.dart';

class PaymentPage extends ConsumerStatefulWidget {
  final Map<String, dynamic> order;

  final Map<String, dynamic> payment;

  final Map<String, dynamic> midtrans;

  const PaymentPage({
    super.key,
    required this.order,
    required this.payment,
    required this.midtrans,
  });

  @override
  ConsumerState<PaymentPage> createState() => _PaymentPageState();
}

class _PaymentPageState extends ConsumerState<PaymentPage> {
  Timer? countdownTimer;
  Timer? paymentPollingTimer;
  bool _isCheckingStatus = false;
  bool _isManualRetrying = false;
  bool _isCancellingOrder = false;
  int _consecutivePollErrors = 0;

  late String transactionStatus;

  Duration remainingTime = Duration.zero;

  Color getStatusColor() {
    switch (transactionStatus) {
      case 'paid':
        return Colors.green;

      case 'pending':
        return Colors.orange;

      case 'expired':
        return Colors.red;

      case 'failed':
        return Colors.red;

      default:
        return Colors.grey;
    }
  }

  String getStatusLabel() {
    switch (transactionStatus) {
      case 'paid':
        return 'Paid';

      case 'pending':
        return 'Waiting Payment';

      case 'expired':
        return 'Expired';

      case 'failed':
        return 'Failed';

      default:
        return transactionStatus;
    }
  }

  void updateRemainingTime() {
    final rawExpiredAt = widget.payment['expired_at']?.toString();
    if (rawExpiredAt == null || rawExpiredAt.isEmpty) return;

    final expiredAt = DateTime.tryParse(rawExpiredAt)?.toLocal();
    if (expiredAt == null) return;

    final now = DateTime.now();
    final difference = expiredAt.difference(now);

    if (!mounted) return;

    final isExpired = difference.isNegative;

    setState(() {
      remainingTime = isExpired ? Duration.zero : difference;

      if (isExpired && transactionStatus == 'pending') {
        transactionStatus = 'expired';

        paymentPollingTimer?.cancel();
        countdownTimer?.cancel();
      }
    });
  }

  String formatRemainingTime() {
    final hours = remainingTime.inHours;

    final minutes = remainingTime.inMinutes % 60;

    final seconds = remainingTime.inSeconds % 60;

    return '${hours.toString().padLeft(2, '0')}:'
        '${minutes.toString().padLeft(2, '0')}:'
        '${seconds.toString().padLeft(2, '0')}';
  }

  Widget buildPaymentInstructions() {
    return Container(
      width: double.infinity,

      padding: const EdgeInsets.all(16),

      decoration: BoxDecoration(
        color: Colors.white,

        borderRadius: BorderRadius.circular(16),
      ),

      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,

        children: const [
          Text(
            'Payment Instructions',

            style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
          ),

          SizedBox(height: 16),

          Text('1. Open your banking app or ATM.'),

          SizedBox(height: 8),

          Text('2. Choose Virtual Account payment.'),

          SizedBox(height: 8),

          Text('3. Enter the VA number above.'),

          SizedBox(height: 8),

          Text('4. Complete payment before expiry time.'),
        ],
      ),
    );
  }

  Future<void> checkPaymentStatus({bool manual = false}) async {
    if (_isCheckingStatus ||
        transactionStatus == 'expired' ||
        transactionStatus == 'paid' ||
        transactionStatus == 'failed') {
      return;
    }

    final orderId = widget.order['id']?.toString();
    if (orderId == null || orderId.isEmpty) {
      return;
    }

    _isCheckingStatus = true;
    if (manual && mounted) {
      setState(() {
        _isManualRetrying = true;
      });
    }
    try {
      final paymentService = ref.read(paymentServiceProvider);

      final result = await paymentService
          .checkPaymentStatus(orderId: orderId)
          .timeout(const Duration(seconds: 10));

      final status = result['payment_status']?.toString();
      if (!mounted) return;

      if (status == null || status.isEmpty) {
        if (_consecutivePollErrors != 0) {
          setState(() {
            _consecutivePollErrors = 0;
          });
        }
        return;
      }

      setState(() {
        transactionStatus = status;
        _consecutivePollErrors = 0;
      });

      if (status == 'paid' || status == 'expired' || status == 'failed') {
        countdownTimer?.cancel();

        paymentPollingTimer?.cancel();

        ref.invalidate(ordersProvider);
        ref.invalidate(orderDetailProvider(orderId));

        if (status == 'paid') {
          ref.invalidate(cartProvider);
          ref.invalidate(productsProvider);

          if (!mounted) return;

          ScaffoldMessenger.of(
            context,
          ).showSnackBar(const SnackBar(content: Text('Payment success')));
        }
      }
    } catch (error) {
      if (kDebugMode) {
        debugPrint(error.toString());
      }
      if (mounted) {
        setState(() {
          _consecutivePollErrors += 1;
        });
      }
    } finally {
      _isCheckingStatus = false;
      if (manual && mounted) {
        setState(() {
          _isManualRetrying = false;
        });
      }
    }
  }

  Future<void> _confirmAndCancelPendingOrder() async {
    if (_isCancellingOrder || transactionStatus != 'pending') return;

    final orderId = widget.order['id']?.toString();
    if (orderId == null || orderId.isEmpty) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        title: const Text('Batalkan Pesanan?'),
        content: const Text(
          'Tagihan Virtual Account akan dibatalkan dan stok produk akan dilepas kembali. Anda bisa membuat pesanan baru setelah ini.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(false),
            child: const Text('Tidak'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.of(dialogCtx).pop(true),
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
      _isCancellingOrder = true;
    });

    try {
      await ref
          .read(orderStatusServiceProvider)
          .cancelPendingOrder(orderId: orderId);

      countdownTimer?.cancel();
      paymentPollingTimer?.cancel();

      ref.invalidate(ordersProvider);
      ref.invalidate(orderDetailProvider(orderId));
      ref.invalidate(cartProvider);
      ref.invalidate(productsProvider);

      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Pesanan berhasil dibatalkan.')),
      );
      context.go('/cart');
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
          _isCancellingOrder = false;
        });
      }
    }
  }

  @override
  void initState() {
    super.initState();

    transactionStatus = widget.payment['status'];

    updateRemainingTime();

    countdownTimer = Timer.periodic(const Duration(seconds: 1), (context) {
      updateRemainingTime();
    });

    paymentPollingTimer = Timer.periodic(const Duration(seconds: 5), (context) {
      if (kDebugMode) {
        debugPrint('checking payment status');
      }

      checkPaymentStatus();
    });
  }

  @override
  void dispose() {
    countdownTimer?.cancel();

    paymentPollingTimer?.cancel();

    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final vaNumber = widget.midtrans['permata_va_number']?.toString() ?? '';
    final expiredAtRaw = widget.payment['expired_at']?.toString();
    final isLockedStatus =
        transactionStatus == 'paid' || transactionStatus == 'pending';

    return PopScope(
      canPop: !isLockedStatus,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop && transactionStatus == 'pending') {
          final orderId = widget.order['id']?.toString();
          if (orderId != null && orderId.isNotEmpty) {
            context.go('/orders/$orderId');
          } else {
            context.go('/orders');
          }
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Payment'),
          automaticallyImplyLeading: !isLockedStatus,
        ),

        body: SingleChildScrollView(
          padding: const EdgeInsets.all(24),

          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,

            children: [
              Text(
                getStatusLabel(),

                style: const TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.bold,
                ),
              ),

              const SizedBox(height: 12),

              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),

                decoration: BoxDecoration(
                  color: getStatusColor().withValues(alpha: 0.15),

                  borderRadius: BorderRadius.circular(999),
                ),

                child: Text(
                  getStatusLabel(),

                  style: TextStyle(
                    color: getStatusColor(),

                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),

              const SizedBox(height: 24),

              if (transactionStatus == 'pending' &&
                  _consecutivePollErrors >= 2) ...[
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.amber.shade50,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: Colors.amber.shade300),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.wifi_off_rounded,
                        size: 18,
                        color: Colors.amber.shade900,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Koneksi terganggu. Status pembayaran belum dapat diperbarui otomatis.',
                          style: TextStyle(
                            fontSize: 12,
                            color: Colors.amber.shade900,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      TextButton(
                        onPressed: _isManualRetrying
                            ? null
                            : () => checkPaymentStatus(manual: true),
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        child: Text(
                          _isManualRetrying ? 'Memeriksa...' : 'Coba Lagi',
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
              ],

              transactionStatus == 'paid'
                  ? Container(
                      width: double.infinity,

                      padding: const EdgeInsets.all(24),

                      decoration: BoxDecoration(
                        color: Colors.white,

                        borderRadius: BorderRadius.circular(16),
                      ),

                      child: Column(
                        children: [
                          const Icon(
                            Icons.check_circle,

                            color: Colors.green,

                            size: 72,
                          ),

                          const SizedBox(height: 16),

                          const Text(
                            'Payment Successful',

                            style: TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.bold,
                            ),
                          ),

                          const SizedBox(height: 8),

                          Text(
                            'Order ${widget.order['order_number']} has been paid.',

                            textAlign: TextAlign.center,
                          ),

                          const SizedBox(height: 24),

                          SizedBox(
                            width: double.infinity,

                            child: ElevatedButton(
                              onPressed: () {
                                context.go('/home');
                              },

                              child: const Text('Back to Home'),
                            ),
                          ),

                          const SizedBox(height: 12),

                          SizedBox(
                            width: double.infinity,

                            child: OutlinedButton(
                              onPressed: () {
                                context.go('/orders');
                              },

                              child: const Text('View Orders'),
                            ),
                          ),
                        ],
                      ),
                    )
                  : transactionStatus == 'pending'
                  ? Container(
                      width: double.infinity,

                      padding: const EdgeInsets.all(16),

                      decoration: BoxDecoration(
                        color: Colors.white,

                        borderRadius: BorderRadius.circular(16),
                      ),

                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,

                        children: [
                          Text('Order: ${widget.order['order_number']}'),

                          const SizedBox(height: 12),

                          Text(
                            'Total: ${CurrencyFormatter.format(widget.order['total_amount'])}',

                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),

                          const SizedBox(height: 12),

                          const Text('Payment Method'),

                          const SizedBox(height: 8),

                          const Text(
                            'Permata Virtual Account',

                            style: TextStyle(fontWeight: FontWeight.bold),
                          ),

                          const SizedBox(height: 16),

                          const Text('VA Number'),

                          const SizedBox(height: 8),

                          Row(
                            children: [
                              Expanded(
                                child: SelectableText(
                                  vaNumber.isNotEmpty ? vaNumber : '-',

                                  style: const TextStyle(
                                    fontSize: 20,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),

                              IconButton(
                                onPressed: vaNumber.isEmpty
                                    ? null
                                    : () async {
                                        await Clipboard.setData(
                                          ClipboardData(text: vaNumber),
                                        );

                                        if (!context.mounted) {
                                          return;
                                        }

                                        ScaffoldMessenger.of(
                                          context,
                                        ).showSnackBar(
                                          const SnackBar(
                                            content: Text('VA copied'),
                                          ),
                                        );
                                      },

                                icon: const Icon(Icons.copy),
                              ),
                            ],
                          ),

                          Container(
                            width: double.infinity,

                            padding: const EdgeInsets.all(16),

                            decoration: BoxDecoration(
                              color: Colors.orange.withValues(alpha: 0.1),

                              borderRadius: BorderRadius.circular(12),
                            ),

                            child: Column(
                              children: [
                                const Text('Complete payment before'),

                                const SizedBox(height: 8),

                                Text(
                                  formatRemainingTime(),

                                  style: const TextStyle(
                                    fontSize: 28,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ],
                            ),
                          ),

                          const SizedBox(height: 16),

                          buildPaymentInstructions(),

                          const SizedBox(height: 16),

                          Text(
                            expiredAtRaw != null && expiredAtRaw.isNotEmpty
                                ? 'Expired: ${DateFormatter.formatDateTime(expiredAtRaw)} WIB (UTC+7)'
                                : 'Expired: -',
                          ),

                          const SizedBox(height: 16),

                          SizedBox(
                            width: double.infinity,
                            child: OutlinedButton(
                              onPressed: _isCancellingOrder
                                  ? null
                                  : () {
                                      final orderId = widget.order['id']?.toString();
                                      if (orderId != null && orderId.isNotEmpty) {
                                        context.go('/orders/$orderId');
                                      } else {
                                        context.go('/orders');
                                      }
                                    },
                              child: const Text('Lihat Detail Pesanan'),
                            ),
                          ),

                          const SizedBox(height: 10),

                          SizedBox(
                            width: double.infinity,
                            child: OutlinedButton(
                              style: OutlinedButton.styleFrom(
                                foregroundColor: Colors.red,
                                side: const BorderSide(color: Colors.red),
                              ),
                              onPressed: _isCancellingOrder
                                  ? null
                                  : _confirmAndCancelPendingOrder,
                              child: _isCancellingOrder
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
                      ),
                    )
                  : Container(
                      width: double.infinity,

                      padding: const EdgeInsets.all(24),

                      decoration: BoxDecoration(
                        color: Colors.white,

                        borderRadius: BorderRadius.circular(16),
                      ),

                      child: Column(
                        children: [
                          const Icon(
                            Icons.access_time_filled,

                            color: Colors.red,

                            size: 72,
                          ),

                          const SizedBox(height: 16),

                          const Text(
                            'Payment Expired',

                            style: TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.bold,
                            ),
                          ),

                          const SizedBox(height: 8),

                          const Text(
                            'This payment session has expired.',

                            textAlign: TextAlign.center,
                          ),

                          const SizedBox(height: 24),

                          SizedBox(
                            width: double.infinity,

                            child: ElevatedButton(
                              onPressed: () {
                                context.go('/cart');
                              },

                              child: const Text('Back to Cart'),
                            ),
                          ),
                        ],
                      ),
                    ),
            ],
          ),
        ),
      ),
    );
  }
}
