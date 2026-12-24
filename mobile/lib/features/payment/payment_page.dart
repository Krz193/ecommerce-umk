import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:mobile/core/theme/app_colors.dart';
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

  Color getStatusBgColor() {
    switch (transactionStatus) {
      case 'paid':
        return AppColors.successLight;

      case 'pending':
        return AppColors.primaryLight;

      case 'expired':
      case 'failed':
        return AppColors.errorLight;

      default:
        return AppColors.surfaceMuted;
    }
  }

  IconData getStatusIcon() {
    switch (transactionStatus) {
      case 'paid':
        return Icons.check_circle_rounded;
      case 'pending':
        return Icons.schedule_rounded;
      case 'expired':
      case 'failed':
        return Icons.error_outline_rounded;
      default:
        return Icons.info_outline_rounded;
    }
  }

  String getStatusLabel() {
    switch (transactionStatus) {
      case 'paid':
        return 'Pembayaran Berhasil';

      case 'pending':
        return 'Menunggu Pembayaran';

      case 'expired':
        return 'Waktu Bayar Habis';

      case 'failed':
        return 'Pembayaran Gagal';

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
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppColors.border),
      ),
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          initiallyExpanded: true,
          tilePadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
          childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          title: const Text(
            'Cara Pembayaran',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.bold,
              color: AppColors.textPrimary,
            ),
          ),
          children: const [
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                '1. Buka aplikasi mobile banking atau ATM terdekat.\n'
                '2. Pilih menu transfer Virtual Account (Permata VA).\n'
                '3. Masukkan nomor VA di atas dan periksa nominal tagihan.\n'
                '4. Selesaikan pembayaran sebelum batas waktu berakhir.',
                style: TextStyle(
                  fontSize: 13,
                  height: 1.55,
                  color: AppColors.textSecondary,
                ),
              ),
            ),
          ],
        ),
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

          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Pembayaran berhasil dikonfirmasi')),
          );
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
          title: const Text('Pembayaran'),
          automaticallyImplyLeading: !isLockedStatus,
        ),

        body: SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),

          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,

            children: [
              // Hero Status Card
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: getStatusBgColor(),
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(
                    color: getStatusColor().withValues(alpha: 0.25),
                  ),
                ),
                child: Column(
                  children: [
                    Container(
                      width: 56,
                      height: 56,
                      decoration: BoxDecoration(
                        color: AppColors.surface,
                        shape: BoxShape.circle,
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.06),
                            blurRadius: 10,
                            offset: const Offset(0, 4),
                          ),
                        ],
                      ),
                      child: Icon(
                        getStatusIcon(),
                        color: getStatusColor(),
                        size: 30,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      getStatusLabel(),
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                        color: getStatusColor(),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      transactionStatus == 'paid'
                          ? 'Pesanan ${widget.order['order_number']} telah dibayar.'
                          : transactionStatus == 'pending'
                          ? 'Selesaikan pembayaran sebelum waktu berakhir.'
                          : 'Sesi pembayaran ini sudah tidak aktif.',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 13,
                        color: AppColors.textSecondary,
                      ),
                    ),
                    if (transactionStatus == 'pending') ...[
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.ctaDark,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          formatRemainingTime(),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),

              const SizedBox(height: 16),

              if (transactionStatus == 'pending' &&
                  _consecutivePollErrors >= 2) ...[
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.warningLight,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: AppColors.warning.withValues(alpha: 0.4),
                    ),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.wifi_off_rounded,
                        size: 18,
                        color: AppColors.warning,
                      ),
                      const SizedBox(width: 10),
                      const Expanded(
                        child: Text(
                          'Koneksi terganggu. Status pembayaran belum dapat diperbarui otomatis.',
                          style: TextStyle(
                            fontSize: 12,
                            color: AppColors.textPrimary,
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

              if (transactionStatus == 'paid')
                Container(
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: Column(
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Text(
                            'No. Pesanan',
                            style: TextStyle(color: AppColors.textSecondary),
                          ),
                          Text(
                            '${widget.order['order_number']}',
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Text(
                            'Total Dibayar',
                            style: TextStyle(color: AppColors.textSecondary),
                          ),
                          Text(
                            CurrencyFormatter.format(
                              widget.order['total_amount'],
                            ),
                            style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              color: AppColors.success,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 20),
                      SizedBox(
                        width: double.infinity,
                        child: ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppColors.ctaDark,
                          ),
                          onPressed: () {
                            context.go('/orders');
                          },
                          child: const Text('Lihat & Lacak Pesanan'),
                        ),
                      ),
                      const SizedBox(height: 10),
                      SizedBox(
                        width: double.infinity,
                        child: OutlinedButton(
                          onPressed: () {
                            context.go('/home');
                          },
                          child: const Text('Kembali ke Beranda'),
                        ),
                      ),
                    ],
                  ),
                )
              else if (transactionStatus == 'pending') ...[
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Text(
                            'Permata Virtual Account',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 14,
                            ),
                          ),
                          Text(
                            '${widget.order['order_number']}',
                            style: const TextStyle(
                              fontSize: 12,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
                        decoration: BoxDecoration(
                          color: AppColors.background,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: AppColors.border),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: SelectableText(
                                vaNumber.isNotEmpty ? vaNumber : '-',
                                style: const TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.bold,
                                  letterSpacing: 0.6,
                                  fontFeatures: [FontFeature.tabularFigures()],
                                ),
                              ),
                            ),
                            ElevatedButton.icon(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: AppColors.ctaDark,
                                minimumSize: const Size(0, 38),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                ),
                              ),
                              onPressed: vaNumber.isEmpty
                                  ? null
                                  : () async {
                                      await Clipboard.setData(
                                        ClipboardData(text: vaNumber),
                                      );
                                      if (!context.mounted) return;
                                      ScaffoldMessenger.of(context)
                                          .showSnackBar(
                                            const SnackBar(
                                              content: Text('Nomor VA disalin'),
                                            ),
                                          );
                                    },
                              icon: const Icon(Icons.copy_rounded, size: 16),
                              label: const Text('Salin'),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Text(
                            'Total Tagihan',
                            style: TextStyle(color: AppColors.textSecondary),
                          ),
                          Text(
                            CurrencyFormatter.format(
                              widget.order['total_amount'],
                            ),
                            style: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                              color: AppColors.primaryHover,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(
                        expiredAtRaw != null && expiredAtRaw.isNotEmpty
                            ? 'Batas bayar: ${DateFormatter.formatDateTime(expiredAtRaw)} WIB (UTC+7)'
                            : 'Batas bayar: -',
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: 14),
                buildPaymentInstructions(),
                const SizedBox(height: 16),

                ElevatedButton(
                  onPressed: _isManualRetrying || _isCancellingOrder
                      ? null
                      : () => checkPaymentStatus(manual: true),
                  child: Text(
                    _isManualRetrying
                        ? 'Memeriksa Status...'
                        : 'Cek Status Pembayaran',
                  ),
                ),
                const SizedBox(height: 10),
                OutlinedButton(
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
                const SizedBox(height: 10),
                TextButton(
                  style: TextButton.styleFrom(foregroundColor: AppColors.error),
                  onPressed: _isCancellingOrder
                      ? null
                      : _confirmAndCancelPendingOrder,
                  child: _isCancellingOrder
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text('Batalkan Pesanan'),
                ),
              ] else
                Container(
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: Column(
                    children: [
                      const Text(
                        'Silakan buat ulang pesanan dari keranjang untuk mendapatkan nomor Virtual Account baru.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: AppColors.textSecondary),
                      ),
                      const SizedBox(height: 20),
                      SizedBox(
                        width: double.infinity,
                        child: ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppColors.ctaDark,
                          ),
                          onPressed: () {
                            context.go('/cart');
                          },
                          child: const Text('Kembali ke Keranjang'),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
          ),
        ),
      ),
    );
  }
}
