import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:mobile/core/config/supabase_provider.dart';
import 'package:mobile/core/utils/currency_formatter.dart';
import 'package:mobile/core/utils/date_formatter.dart';
import 'package:mobile/features/order/models/order_detail_model.dart';
import 'package:mobile/features/order/providers/order_status_provider.dart';
import 'package:mobile/features/order/providers/refund_request_provider.dart';
import 'package:mobile/features/order/providers/seller_order_provider.dart';
import 'package:mobile/features/order/widgets/order_error_view.dart';
import 'package:mobile/features/order/widgets/refund_request_dialog.dart';
import 'package:mobile/features/order/widgets/shipment_tracking_section.dart';
import 'package:mobile/features/store/models/store_model.dart';
import 'package:mobile/features/store/providers/store_provider.dart';

bool isOrderEligibleForSellerRefund({
  required String status,
  required String paymentStatus,
}) {
  return status != 'pending' &&
      status != 'cancelled' &&
      status != 'completed' &&
      paymentStatus == 'paid';
}

class SellerOrderDetailPage extends ConsumerStatefulWidget {
  final String orderId;

  const SellerOrderDetailPage({super.key, required this.orderId});

  @override
  ConsumerState<SellerOrderDetailPage> createState() =>
      _SellerOrderDetailPageState();
}

class _SellerOrderDetailPageState extends ConsumerState<SellerOrderDetailPage> {
  bool isUpdating = false;
  bool isSubmittingRequest = false;
  bool isSyncingTracking = false;
  RealtimeChannel? _orderChannel;
  String? _activeStoreId;

