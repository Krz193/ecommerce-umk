import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mobile/core/config/supabase_provider.dart';
import 'package:mobile/features/voucher/models/store_voucher_model.dart';

final voucherServiceProvider = Provider<VoucherService>((ref) {
  return VoucherService();
});

Map<String, dynamic> buildVoucherUpdatePayload({
  required int usedCount,
  String? code,
  required String title,
  String? scope,
  List<String>? applicableProductIds,
  String? discountType,
  double? discountValue,
  double? maxDiscount,
  double? minPurchase,
  DateTime? startDate,
  DateTime? endDate,
  int? usageLimit,
  required bool isActive,
  DateTime? updatedAt,
}) {
  final cleanTitle = title.trim();
  if (cleanTitle.isEmpty) {
    throw ArgumentError('Judul/catatan voucher wajib diisi.');
  }
  if (usageLimit != null && usageLimit < usedCount) {
    throw ArgumentError(
      'Kuota pemakaian tidak boleh kurang dari jumlah terpakai ($usedCount).',
    );
  }

  final payload = <String, dynamic>{
    'title': cleanTitle,
    'end_date': endDate?.toIso8601String(),
    'usage_limit': usageLimit,
    'is_active': isActive,
    'updated_at': (updatedAt ?? DateTime.now()).toIso8601String(),
  };

  if (applicableProductIds != null) {
    payload['applicable_product_ids'] = applicableProductIds.isNotEmpty
        ? applicableProductIds
        : null;
  }

  if (usedCount == 0) {
    final effectiveScope = scope;
    final effectiveType = discountType;
    if (effectiveScope == 'product' &&
        (applicableProductIds == null || applicableProductIds.isEmpty)) {
      throw ArgumentError('Voucher per produk wajib memilih minimal 1 produk.');
    }
    if (minPurchase != null && minPurchase < 0) {
      throw ArgumentError('Minimal belanja tidak boleh negatif.');
    }
    if (discountValue != null && discountValue <= 0) {
      throw ArgumentError('Nilai diskon harus lebih dari 0.');
    }
    if (effectiveType == 'percentage' &&
        discountValue != null &&
        discountValue > 100) {
      throw ArgumentError(
        'Persentase diskon harus berada di antara 1% hingga 100%.',
      );
    }

    if (code != null) {
      payload['code'] = code.toUpperCase().trim();
    }
    if (effectiveScope != null) {
      payload['scope'] = effectiveScope;
      if (effectiveScope == 'order') {
        payload['applicable_product_ids'] = null;
      }
    }
    if (effectiveType != null) {
      payload['discount_type'] = effectiveType;
    }
    if (discountValue != null) {
      payload['discount_value'] = discountValue;
    }
    payload['max_discount'] = maxDiscount;
    if (minPurchase != null) {
      payload['min_purchase'] = minPurchase;
    }
    payload['start_date'] = startDate?.toIso8601String();
  }

  return payload;
}

class VoucherService {
  Future<List<StoreVoucherModel>> getStoreVouchers(String storeId) async {
    final response = await supabase
        .from('store_vouchers')
        .select()
        .eq('store_id', storeId)
        .order('created_at', ascending: false);

    return (response as List)
        .map((item) => StoreVoucherModel.fromMap(item as Map<String, dynamic>))
        .toList();
  }

  Future<StoreVoucherModel> createVoucher(StoreVoucherModel voucher) async {
    final data = voucher.toMap();
    data.remove('used_count');

    final response = await supabase
        .from('store_vouchers')
        .insert(data)
        .select()
        .single();

    return StoreVoucherModel.fromMap(response);
  }

  /// Memperbarui voucher toko. Jika voucher sudah pernah dipakai (usedCount > 0),
  /// field finansial/kode/tanggal mulai dikunci dan hanya field aman yang dikirim.
  Future<StoreVoucherModel> updateVoucher({
    required String voucherId,
    required String storeId,
    required int usedCount,
    String? code,
    required String title,
    String? scope,
    List<String>? applicableProductIds,
    String? discountType,
    double? discountValue,
    double? maxDiscount,
    double? minPurchase,
    DateTime? startDate,
    DateTime? endDate,
    int? usageLimit,
    required bool isActive,
  }) async {
    final payload = buildVoucherUpdatePayload(
      usedCount: usedCount,
      code: code,
      title: title,
      scope: scope,
      applicableProductIds: applicableProductIds,
      discountType: discountType,
      discountValue: discountValue,
      maxDiscount: maxDiscount,
      minPurchase: minPurchase,
      startDate: startDate,
      endDate: endDate,
      usageLimit: usageLimit,
      isActive: isActive,
    );

    final response = await supabase
        .from('store_vouchers')
        .update(payload)
        .eq('id', voucherId)
        .eq('store_id', storeId)
        .select()
        .single();

    return StoreVoucherModel.fromMap(response);
  }

  Future<void> toggleVoucherStatus(String voucherId, bool isActive) async {
    await supabase
        .from('store_vouchers')
        .update({'is_active': isActive, 'updated_at': DateTime.now().toIso8601String()})
        .eq('id', voucherId);
  }

  Future<void> deleteVoucher(String voucherId) async {
    await supabase.from('store_vouchers').delete().eq('id', voucherId);
  }

  /// Memvalidasi voucher dari sisi server (Zero Client Trust)
  Future<Map<String, dynamic>> validateVoucher({
    required String code,
    required String storeId,
    required int subtotal,
    List<Map<String, dynamic>> items = const [],
  }) async {
    final cleanCode = code.toUpperCase().trim();
    if (cleanCode.isEmpty) {
      return {'valid': false, 'message': 'Kode voucher tidak boleh kosong'};
    }

    try {
      final response = await supabase.rpc(
        'validate_and_apply_voucher',
        params: {
          'p_code': cleanCode,
          'p_store_id': storeId,
          'p_subtotal': subtotal,
          'p_items': items,
        },
      );

      return Map<String, dynamic>.from(response as Map);
    } catch (e) {
      return {
        'valid': false,
        'message': 'Gagal memeriksa voucher: ${e.toString().replaceAll('Exception: ', '')}',
      };
    }
  }
}
