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
          .inFilter('status', ['published', 'active']);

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

    final isEditing = existingVoucher != null;
    final isLocked = isEditing && existingVoucher.usedCount > 0;

    final codeCtrl = TextEditingController(text: existingVoucher?.code ?? '');
    final titleCtrl = TextEditingController(text: existingVoucher?.title ?? '');
    final valueCtrl = TextEditingController(
      text: existingVoucher == null
          ? ''
          : (existingVoucher.discountValue % 1 == 0
                ? existingVoucher.discountValue.toStringAsFixed(0)
                : existingVoucher.discountValue.toString()),
    );
    final maxDiscountCtrl = TextEditingController(
      text: existingVoucher?.maxDiscount == null
          ? ''
          : (existingVoucher!.maxDiscount! % 1 == 0
                ? existingVoucher.maxDiscount!.toStringAsFixed(0)
                : existingVoucher.maxDiscount!.toString()),
    );
    final minPurchaseCtrl = TextEditingController(
      text: existingVoucher == null
          ? '0'
          : existingVoucher.minPurchase.toStringAsFixed(0),
    );
    final usageLimitCtrl = TextEditingController(
      text: existingVoucher?.usageLimit?.toString() ?? '',
    );

    String selectedScope = existingVoucher?.scope ?? 'order';
    List<String> selectedProductIds = List<String>.from(
      existingVoucher?.applicableProductIds ?? const [],
    );
    String selectedType = existingVoucher?.discountType ?? 'nominal';
    bool isSingleUse = existingVoucher == null
        ? true
        : existingVoucher.usageLimit == 1;
    bool hasStartDate = existingVoucher?.startDate != null;
    DateTime startDate = existingVoucher?.startDate ?? DateTime.now();
    bool hasExpiry = existingVoucher == null
        ? true
        : existingVoucher.endDate != null;
    DateTime expiryDate =
        existingVoucher?.endDate ??
        DateTime.now().add(const Duration(days: 7));
    bool isActive = existingVoucher?.isActive ?? true;

    showDialog(
      context: context,
      builder: (dialogCtx) {
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            return AlertDialog(
              title: Text(
                isEditing
                    ? 'Edit Voucher ${existingVoucher.code}'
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
                                  'Voucher sudah terpakai ${existingVoucher.usedCount}x. Lingkup, kode, tipe, nilai diskon, maks. diskon, min. belanja, dan tanggal mulai dikunci.',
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
                        initialValue: selectedScope,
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
                                  setModalState(() {
                                    selectedScope = val;
                                    if (selectedScope == 'order' &&
                                        selectedType == 'fixed_price') {
                                      selectedType = 'nominal';
                                    }
                                  });
                                }
                              },
                      ),
                      const SizedBox(height: 4),
                      Text(
                        selectedScope == 'order'
                            ? 'Voucher berlaku untuk total subtotal belanja toko (semua item).'
                            : 'Voucher HANYA memotong produk-produk tertentu yang Anda pilih.',
                        style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
                      ),
                      const SizedBox(height: 14),

                      // 1.5 SELECTOR MULTIPLE PRODUK SPESIFIK (JIKA SCOPE == 'product')
                      if (selectedScope == 'product') ...[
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
                              '${selectedProductIds.length} dipilih',
                              style: const TextStyle(
                                fontSize: 12,
                                color: AppColors.primary,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        if (_storeProducts.isEmpty)
                          Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: Colors.orange.shade50,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              _productsErrorMessage ??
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
                              shrinkWrap: true,
                              itemCount: _storeProducts.length,
                              separatorBuilder: (_, _) => const Divider(height: 1),
                              itemBuilder: (c, idx) {
                                final p = _storeProducts[idx];
                                final isChecked = selectedProductIds.contains(p.id);
                                return CheckboxListTile(
                                  dense: true,
                                  value: isChecked,
                                  title: Text(p.name, style: const TextStyle(fontSize: 13)),
                                  subtitle: Text(
                                    CurrencyFormatter.format(p.price),
                                    style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
                                  ),
                                  onChanged: (val) {
                                    setModalState(() {
                                      if (val == true) {
                                        selectedProductIds.add(p.id);
                                      } else {
                                        selectedProductIds.remove(p.id);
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
                        controller: codeCtrl,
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
                        controller: titleCtrl,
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
                        initialValue: selectedType,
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
                          if (selectedScope == 'product')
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
                                  setModalState(() => selectedType = val);
                                }
                              },
                      ),
                      const SizedBox(height: 4),
                      Text(
                        selectedType == 'nominal'
                            ? 'Memotong nominal rupiah langsung dari harga produk atau order.'
                            : selectedType == 'percentage'
                                ? 'Memotong persentase diskon dari harga.'
                                : 'Mengubah harga produk target langsung menjadi harga baru yang ditentukan.',
                        style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
                      ),
                      const SizedBox(height: 12),

                      // 5. NILAI POTONGAN
                      TextField(
                        controller: valueCtrl,
                        enabled: !isLocked,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        decoration: InputDecoration(
                          labelText: selectedType == 'nominal'
                              ? 'Nominal Potongan (Rp) *'
                              : selectedType == 'percentage'
                                  ? 'Persentase Diskon (%) *'
                                  : 'Target Harga Baru Per Produk (Rp) *',
                          hintText: selectedType == 'percentage' ? '15' : '50000',
                          border: const OutlineInputBorder(),
                          isDense: true,
                          prefixIcon: Icon(
                            selectedType == 'percentage'
                                ? Icons.percent
                                : Icons.monetization_on_outlined,
                          ),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        selectedType == 'fixed_price'
                            ? 'Misal harga asli produk Rp 200.000, Anda set Rp 120.000, maka pembeli bayar Rp 120.000.'
                            : 'Masukkan angka tanpa titik atau tanda persen.',
                        style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
                      ),
                      const SizedBox(height: 12),

                      // 5.5 MAKSIMAL DISKON (OPSIONAL UNTUK PERSEN)
                      if (selectedType == 'percentage') ...[
                        TextField(
                          controller: maxDiscountCtrl,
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
                        controller: minPurchaseCtrl,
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
                        value: isSingleUse,
                        onChanged: (isLocked && existingVoucher.usedCount > 1)
                            ? null
                            : (val) {
                                setModalState(() {
                                  isSingleUse = val;
                                  if (val) {
                                    usageLimitCtrl.text = '1';
                                  } else if (usageLimitCtrl.text.trim() == '1') {
                                    usageLimitCtrl.text = '';
                                  }
                                });
                              },
                      ),
                      if (!isSingleUse) ...[
                        TextField(
                          controller: usageLimitCtrl,
                          keyboardType: TextInputType.number,
                          decoration: InputDecoration(
                            labelText: 'Batas Kuota (Opsional)',
                            hintText: isLocked
                                ? 'Minimal ${existingVoucher.usedCount}'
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
                          hasStartDate
                              ? 'Mulai berlaku: ${_formatDate(startDate)}'
                              : 'Langsung berlaku saat disimpan.',
                          style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
                        ),
                        value: hasStartDate,
                        onChanged: isLocked
                            ? null
                            : (val) {
                                setModalState(() => hasStartDate = val);
                              },
                      ),
                      if (hasStartDate && !isLocked)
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
                                context: ctx,
                                initialDate: startDate,
                                firstDate: DateTime(2024),
                                lastDate: DateTime.now().add(
                                  const Duration(days: 365),
                                ),
                              );
                              if (picked != null) {
                                setModalState(() {
                                  startDate = DateTime(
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
                          hasExpiry
                              ? 'Kedaluwarsa pada: ${_formatDate(expiryDate)}'
                              : 'Voucher berlaku selamanya tanpa batas waktu kadaluwarsa.',
                          style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
                        ),
                        value: hasExpiry,
                        onChanged: (val) {
                          setModalState(() => hasExpiry = val);
                        },
                      ),
                      if (hasExpiry)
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
                              final firstDate = expiryDate.isBefore(now)
                                  ? expiryDate
                                  : now;
                              final picked = await showDatePicker(
                                context: ctx,
                                initialDate: expiryDate,
                                firstDate: firstDate,
                                lastDate: now.add(const Duration(days: 365)),
                              );
                              if (picked != null) {
                                setModalState(() {
                                  expiryDate = DateTime(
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
                          value: isActive,
                          onChanged: (val) {
                            setModalState(() => isActive = val);
                          },
                        ),
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogCtx),
                  child: const Text('Batal'),
                ),
                ElevatedButton(
                  onPressed: () async {
                    final code = codeCtrl.text.trim().toUpperCase();
                    final title = titleCtrl.text.trim();
                    final val = double.tryParse(valueCtrl.text.trim());
                    final rawMaxD = maxDiscountCtrl.text.trim();
                    final maxD = rawMaxD.isEmpty
                        ? null
                        : double.tryParse(rawMaxD);
                    final rawMinP = minPurchaseCtrl.text.trim();
                    final minP = rawMinP.isEmpty ? 0.0 : double.tryParse(rawMinP);
                    final rawLimit = usageLimitCtrl.text.trim();
                    final int? parsedLimit;
                    if (isSingleUse) {
                      parsedLimit = 1;
                    } else if (rawLimit.isEmpty) {
                      parsedLimit = null;
                    } else {
                      final temp = int.tryParse(rawLimit);
                      if (temp == null || temp <= 0) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Batas kuota harus berupa angka lebih dari 0'),
                          ),
                        );
                        return;
                      }
                      parsedLimit = temp;
                    }

                    if (title.isEmpty) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('Catatan / keterangan voucher wajib diisi'),
                        ),
                      );
                      return;
                    }

                    if (!isLocked) {
                      if (code.isEmpty || val == null || val <= 0) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Lengkapi kode, catatan, dan nilai diskon lebih dari 0'),
                          ),
                        );
                        return;
                      }

                      if (selectedType == 'percentage' && val > 100) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Persentase diskon tidak boleh melebihi 100%'),
                          ),
                        );
                        return;
                      }

                      if (selectedType == 'percentage' &&
                          rawMaxD.isNotEmpty &&
                          (maxD == null || maxD <= 0)) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Maksimal diskon harus lebih dari 0'),
                          ),
                        );
                        return;
                      }

                      if (minP == null || minP < 0) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Minimal belanja tidak boleh bernilai negatif'),
                          ),
                        );
                        return;
                      }
                    }

                    if (selectedScope == 'product' && selectedProductIds.isEmpty) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('Pilih minimal 1 produk spesifik untuk voucher per produk'),
                        ),
                      );
                      return;
                    }

                    if (isEditing &&
                        parsedLimit != null &&
                        parsedLimit < existingVoucher.usedCount) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            'Batas kuota tidak boleh kurang dari jumlah terpakai (${existingVoucher.usedCount}).',
                          ),
                        ),
                      );
                      return;
                    }

                    Navigator.pop(dialogCtx);
                    try {
                      final service = ref.read(voucherServiceProvider);
                      if (isEditing) {
                        await service.updateVoucher(
                          voucherId: existingVoucher.id,
                          storeId: storeId,
                          usedCount: existingVoucher.usedCount,
                          code: isLocked ? null : code,
                          title: title,
                          scope: isLocked ? null : selectedScope,
                          applicableProductIds: selectedScope == 'product'
                              ? selectedProductIds
                              : const [],
                          discountType: isLocked ? null : selectedType,
                          discountValue: isLocked ? null : val,
                          maxDiscount: isLocked
                              ? null
                              : (selectedType == 'percentage' ? maxD : null),
                          minPurchase: isLocked ? null : minP,
                          startDate: isLocked
                              ? null
                              : (hasStartDate ? startDate : null),
                          endDate: hasExpiry ? expiryDate : null,
                          usageLimit: parsedLimit,
                          isActive: isActive,
                        );
                        if (!mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              'Voucher ${existingVoucher.code} berhasil diperbarui!',
                            ),
                            backgroundColor: Colors.green.shade700,
                          ),
                        );
                      } else {
                        final newVoucher = StoreVoucherModel(
                          id: '',
                          storeId: storeId,
                          code: code,
                          title: title,
                          scope: selectedScope,
                          applicableProductIds: selectedScope == 'product'
                              ? selectedProductIds
                              : [],
                          discountType: selectedType,
                          discountValue: val!,
                          maxDiscount: selectedType == 'percentage' ? maxD : null,
                          minPurchase: minP!,
                          startDate: hasStartDate ? startDate : null,
                          usageLimit: parsedLimit,
                          endDate: hasExpiry ? expiryDate : null,
                          isActive: true,
                        );
                        await service.createVoucher(newVoucher);
                        if (!mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              'Voucher $code berhasil dibuat! Berikan ke pembeli kenalan.',
                            ),
                            backgroundColor: Colors.green.shade700,
                          ),
                        );
                      }
                      _fetchVouchersAndProducts();
                    } catch (e) {
                      if (!mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            isEditing
                                ? 'Gagal memperbarui voucher: $e'
                                : 'Gagal membuat voucher: $e',
                          ),
                          backgroundColor: Colors.red,
                        ),
                      );
                    }
                  },
                  child: Text(isEditing ? 'Simpan Perubahan' : 'Simpan Voucher'),
                ),
              ],
            );
          },
        );
      },
    ).whenComplete(() {
      codeCtrl.dispose();
      titleCtrl.dispose();
      valueCtrl.dispose();
      maxDiscountCtrl.dispose();
      minPurchaseCtrl.dispose();
      usageLimitCtrl.dispose();
    });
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
        title: const Text('Voucher Toko & Harga Khusus'),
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
