import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mobile/core/config/supabase_provider.dart';
import 'package:mobile/core/theme/app_colors.dart';
import 'package:mobile/core/utils/currency_formatter.dart';
import 'package:mobile/features/product/models/product_model.dart';
import 'package:mobile/features/store/providers/store_provider.dart';
import 'package:mobile/features/voucher/models/store_voucher_model.dart';
import 'package:mobile/features/voucher/services/voucher_service.dart';

class SellerVoucherListPage extends ConsumerStatefulWidget {
  final String? storeId;

  const SellerVoucherListPage({super.key, this.storeId});

  @override
  ConsumerState<SellerVoucherListPage> createState() =>
      _SellerVoucherListPageState();
}

class _SellerVoucherListPageState extends ConsumerState<SellerVoucherListPage> {
  bool _isLoading = true;
  String? _errorMessage;
  String? _productsErrorMessage;
  List<StoreVoucherModel> _vouchers = [];
  List<ProductModel> _storeProducts = [];

  @override
  void initState() {
    super.initState();
    _fetchVouchersAndProducts();
  }

  String? _getEffectiveStoreId() {
    if (widget.storeId != null && widget.storeId!.isNotEmpty) {
      return widget.storeId;
    }
    final store = ref.read(managedStoreProvider).asData?.value;
    return store?.id;
  }

  Future<String?> _resolveEffectiveStoreId() async {
    if (widget.storeId != null && widget.storeId!.isNotEmpty) {
      return widget.storeId;
    }
    final store = await ref.read(managedStoreProvider.future);
    return store?.id;
  }

  Future<void> _fetchVouchersAndProducts() async {
    final storeId = await _resolveEffectiveStoreId();
    if (!mounted) return;
    if (storeId == null) {
      setState(() {
        _isLoading = false;
        _errorMessage = 'Toko belum ditemukan';
      });
      return;
    }

    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    setState(() {
      _isLoading = true;
      _errorMessage = null;
      _productsErrorMessage = null;
    });

    List<StoreVoucherModel> fetchedVouchers = _vouchers;
    String? voucherError;
    try {
      final service = ref.read(voucherServiceProvider);
      fetchedVouchers = await service.getStoreVouchers(storeId);
    } catch (e) {
      voucherError = e.toString();
    }

    List<ProductModel> fetchedProducts = _storeProducts;
    String? productError;
    try {
      final prodsRes = await supabase
          .from('products')
          .select('id, name, price, stock, status, store_id')
          .eq('store_id', storeId)
          .inFilter('status', ['published', 'active'])
          .order('name')
          .limit(200);

      fetchedProducts = (prodsRes as List)
          .map((p) => ProductModel.fromJson(p as Map<String, dynamic>))
          .toList();
    } catch (e) {
      productError = 'Daftar produk gagal dimuat: $e';
    }

    if (mounted) {
      setState(() {
        _vouchers = voucherError == null ? fetchedVouchers : _vouchers;
        _storeProducts = productError == null ? fetchedProducts : _storeProducts;
        _errorMessage = voucherError;
        _productsErrorMessage = productError;
        _isLoading = false;
      });
    }
  }

  String _formatDate(DateTime date) {
    final local = date.toLocal();
    return '${local.day.toString().padLeft(2, '0')}/${local.month.toString().padLeft(2, '0')}/${local.year}';
  }

  String _formatVoucherValue(StoreVoucherModel voucher) {
    if (voucher.discountType == 'nominal') {
      return 'Potongan ${CurrencyFormatter.format(voucher.discountValue.round())}';
    } else if (voucher.discountType == 'percentage') {
      final valueText = voucher.discountValue % 1 == 0
          ? voucher.discountValue.toStringAsFixed(0)
          : voucher.discountValue.toStringAsFixed(1);
      return 'Diskon $valueText%';
    }
    return 'Harga Khusus ${CurrencyFormatter.format(voucher.discountValue.round())}';
  }

  List<String> _resolveApplicableProductNames(StoreVoucherModel voucher) {
    if (voucher.applicableProductIds.isEmpty) return const [];
    final namesById = {
      for (final product in _storeProducts) product.id: product.name,
    };
    return voucher.applicableProductIds
        .map((id) => namesById[id] ?? id)
        .toList();
  }