  @override
  void initState() {
    super.initState();
    _orderChannel = supabase
        .channel('seller_order_detail_live:${widget.orderId}')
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
            if (!mounted) return;
            final storeId = _activeStoreId;
            if (storeId != null) {
              ref.invalidate(
                sellerOrderDetailProvider(
                  SellerOrderDetailParams(
                    storeId: storeId,
                    orderId: widget.orderId,
                  ),
                ),
              );
            }
          },
        )
        .subscribe();
  }

  @override
  void dispose() {
    if (_orderChannel != null) {
      supabase.removeChannel(_orderChannel!);
    }
    super.dispose();
  }

  Future<void> syncTracking(String storeId) async {
    if (isSyncingTracking) return;
    setState(() => isSyncingTracking = true);
    try {
      await ref
          .read(orderStatusServiceProvider)
          .syncOrderTracking(orderId: widget.orderId);
      ref.invalidate(
        sellerOrderDetailProvider(
          SellerOrderDetailParams(storeId: storeId, orderId: widget.orderId),
        ),
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Status & titik pelacakan berhasil disinkronkan.'),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))),
      );
    } finally {
      if (mounted) setState(() => isSyncingTracking = false);
    }
  }

  /// One-click automated dispatch & waybill creation (beginner-friendly)
  Future<void> handleAutoDispatch({
    required StoreModel store,
    required OrderDetailModel order,
  }) async {
    final storeId = store.id;
    final courierDisplay = order.courierName?.isNotEmpty == true
        ? order.courierName!
        : (order.shippingProvider?.isNotEmpty == true
              ? order.shippingProvider!
              : 'JNE Reguler');

    final isInstant =
        order.isInstantCourier ||
        courierDisplay.toLowerCase().contains('gojek') ||
        courierDisplay.toLowerCase().contains('grab');

    final missingStoreCoords =
        store.latitude == null ||
        store.longitude == null ||
        store.latitude == 0 ||
        store.longitude == 0;

    if (isInstant && missingStoreCoords) {
      final goEdit = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Titik GPS Toko Belum Dipasang'),
          content: const Text(
            'Layanan kurir Instant/Same-Day membutuhkan koordinat GPS toko yang valid. Silakan set titik map toko terlebih dahulu.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Nanti'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Set Lokasi Toko'),
            ),
          ],
        ),
      );
      if (goEdit == true && mounted) {
        await context.push('/seller/edit-store', extra: store);
      }
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) {
        return AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          title: Row(
            children: [
              Icon(
                isInstant ? Icons.two_wheeler : Icons.local_shipping,
                color: isInstant ? Colors.green : Colors.orange,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  isInstant ? 'Panggil Driver Ojek?' : 'Kirim Paket Ekspedisi?',
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                isInstant
                    ? 'Driver armada $courierDisplay akan ditugaskan untuk mengambil paket ke toko Anda.'
                    : 'Nomor resi pengiriman $courierDisplay akan digenerate otomatis dan paket siap di-pickup.',
                style: const TextStyle(fontSize: 14),
              ),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.grey.shade100,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Kurir: $courierDisplay',
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Penerima: ${order.shippingName} (${order.shippingPhone})',
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Tujuan: ${order.shippingAddress}',
                      style: TextStyle(
                        fontSize: 12,
                        color: Colors.grey.shade700,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Batal'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: isInstant
                    ? Colors.green
                    : Colors.orange.shade800,
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.of(context).pop(true),
              child: Text(
                isInstant ? 'Ya, Panggil Driver' : 'Ya, Buat Resi & Kirim',
              ),
            ),
          ],
        );
      },
    );

    if (confirmed != true) return;

    // Automated dispatch without fake/mock data: Biteship will return real waybill & driver info
    await shipOrder(
      storeId: storeId,
      shippingProvider: courierDisplay,
      trackingNumber: order.waybillId ?? order.trackingNumber,
      driverName: null,
      driverPhone: null,
    );
  }

  /// Optional manual input dialog for physical counter drops
  Future<void> showManualShipDialog({
    required String storeId,
    required OrderDetailModel order,
  }) async {
    final defaultCourier = order.courierName?.isNotEmpty == true
        ? order.courierName!
        : (order.shippingProvider?.isNotEmpty == true
              ? order.shippingProvider!
              : 'JNE');

    final providerController = TextEditingController(text: defaultCourier);
    final trackingController = TextEditingController();

    final result = await showDialog<({String provider, String tracking})>(
      context: context,
      builder: (context) {
        return AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          title: const Text('Input Resi Manual'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: providerController,
                decoration: const InputDecoration(
                  labelText: 'Kurir / Ekspedisi',
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: trackingController,
                decoration: const InputDecoration(
                  labelText: 'Nomor Resi dari Gerai',
                  hintText: 'Contoh: JNE123456789',
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Batal'),
            ),
            ElevatedButton(
              onPressed: () {
                final prov = providerController.text.trim();
                final trk = trackingController.text.trim();
                if (prov.isNotEmpty && trk.isNotEmpty) {
                  Navigator.of(context).pop((provider: prov, tracking: trk));
                }
              },
              child: const Text('Simpan & Kirim'),
            ),
          ],
        );
      },
    );

    providerController.dispose();
    trackingController.dispose();

    if (result != null) {
      await shipOrder(
        storeId: storeId,
        shippingProvider: result.provider,
        trackingNumber: result.tracking,
      );
    }
  }

  String _formatUserFriendlyError(Object error) {
    final raw = error.toString().replaceFirst('Exception: ', '').trim();
    if (raw.contains('Saldo deposit Biteship') || raw.toLowerCase().contains('balance')) {
      return 'Saldo deposit Biteship tidak mencukupi untuk melakukan pemesanan kurir. Silakan isi saldo akun Biteship Anda.';
    }
    if (raw.contains('koordinat') || raw.toLowerCase().contains('coordinate')) {
      return 'Titik lokasi/koordinat toko atau alamat penerima belum valid. Kurir instan/same day membutuhkan titik koordinat yang presisi.';
    }
    if (raw.contains('kode pos') || raw.toLowerCase().contains('postal_code')) {
      return 'Kode pos alamat pengiriman tidak valid atau belum tercakup oleh jangkauan ekspedisi ini.';
    }
    if (raw.contains('telepon') || raw.toLowerCase().contains('phone')) {
      return 'Nomor telepon penerima atau toko tidak valid. Pastikan nomor diawali format nomor Indonesia (cth: 08123456789).';
    }
    if (raw.contains('tidak tersedia') || raw.toLowerCase().contains('courier')) {
      return 'Layanan kurir yang dipilih tidak tersedia untuk rute tujuan ini. Coba gunakan kurir lain atau gunakan opsi Input Resi Manual.';
    }
    return raw;
  }

  Future<void> shipOrder({
    required String storeId,
    required String shippingProvider,
    String? trackingNumber,
    String? driverName,
    String? driverPhone,
  }) async {
    setState(() {
      isUpdating = true;
    });

    try {
      final service = ref.read(sellerOrderServiceProvider);

      await service.shipOrder(
        orderId: widget.orderId,
        shippingProvider: shippingProvider,
        trackingNumber: trackingNumber,
        driverName: driverName,
        driverPhone: driverPhone,
      );

      if (!mounted) return;

      ref.invalidate(sellerOrdersProvider(storeId));
      ref.invalidate(
        sellerOrderDetailProvider(
          SellerOrderDetailParams(storeId: storeId, orderId: widget.orderId),
        ),
      );

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Pesanan berhasil diproses & dikirim!')),
      );
    } catch (error) {
      if (!mounted) return;
      final cleanMessage = _formatUserFriendlyError(error);

      showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          icon: const Icon(
            Icons.error_outline_rounded,
            color: Colors.red,
            size: 48,
          ),
          title: const Text(
            'Gagal Memproses Pengiriman',
            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
            textAlign: TextAlign.center,
          ),
          content: Text(
            cleanMessage,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 14, height: 1.4),
          ),
          actionsAlignment: MainAxisAlignment.center,
          actions: [
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
                padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 10),
              ),
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Mengerti'),
            ),
          ],
        ),
      );

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(cleanMessage),
          backgroundColor: Colors.red.shade700,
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
      builder: (context) => const RefundRequestDialog(),
    );

    if (result == null) return;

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
        requesterRole: 'seller',
        reason: reason,
      );

      ref.invalidate(refundRequestsProvider(orderId));
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Permintaan refund berhasil dikirim')),
      );
    } catch (error) {
      if (!mounted) return;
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

  @override
  Widget build(BuildContext context) {
    final storeAsync = ref.watch(managedStoreProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('Detail Pesanan Toko')),
      body: storeAsync.when(
        data: (store) {
          if (store == null) {
            return const Center(child: Text('Toko tidak ditemukan'));
          }

          _activeStoreId = store.id;

          final orderAsync = ref.watch(
            sellerOrderDetailProvider(
              SellerOrderDetailParams(
                storeId: store.id,
                orderId: widget.orderId,
              ),
            ),
          );

          return orderAsync.when(
            data: (order) {
              return RefreshIndicator(
                onRefresh: () async {
                  ref.invalidate(
                    sellerOrderDetailProvider(
                      SellerOrderDetailParams(
                        storeId: store.id,
                        orderId: widget.orderId,
                      ),
                    ),
                  );
                },
                child: ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    buildHeaderCard(order),
                    const SizedBox(height: 16),
                    SellerOriginDetailCard(
                      order: order,
                      isSellerView: true,
                      onEditStoreLocation: () =>
                          context.push('/seller/edit-store', extra: store),
                    ),
                    const SizedBox(height: 16),
                    buildUnifiedShipmentSection(store, order),
                    const SizedBox(height: 16),
                    buildCustomerSection(order),
                    const SizedBox(height: 16),
                    buildItemsSection(order),
                    const SizedBox(height: 16),
                    buildRefundRequestSection(order),
                  ],
                ),
              );
            },
            error: (error, stackTrace) => OrderErrorView(
              error: error,
              onRetry: () => ref.invalidate(
                sellerOrderDetailProvider(
                  SellerOrderDetailParams(
                    storeId: store.id,
                    orderId: widget.orderId,
                  ),
                ),
              ),
              onBack: () {
                if (context.canPop()) {
                  context.pop();
                } else {
                  context.go('/seller/store');
                }
              },
            ),
            loading: () => const Center(child: CircularProgressIndicator()),
          );
        },
        error: (error, stackTrace) => OrderErrorView(
          error: error,
          onRetry: () => ref.invalidate(managedStoreProvider),
          onBack: () {
            if (context.canPop()) {
              context.pop();
            } else {
              context.go('/home');
            }
          },
        ),
        loading: () => const Center(child: CircularProgressIndicator()),
      ),
    );
  }

  Widget buildHeaderCard(OrderDetailModel order) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.03),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                order.orderNumber,
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.bold,
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: order.status == 'completed'
                      ? Colors.green.shade50
                      : (order.status == 'shipped'
                            ? Colors.blue.shade50
                            : Colors.orange.shade50),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  switch (order.status) {
                    'processing' => 'PERLU DIKIRIM',
                    'shipped' => 'SEDANG DIKIRIM',
                    'completed' => 'SELESAI',
                    'cancelled' => 'DIBATALKAN',
                    _ => order.status.toUpperCase(),
                  },
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                    color: order.status == 'completed'
                        ? Colors.green.shade800
                        : (order.status == 'shipped'
                              ? Colors.blue.shade800
                              : Colors.orange.shade800),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            CurrencyFormatter.format(order.totalAmount),
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.bold,
              color: Theme.of(context).primaryColor,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            DateFormatter.formatDateTime(order.createdAt.toString()),
            style: const TextStyle(color: Colors.grey, fontSize: 13),
          ),
          const Divider(height: 20),
          Row(
            children: [
              const Icon(Icons.check_circle, color: Colors.green, size: 16),
              const SizedBox(width: 6),
              Text(
                'Pembayaran: ${switch (order.paymentStatus) {
                  'paid' => 'LUNAS (Sudah Dibayar)',
                  'pending' => 'MENUNGGU PEMBAYARAN',
                  'failed' => 'GAGAL BAYAR',
                  'expired' => 'KEDALUWARSA',
                  _ => order.paymentStatus.toUpperCase(),
                }}',
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// Single Unified Shipment Section (Clean, 1-Click Dispatch, Zero Redundancy)
  Widget buildUnifiedShipmentSection(StoreModel store, OrderDetailModel order) {
    final storeId = store.id;
    final isWaitingLocalCourier =
        order.isLocalPartnerCourier &&
        (order.trackingStatus ?? '').toLowerCase() == 'ready_to_ship';
    final canShip =
        order.status == 'processing' &&
        order.paymentStatus == 'paid' &&
        !isWaitingLocalCourier;
    final isShipped = ['shipped', 'completed'].contains(order.status);

    final courierDisplay = order.courierName?.isNotEmpty == true
        ? order.courierName!
        : (order.shippingProvider?.isNotEmpty == true
              ? order.shippingProvider!
              : 'JNE Reguler');

    final waybillDisplay = order.waybillId ?? order.trackingNumber ?? '-';

    final isInstant =
        order.isInstantCourier ||
        courierDisplay.toLowerCase().contains('gojek') ||
        courierDisplay.toLowerCase().contains('grab');

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: canShip
              ? (isInstant ? Colors.green.shade300 : Colors.orange.shade300)
              : Colors.grey.shade200,
          width: canShip ? 1.5 : 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                isInstant ? Icons.two_wheeler : Icons.local_shipping,
                color: isInstant ? Colors.green : Colors.blue,
                size: 22,
              ),
              const SizedBox(width: 8),
              const Text(
                'Pengiriman & Ekspedisi',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
              ),
            ],
          ),
          const SizedBox(height: 12),

          // Courier Details
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.grey.shade50,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Column(
              children: [
                buildInfoRow('Kurir Pilihan Pembeli', courierDisplay),
                if (order.shippingCost > 0)
                  buildInfoRow(
                    'Ongkir Dibayar',
                    CurrencyFormatter.format(order.shippingCost),
                  ),
                buildInfoRow('No. Resi / Tracking ID', waybillDisplay),
                if (order.driverName != null && order.driverName!.isNotEmpty)
                  buildInfoRow('Nama Driver', order.driverName!),
                if (order.driverPhone != null && order.driverPhone!.isNotEmpty)
                  buildInfoRow('No. Telp Driver', order.driverPhone!),
                if (order.driverVehiclePlate != null &&
                    order.driverVehiclePlate!.isNotEmpty)
                  buildInfoRow('Kendaraan / Plat', order.driverVehiclePlate!),
                if (order.trackingStatus != null &&
                    order.trackingStatus!.isNotEmpty)
                  buildInfoRow(
                    'Status Logistik',
                    formatOrderTrackingStatus(order.trackingStatus),
                  ),
              ],
            ),
          ),

          const SizedBox(height: 12),

          ShipmentMapAndTrackingCard(
            order: order,
            isSyncing: isSyncingTracking,
            onSyncTracking: () => syncTracking(storeId),
          ),

          const SizedBox(height: 12),

          ShipmentDriverContactCard(
            order: order,
            currentUserRole: 'seller',
            onOrderMutated: () => ref.invalidate(
              sellerOrderDetailProvider(
                SellerOrderDetailParams(
                  storeId: storeId,
                  orderId: widget.orderId,
                ),
              ),
            ),
          ),

          // Action Area: Single 1-Click Action for Seller
          if (isWaitingLocalCourier) ...[
            const SizedBox(height: 16),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.amber.shade50,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: Colors.amber.shade300),
              ),
              child: Row(
                children: [
                  Icon(Icons.hourglass_top_rounded, color: Colors.amber.shade800, size: 20),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Text(
                      'Siap Dijemput Kurir Toko. Menunggu kurir lokal toko mengklaim penugasan.',
                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
            ),
          ],
          if (canShip) ...[
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: isInstant
                      ? Colors.green
                      : Colors.orange.shade800,
                  foregroundColor: Colors.white,
                  minimumSize: const Size.fromHeight(48),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 12,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                onPressed: isUpdating
                    ? null
                    : () => handleAutoDispatch(store: store, order: order),
                icon: isUpdating
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : Icon(isInstant ? Icons.two_wheeler : Icons.auto_awesome),
                label: Text(
                  isInstant
                      ? 'Panggil Driver $courierDisplay (Pickup)'
                      : 'Generate Resi & Request Pickup ($courierDisplay)',
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 14,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Center(
              child: TextButton.icon(
                onPressed: isUpdating
                    ? null
                    : () =>
                          showManualShipDialog(storeId: storeId, order: order),
                icon: const Icon(Icons.edit_note, size: 16),
                label: const Text(
                  'Input Resi Manual (Jika drop sendiri ke gerai)',
                  style: TextStyle(fontSize: 12, color: Colors.grey),
                ),
              ),
            ),
          ],

          if (isShipped && waybillDisplay != '-') ...[
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton.icon(
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: waybillDisplay));
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Nomor resi berhasil disalin'),
                      ),
                    );
                  },
                  icon: const Icon(Icons.copy, size: 16),
                  label: const Text('Salin Resi'),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget buildCustomerSection(OrderDetailModel order) {
    final destCityPostal = [
      order.shippingCity,
      order.shippingPostalCode,
    ].where((e) => e != null && e.trim().isNotEmpty).join(' • ');
    final destCoord =
        '${order.effectiveDestLat.toStringAsFixed(5)}, ${order.effectiveDestLng.toStringAsFixed(5)}';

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
            'Informasi Pembeli & Alamat Tujuan',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 12),
          buildInfoRow('Nama Penerima', order.shippingName),
          buildInfoRow('No. Telepon', order.shippingPhone),
          buildInfoRow('Alamat Lengkap', order.shippingAddress),
          if (destCityPostal.isNotEmpty)
            buildInfoRow('Kota / Kode Pos', destCityPostal),
          if (order.shippingNotes != null && order.shippingNotes!.isNotEmpty)
            buildInfoRow('Catatan / Patokan', order.shippingNotes!),
          buildInfoRow('Koordinat GPS Tujuan', destCoord),
          if (order.shippingPhone.trim().isNotEmpty) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.green.shade700,
                    foregroundColor: Colors.white,
                  ),
                  onPressed: () => launchWhatsAppChat(
                    context,
                    rawPhone: order.shippingPhone,
                    message:
                        'Halo Kak ${order.shippingName}, kami dari ${order.effectiveOriginName} mengonfirmasi pesanan ${order.orderNumber}.',
                  ),
                  icon: const Icon(Icons.chat_outlined, size: 16),
                  label: const Text('Chat WA Pembeli'),
                ),
                OutlinedButton.icon(
                  onPressed: () =>
                      launchPhoneDialer(context, order.shippingPhone),
                  icon: const Icon(Icons.call_outlined, size: 16),
                  label: const Text('Telepon Pembeli'),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget buildItemsSection(OrderDetailModel order) {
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
            'Produk Dipesan',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 12),
          ...order.items.map((item) {
            return Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Row(
                children: [
                  if (item.productThumbnail != null)
                    ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: Image.network(
                        item.productThumbnail!,
                        width: 48,
                        height: 48,
                        fit: BoxFit.cover,
                        cacheWidth: 160,
                        gaplessPlayback: true,
                        filterQuality: FilterQuality.low,
                      ),
                    ),
                  if (item.productThumbnail != null) const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          item.productName,
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        Text(
                          '${item.quantity}x ${CurrencyFormatter.format(item.productPrice)}',
                          style: const TextStyle(color: Colors.grey),
                        ),
                      ],
                    ),
                  ),
                  Text(
                    CurrencyFormatter.format(item.subtotal),
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                ],
              ),
            );
          }),
        ],
      ),
    );
  }

  Widget buildRefundRequestSection(OrderDetailModel order) {
    final requestsAsync = ref.watch(refundRequestsProvider(order.id));
    final canRequest = isOrderEligibleForSellerRefund(
      status: order.status,
      paymentStatus: order.paymentStatus,
    );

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
            'Pengajuan Pembatalan / Refund',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          const Text(
            'Gunakan jika penjual perlu mengajukan tindak lanjut pembatalan ke admin.',
            style: TextStyle(fontSize: 13, color: Colors.grey),
          ),
          const SizedBox(height: 12),
          requestsAsync.when(
            data: (requests) {
              final hasActiveRequest = requests.any(
                (request) => request.isActive,
              );

              if (requests.isEmpty) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Belum ada pengajuan pembatalan',
                      style: TextStyle(fontSize: 13),
                    ),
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
                      return buildInfoRow(
                        '${request.requesterRole} ${request.requestType}',
                        '${request.status}: ${request.reason}',
                      );
                    }).toList()..addAll([
                      if (hasActiveRequest) ...[
                        const SizedBox(height: 4),
                        const Text(
                          'Permintaan sudah diajukan dan sedang diproses admin.',
                          style: TextStyle(color: Colors.grey, fontSize: 12),
                        ),
                      ],
                      if (canRequest && !hasActiveRequest) ...[
                        const SizedBox(height: 12),
                        buildSubmitRefundRequestButton(order.id),
                      ],
                    ]),
              );
            },
            error: (error, stackTrace) => Text(error.toString()),
            loading: () => const LinearProgressIndicator(),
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
        label: const Text('Ajukan Pembatalan'),
      ),
    );
  }

  Widget buildInfoRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Text(
              label,
              style: const TextStyle(fontSize: 13, color: Colors.black87),
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.right,
              style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
            ),
          ),
        ],
      ),
    );
  }
}