  void _showVoucherDetailSheet(StoreVoucherModel voucher) {
    final productNames = _resolveApplicableProductNames(voucher);

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetCtx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: Colors.grey.shade300,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Detail Voucher ${voucher.code}',
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: voucher.isActive
                              ? Colors.green.shade50
                              : Colors.grey.shade200,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          voucher.isActive ? 'Aktif' : 'Nonaktif',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            color: voucher.isActive
                                ? Colors.green.shade800
                                : Colors.grey.shade700,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  _buildDetailRow('Kode Voucher', voucher.code),
                  _buildDetailRow('Judul / Catatan', voucher.title),
                  _buildDetailRow(
                    'Lingkup',
                    voucher.scope == 'product'
                        ? 'Per Produk Spesifik'
                        : 'Per Order (Seluruh Toko)',
                  ),
                  _buildDetailRow(
                    'Tipe Diskon',
                    '${voucher.discountTypeLabel} (${voucher.discountType})',
                  ),
                  _buildDetailRow('Nilai Diskon', _formatVoucherValue(voucher)),
                  _buildDetailRow(
                    'Maks. Diskon',
                    voucher.maxDiscount != null && voucher.maxDiscount! > 0
                        ? CurrencyFormatter.format(voucher.maxDiscount!.round())
                        : 'Tanpa batas',
                  ),
                  _buildDetailRow(
                    'Min. Belanja',
                    voucher.minPurchase > 0
                        ? CurrencyFormatter.format(voucher.minPurchase.round())
                        : 'Rp 0 (Tanpa syarat)',
                  ),
                  _buildDetailRow(
                    'Batas Kuota',
                    voucher.usageLimit?.toString() ?? 'Tak terbatas',
                  ),
                  _buildDetailRow('Sudah Terpakai', '${voucher.usedCount}x'),
                  _buildDetailRow(
                    'Tanggal Mulai',
                    voucher.startDate != null
                        ? _formatDate(voucher.startDate!)
                        : 'Langsung berlaku',
                  ),
                  _buildDetailRow(
                    'Tanggal Berakhir',
                    voucher.endDate != null
                        ? _formatDate(voucher.endDate!)
                        : 'Tanpa batas waktu',
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'Produk yang Berlaku',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      color: Colors.grey,
                    ),
                  ),
                  const SizedBox(height: 6),
                  if (voucher.scope != 'product')
                    const Text(
                      'Berlaku untuk seluruh produk di toko.',
                      style: TextStyle(fontSize: 13),
                    )
                  else if (productNames.isEmpty)
                    const Text(
                      'Tidak ada produk terpilih.',
                      style: TextStyle(fontSize: 13, color: Colors.orange),
                    )
                  else
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: productNames
                          .map(
                            (name) => Chip(
                              label: Text(
                                name,
                                style: const TextStyle(fontSize: 12),
                              ),
                              visualDensity: VisualDensity.compact,
                            ),
                          )
                          .toList(),
                    ),
                  const SizedBox(height: 20),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () => Navigator.pop(sheetCtx),
                          child: const Text('Tutup'),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: ElevatedButton.icon(
                          onPressed: () {
                            Navigator.pop(sheetCtx);
                            _showVoucherFormDialog(existingVoucher: voucher);
                          },
                          icon: const Icon(Icons.edit_outlined, size: 18),
                          label: const Text('Edit Voucher'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildDetailRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 130,
            child: Text(
              label,
              style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }

  void _showVoucherFormDialog({StoreVoucherModel? existingVoucher}) {
    final storeId = _getEffectiveStoreId();
    if (storeId == null) return;

    showDialog<void>(
      context: context,
      builder: (_) => _VoucherFormDialog(
        storeId: storeId,
        existingVoucher: existingVoucher,
        storeProducts: _storeProducts,
        productsErrorMessage: _productsErrorMessage,
        formatDate: _formatDate,
        onCompleted: (message, {bool isError = false, bool refresh = false}) {
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(message),
              backgroundColor: isError ? Colors.red : Colors.green.shade700,
            ),
          );
          if (refresh) {
            _fetchVouchersAndProducts();
          }
        },
      ),
    );
  }

  Future<void> _toggleVoucher(StoreVoucherModel voucher) async {
    try {
      final service = ref.read(voucherServiceProvider);
      await service.toggleVoucherStatus(voucher.id, !voucher.isActive);
      _fetchVouchersAndProducts();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal mengubah status: $e')),
      );
    }
  }

  Future<void> _deleteVoucher(StoreVoucherModel voucher) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Hapus Voucher ${voucher.code}?'),
        content: const Text('Voucher yang dihapus tidak dapat digunakan kembali oleh pembeli.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Batal')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Hapus', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );

    if (confirm == true) {
      try {
        final service = ref.read(voucherServiceProvider);
        await service.deleteVoucher(voucher.id);
        _fetchVouchersAndProducts();
      } catch (e) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Gagal menghapus: $e')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Voucher Toko'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: _fetchVouchersAndProducts,
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: AppColors.primary,
        foregroundColor: Colors.white,
        icon: const Icon(Icons.add),
        label: const Text('Buat Voucher'),
        onPressed: () => _showVoucherFormDialog(),
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _fetchVouchersAndProducts,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: AppColors.primaryLight,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: Colors.orange.shade200),
                    ),
                    child: const Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(Icons.lock_person_outlined, color: AppColors.primaryHover),
                        SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Voucher Toko & Promo Khusus',
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  color: Color(0xFF9A3412),
                                  fontSize: 14,
                                ),
                              ),
                              SizedBox(height: 4),
                              Text(
                                'Atur voucher per order (seluruh belanja) atau per produk spesifik (pilih satu/beberapa barang). Jika buyer belanja banyak barang, hanya produk target yang terpotong.',
                                style: TextStyle(fontSize: 12, color: AppColors.primaryHover),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  if (_errorMessage != null)
                    Container(
                      margin: const EdgeInsets.only(bottom: 12),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: Colors.red.shade50,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(_errorMessage!, style: const TextStyle(color: Colors.red)),
                    ),
                  if (_productsErrorMessage != null)
                    Container(
                      margin: const EdgeInsets.only(bottom: 12),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: Colors.orange.shade50,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        _productsErrorMessage!,
                        style: TextStyle(color: Colors.orange.shade900, fontSize: 12),
                      ),
                    ),
                  if (_vouchers.isEmpty)
                    Center(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 60),
                        child: Column(
                          children: [
                            Icon(Icons.confirmation_number_outlined,
                                size: 54, color: Colors.grey.shade400),
                            const SizedBox(height: 12),
                            const Text(
                              'Belum ada voucher toko yang dibuat.\nKlik tombol di bawah untuk membuat voucher pertama.',
                              textAlign: TextAlign.center,
                              style: TextStyle(color: Colors.grey),
                            ),
                          ],
                        ),
                      ),
                    )
                  else
                    ..._vouchers.map((v) => _buildVoucherCard(v)),
                  const SizedBox(height: 70), // Spacing for FAB
                ],
              ),
            ),
    );
  }

  Widget _buildVoucherCard(StoreVoucherModel voucher) {
    final valueDisplay = _formatVoucherValue(voucher);
    final isNotStarted = voucher.isNotStarted;
    final isExpired = voucher.isExpired;
    final isExhausted = voucher.isQuotaExhausted;

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      elevation: 2,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => _showVoucherDetailSheet(voucher),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: AppColors.primaryLight,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: AppColors.primary),
                          ),
                          child: Text(
                            voucher.code,
                            style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 14,
                              color: AppColors.primary,
                              letterSpacing: 1,
                            ),
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: voucher.isProductSpecific
                                ? AppColors.primaryLight
                                : Colors.orange.shade50,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            voucher.isProductSpecific
                                ? '${voucher.applicableProductIds.length} Produk Pilihan'
                                : 'Per Order',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                              color: voucher.isProductSpecific
                                  ? AppColors.primaryHover
                                  : Colors.orange.shade800,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Switch(
                    value: voucher.isActive,
                    onChanged: (val) => _toggleVoucher(voucher),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                voucher.title,
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
              ),
              const SizedBox(height: 4),
              Text(
                valueDisplay,
                style: TextStyle(
                  fontWeight: FontWeight.w600,
                  color: Colors.green.shade800,
                  fontSize: 14,
                ),
              ),
              const Divider(height: 20),
              Row(
                children: [
                  Icon(Icons.repeat, size: 16, color: Colors.grey.shade600),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      voucher.isSingleUse
                          ? 'Sekali Pakai (Terpakai: ${voucher.usedCount}/1)'
                          : 'Kuota: ${voucher.usedCount}/${voucher.usageLimit ?? "Tak terbatas"}',
                      style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 6),
                  if (isNotStarted)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: AppColors.primaryLight,
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: const Text(
                        'Belum Mulai',
                        style: TextStyle(
                          color: AppColors.primaryHover,
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    )
                  else if (isExpired)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: Colors.red.shade100,
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: const Text(
                        'Kedaluwarsa',
                        style: TextStyle(
                          color: Colors.red,
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    )
                  else if (isExhausted)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: Colors.orange.shade100,
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: const Text(
                        'Kuota Habis',
                        style: TextStyle(
                          color: Colors.orange,
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    )
                  else if (voucher.endDate != null)
                    Text(
                      'Exp: ${_formatDate(voucher.endDate!)}',
                      style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
                    ),
                  IconButton(
                    tooltip: 'Edit Voucher',
                    icon: const Icon(
                      Icons.edit_outlined,
                      color: AppColors.primary,
                      size: 20,
                    ),
                    onPressed: () =>
                        _showVoucherFormDialog(existingVoucher: voucher),
                  ),
                  IconButton(
                    tooltip: 'Hapus Voucher',
                    icon: const Icon(
                      Icons.delete_outline,
                      color: Colors.red,
                      size: 20,
                    ),
                    onPressed: () => _deleteVoucher(voucher),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _VoucherFormDialog extends ConsumerStatefulWidget {
  final String storeId;
  final StoreVoucherModel? existingVoucher;
  final List<ProductModel> storeProducts;
  final String? productsErrorMessage;
  final String Function(DateTime) formatDate;
  final void Function(String message, {bool isError, bool refresh}) onCompleted;

  const _VoucherFormDialog({
    required this.storeId,
    required this.existingVoucher,
    required this.storeProducts,
    required this.productsErrorMessage,
    required this.formatDate,
    required this.onCompleted,
  });

  @override
  ConsumerState<_VoucherFormDialog> createState() => _VoucherFormDialogState();
}

class _VoucherFormDialogState extends ConsumerState<_VoucherFormDialog> {
  late final TextEditingController _codeCtrl;
  late final TextEditingController _titleCtrl;
  late final TextEditingController _valueCtrl;
  late final TextEditingController _maxDiscountCtrl;
  late final TextEditingController _minPurchaseCtrl;
  late final TextEditingController _usageLimitCtrl;

  late String _selectedScope;
  late List<String> _selectedProductIds;
  late String _selectedType;
  late bool _isSingleUse;
  late bool _hasStartDate;
  late DateTime _startDate;
  late bool _hasExpiry;
  late DateTime _expiryDate;
  late bool _isActive;

  bool get _isEditing => widget.existingVoucher != null;
  bool get _isLocked => _isEditing && widget.existingVoucher!.usedCount > 0;

  @override
  void initState() {
    super.initState();
    final existing = widget.existingVoucher;
    _codeCtrl = TextEditingController(text: existing?.code ?? '');
    _titleCtrl = TextEditingController(text: existing?.title ?? '');
    _valueCtrl = TextEditingController(
      text: existing == null
          ? ''
          : (existing.discountValue % 1 == 0
                ? existing.discountValue.toStringAsFixed(0)
                : existing.discountValue.toString()),
    );
    _maxDiscountCtrl = TextEditingController(
      text: existing?.maxDiscount == null
          ? ''
          : (existing!.maxDiscount! % 1 == 0
                ? existing.maxDiscount!.toStringAsFixed(0)
                : existing.maxDiscount!.toString()),
    );
    _minPurchaseCtrl = TextEditingController(
      text: existing == null ? '0' : existing.minPurchase.toStringAsFixed(0),
    );
    _usageLimitCtrl = TextEditingController(
      text: existing?.usageLimit?.toString() ?? '',
    );

    _selectedScope = existing?.scope ?? 'order';
    _selectedProductIds = List<String>.from(
      existing?.applicableProductIds ?? const [],
    );
    _selectedType = existing?.discountType ?? 'nominal';
    _isSingleUse = existing == null ? true : existing.usageLimit == 1;
    _hasStartDate = existing?.startDate != null;
    _startDate = existing?.startDate ?? DateTime.now();
    _hasExpiry = existing == null ? true : existing.endDate != null;
    _expiryDate =
        existing?.endDate ?? DateTime.now().add(const Duration(days: 7));
    _isActive = existing?.isActive ?? true;
  }

  @override
  void dispose() {
    _codeCtrl.dispose();
    _titleCtrl.dispose();
    _valueCtrl.dispose();
    _maxDiscountCtrl.dispose();
    _minPurchaseCtrl.dispose();
    _usageLimitCtrl.dispose();
    super.dispose();
  }

  void _showValidationError(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  Future<void> _submit() async {
    final existingVoucher = widget.existingVoucher;
    final code = _codeCtrl.text.trim().toUpperCase();
    final title = _titleCtrl.text.trim();
    final val = double.tryParse(_valueCtrl.text.trim());
    final rawMaxD = _maxDiscountCtrl.text.trim();
    final maxD = rawMaxD.isEmpty ? null : double.tryParse(rawMaxD);
    final rawMinP = _minPurchaseCtrl.text.trim();
    final minP = rawMinP.isEmpty ? 0.0 : double.tryParse(rawMinP);
    final rawLimit = _usageLimitCtrl.text.trim();
    final int? parsedLimit;

    if (_isSingleUse) {
      parsedLimit = 1;
    } else if (rawLimit.isEmpty) {
      parsedLimit = null;
    } else {
      final temp = int.tryParse(rawLimit);
      if (temp == null || temp <= 0) {
        _showValidationError('Batas kuota harus berupa angka lebih dari 0');
        return;
      }
      parsedLimit = temp;
    }

    if (title.isEmpty) {
      _showValidationError('Catatan / keterangan voucher wajib diisi');
      return;
    }

    if (!_isLocked) {
      if (code.isEmpty || val == null || val <= 0) {
        _showValidationError(
          'Lengkapi kode, catatan, dan nilai diskon lebih dari 0',
        );
        return;
      }

      if (_selectedType == 'percentage' && val > 100) {
        _showValidationError('Persentase diskon tidak boleh melebihi 100%');
        return;
      }

      if (_selectedType == 'percentage' &&
          rawMaxD.isNotEmpty &&
          (maxD == null || maxD <= 0)) {
        _showValidationError('Maksimal diskon harus lebih dari 0');
        return;
      }

      if (minP == null || minP < 0) {
        _showValidationError('Minimal belanja tidak boleh bernilai negatif');
        return;
      }
    }

    if (_selectedScope == 'product' && _selectedProductIds.isEmpty) {
      _showValidationError(
        'Pilih minimal 1 produk spesifik untuk voucher per produk',
      );
      return;
    }

    if (_isEditing &&
        parsedLimit != null &&
        parsedLimit < existingVoucher!.usedCount) {
      _showValidationError(
        'Batas kuota tidak boleh kurang dari jumlah terpakai (${existingVoucher.usedCount}).',
      );
      return;
    }

    final service = ref.read(voucherServiceProvider);
    final isEditing = _isEditing;
    final isLocked = _isLocked;
    final storeId = widget.storeId;
    final onCompleted = widget.onCompleted;
    final scope = _selectedScope;
    final productIds = List<String>.from(_selectedProductIds);
    final discountType = _selectedType;
    final hasStartDate = _hasStartDate;
    final startDate = _startDate;
    final hasExpiry = _hasExpiry;
    final expiryDate = _expiryDate;
    final isActive = _isActive;

    Navigator.pop(context);

    try {
      if (isEditing) {
        await service.updateVoucher(
          voucherId: existingVoucher!.id,
          storeId: storeId,
          usedCount: existingVoucher.usedCount,
          code: isLocked ? null : code,
          title: title,
          scope: isLocked ? null : scope,
          applicableProductIds: scope == 'product' ? productIds : const [],
          discountType: isLocked ? null : discountType,
          discountValue: isLocked ? null : val,
          maxDiscount: isLocked
              ? null
              : (discountType == 'percentage' ? maxD : null),
          minPurchase: isLocked ? null : minP,
          startDate: isLocked ? null : (hasStartDate ? startDate : null),
          endDate: hasExpiry ? expiryDate : null,
          usageLimit: parsedLimit,
          isActive: isActive,
        );
        onCompleted(
          'Voucher ${existingVoucher.code} berhasil diperbarui!',
          refresh: true,
        );
      } else {
        final newVoucher = StoreVoucherModel(
          id: '',
          storeId: storeId,
          code: code,
          title: title,
          scope: scope,
          applicableProductIds: scope == 'product' ? productIds : [],
          discountType: discountType,
          discountValue: val!,
          maxDiscount: discountType == 'percentage' ? maxD : null,
          minPurchase: minP!,
          startDate: hasStartDate ? startDate : null,
          usageLimit: parsedLimit,
          endDate: hasExpiry ? expiryDate : null,
          isActive: true,
        );
        await service.createVoucher(newVoucher);
        onCompleted(
          'Voucher $code berhasil dibuat! Berikan ke pembeli kenalan.',
          refresh: true,
        );
      }
    } catch (e) {
      onCompleted(
        isEditing
            ? 'Gagal memperbarui voucher: $e'
            : 'Gagal membuat voucher: $e',
        isError: true,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final existingVoucher = widget.existingVoucher;
    final isEditing = _isEditing;
    final isLocked = _isLocked;

    return AlertDialog(
      title: Text(
        isEditing
            ? 'Edit Voucher ${existingVoucher!.code}'
            : 'Buat Voucher & Harga Khusus',
      ),
      content: SizedBox(
        width: MediaQuery.of(context).size.width * 0.9,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (isLocked) ...[
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Colors.amber.shade50,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: Colors.amber.shade300),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Icons.lock_outline,
                        size: 18,
                        color: Colors.amber.shade900,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Voucher sudah terpakai ${existingVoucher!.usedCount}x. Lingkup, kode, tipe, nilai diskon, maks. diskon, min. belanja, dan tanggal mulai dikunci.',
                          style: TextStyle(
                            fontSize: 12,
                            color: Colors.amber.shade900,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
              ],

              // 1. DROPDOWN PALING ATAS: LINGKUP VOUCHER
              const Text(
                'Lingkup Voucher *',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
              ),
              const SizedBox(height: 6),
              DropdownButtonFormField<String>(
                isExpanded: true,
                initialValue: _selectedScope,
                decoration: const InputDecoration(
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                items: const [
                  DropdownMenuItem(
                    value: 'order',
                    child: Text(
                      'Per Order (Seluruh Belanja Toko)',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  DropdownMenuItem(
                    value: 'product',
                    child: Text(
                      'Per Produk Spesifik (Pilihan)',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
                onChanged: isLocked
                    ? null
                    : (val) {
                        if (val != null) {
                          setState(() {
                            _selectedScope = val;
                            if (_selectedScope == 'order' &&
                                _selectedType == 'fixed_price') {
                              _selectedType = 'nominal';
                            }
                          });
                        }
                      },
              ),
              const SizedBox(height: 4),
              Text(
                _selectedScope == 'order'
                    ? 'Voucher berlaku untuk total subtotal belanja toko (semua item).'
                    : 'Voucher HANYA memotong produk-produk tertentu yang Anda pilih.',
                style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
              ),
              const SizedBox(height: 14),

              // 1.5 SELECTOR MULTIPLE PRODUK SPESIFIK (JIKA SCOPE == 'product')
              if (_selectedScope == 'product') ...[
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Expanded(
                      child: Text(
                        'Pilih Produk yang Berlaku *',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 13,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '${_selectedProductIds.length} dipilih',
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppColors.primary,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                if (widget.storeProducts.isEmpty)
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: Colors.orange.shade50,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      widget.productsErrorMessage ??
                          'Toko belum memiliki produk aktif. Tambah produk terlebih dahulu.',
                      style: const TextStyle(
                        fontSize: 12,
                        color: Colors.orange,
                      ),
                    ),
                  )
                else
                  Container(
                    constraints: const BoxConstraints(maxHeight: 160),
                    decoration: BoxDecoration(
                      border: Border.all(color: Colors.grey.shade300),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: ListView.separated(
                      shrinkWrap: widget.storeProducts.length <= 4,
                      itemCount: widget.storeProducts.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (c, idx) {
                        final p = widget.storeProducts[idx];
                        final isChecked = _selectedProductIds.contains(p.id);
                        return CheckboxListTile(
                          dense: true,
                          value: isChecked,
                          title: Text(p.name, style: const TextStyle(fontSize: 13)),
                          subtitle: Text(
                            CurrencyFormatter.format(p.price),
                            style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
                          ),
                          onChanged: (val) {
                            setState(() {
                              if (val == true) {
                                _selectedProductIds.add(p.id);
                              } else {
                                _selectedProductIds.remove(p.id);
                              }
                            });
                          },
                        );
                      },
                    ),
                  ),
                const SizedBox(height: 4),
                Text(
                  'Jika buyer membeli beberapa barang di keranjang, hanya produk yang dicentang yang dipotong. Barang lain tetap harga normal.',
                  style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
                ),
                const SizedBox(height: 14),
              ],

              // 2. KODE VOUCHER
              TextField(
                controller: _codeCtrl,
                enabled: !isLocked,
                textCapitalization: TextCapitalization.characters,
                decoration: const InputDecoration(
                  labelText: 'Kode Voucher *',
                  hintText: 'Contoh: TEMAN-BUDI',
                  border: OutlineInputBorder(),
                  prefixIcon: Icon(Icons.tag),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Kode voucher yang dimasukkan oleh pembeli saat checkout.',
                style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
              ),
              const SizedBox(height: 12),

              // 3. CATATAN / JUDUL
              TextField(
                controller: _titleCtrl,
                decoration: const InputDecoration(
                  labelText: 'Catatan / Keterangan *',
                  hintText: 'Contoh: Diskon Pelanggan Baru / Promo Spesial',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Keterangan voucher untuk catatan pembukuan toko Anda.',
                style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
              ),
              const SizedBox(height: 12),

              // 4. TIPE POTONGAN
              DropdownButtonFormField<String>(
                isExpanded: true,
                initialValue: _selectedType,
                decoration: const InputDecoration(
                  labelText: 'Tipe Potongan *',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                items: [
                  const DropdownMenuItem(
                    value: 'nominal',
                    child: Text(
                      'Potongan Nominal (Rp)',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const DropdownMenuItem(
                    value: 'percentage',
                    child: Text(
                      'Potongan Persen (%)',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (_selectedScope == 'product')
                    const DropdownMenuItem(
                      value: 'fixed_price',
                      child: Text(
                        'Harga Khusus Baru (Set Harga Baru)',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: isLocked
                    ? null
                    : (val) {
                        if (val != null) {
                          setState(() => _selectedType = val);
                        }
                      },
              ),
              const SizedBox(height: 4),
              Text(
                _selectedType == 'nominal'
                    ? 'Memotong nominal rupiah langsung dari harga produk atau order.'
                    : _selectedType == 'percentage'
                        ? 'Memotong persentase diskon dari harga.'
                        : 'Mengubah harga produk target langsung menjadi harga baru yang ditentukan.',
                style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
              ),
              const SizedBox(height: 12),

              // 5. NILAI POTONGAN
              TextField(
                controller: _valueCtrl,
                enabled: !isLocked,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  labelText: _selectedType == 'nominal'
                      ? 'Nominal Potongan (Rp) *'
                      : _selectedType == 'percentage'
                          ? 'Persentase Diskon (%) *'
                          : 'Target Harga Baru Per Produk (Rp) *',
                  hintText: _selectedType == 'percentage' ? '15' : '50000',
                  border: const OutlineInputBorder(),
                  isDense: true,
                  prefixIcon: Icon(
                    _selectedType == 'percentage'
                        ? Icons.percent
                        : Icons.monetization_on_outlined,
                  ),
                ),
              ),
              const SizedBox(height: 4),
              Text(
                _selectedType == 'fixed_price'
                    ? 'Misal harga asli produk Rp 200.000, Anda set Rp 120.000, maka pembeli bayar Rp 120.000.'
                    : 'Masukkan angka tanpa titik atau tanda persen.',
                style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
              ),
              const SizedBox(height: 12),

              // 5.5 MAKSIMAL DISKON (OPSIONAL UNTUK PERSEN)
              if (_selectedType == 'percentage') ...[
                TextField(
                  controller: _maxDiscountCtrl,
                  enabled: !isLocked,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Maksimal Diskon (Rp, Opsional)',
                    hintText: 'Kosongkan jika tanpa batas',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 12),
              ],

              // 6. MINIMAL BELANJA
              TextField(
                controller: _minPurchaseCtrl,
                enabled: !isLocked,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Minimal Belanja (Rp)',
                  hintText: '0 (tanpa syarat)',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Isi 0 jika tidak ada syarat minimal total belanja toko.',
                style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
              ),
              const SizedBox(height: 12),

              // 7. KUOTA PEMAKAIAN
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text(
                  'Sekali Pakai Saja (1x)',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
                ),
                subtitle: Text(
                  'Voucher langsung tidak berlaku setelah digunakan satu kali.',
                  style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
                ),
                value: _isSingleUse,
                onChanged: (isLocked && existingVoucher!.usedCount > 1)
                    ? null
                    : (val) {
                        setState(() {
                          _isSingleUse = val;
                          if (val) {
                            _usageLimitCtrl.text = '1';
                          } else if (_usageLimitCtrl.text.trim() == '1') {
                            _usageLimitCtrl.text = '';
                          }
                        });
                      },
              ),
              if (!_isSingleUse) ...[
                TextField(
                  controller: _usageLimitCtrl,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: 'Batas Kuota (Opsional)',
                    hintText: isLocked
                        ? 'Minimal ${existingVoucher!.usedCount}'
                        : 'Kosongkan jika tak terbatas',
                    border: const OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 8),
              ],

              // 7.5 TANGGAL MULAI (OPSIONAL)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text(
                  'Atur Tanggal Mulai',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
                ),
                subtitle: Text(
                  _hasStartDate
                      ? 'Mulai berlaku: ${widget.formatDate(_startDate)}'
                      : 'Langsung berlaku saat disimpan.',
                  style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
                ),
                value: _hasStartDate,
                onChanged: isLocked
                    ? null
                    : (val) {
                        setState(() => _hasStartDate = val);
                      },
              ),
              if (_hasStartDate && !isLocked)
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton.icon(
                    icon: const Icon(Icons.event, size: 16),
                    label: const Text(
                      'Pilih Tanggal Mulai',
                      style: TextStyle(fontSize: 12),
                    ),
                    onPressed: () async {
                      final picked = await showDatePicker(
                        context: context,
                        initialDate: _startDate,
                        firstDate: DateTime(2024),
                        lastDate: DateTime.now().add(
                          const Duration(days: 365),
                        ),
                      );
                      if (picked != null && mounted) {
                        setState(() {
                          _startDate = DateTime(
                            picked.year,
                            picked.month,
                            picked.day,
                            0,
                            0,
                            0,
                          );
                        });
                      }
                    },
                  ),
                ),

              // 8. SWITCH BATAS TANGGAL
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text(
                  'Batasi Waktu Berlaku',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
                ),
                subtitle: Text(
                  _hasExpiry
                      ? 'Kedaluwarsa pada: ${widget.formatDate(_expiryDate)}'
                      : 'Voucher berlaku selamanya tanpa batas waktu kadaluwarsa.',
                  style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
                ),
                value: _hasExpiry,
                onChanged: (val) {
                  setState(() => _hasExpiry = val);
                },
              ),
              if (_hasExpiry)
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton.icon(
                    icon: const Icon(Icons.calendar_today, size: 16),
                    label: const Text(
                      'Atur Tanggal Kedaluwarsa',
                      style: TextStyle(fontSize: 12),
                    ),
                    onPressed: () async {
                      final now = DateTime.now();
                      final firstDate = _expiryDate.isBefore(now)
                          ? _expiryDate
                          : now;
                      final picked = await showDatePicker(
                        context: context,
                        initialDate: _expiryDate,
                        firstDate: firstDate,
                        lastDate: now.add(const Duration(days: 365)),
                      );
                      if (picked != null && mounted) {
                        setState(() {
                          _expiryDate = DateTime(
                            picked.year,
                            picked.month,
                            picked.day,
                            23,
                            59,
                            59,
                          );
                        });
                      }
                    },
                  ),
                ),

              if (isEditing)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text(
                    'Status Voucher Aktif',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
                  ),
                  value: _isActive,
                  onChanged: (val) {
                    setState(() => _isActive = val);
                  },
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Batal'),
        ),
        ElevatedButton(
          onPressed: _submit,
          child: Text(isEditing ? 'Simpan Perubahan' : 'Simpan Voucher'),
        ),
      ],
    );
  }
}
