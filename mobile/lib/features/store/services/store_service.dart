import 'package:mobile/core/config/supabase_provider.dart';
import 'package:mobile/features/store/models/store_model.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class StoreException implements Exception {
  final String message;

  StoreException(this.message);

  @override
  String toString() => message;
}

class StoreService {
  final SupabaseClient _supabase = supabase;

  static const String storeSelectColumns =
      'id, owner_id, name, slug, description, phone, address, province, city, district, postal_code, notes, biteship_area_id, latitude, longitude, local_ojek_enabled, local_ojek_rates, local_ekspedisi_enabled, local_ekspedisi_rates, status';

  Future<StoreModel?> getMyStore() async {
    final user = _supabase.auth.currentUser;

    if (user == null) {
      return null;
    }

    final response = await _supabase
        .from('stores')
        .select(storeSelectColumns)
        .eq('owner_id', user.id)
        .maybeSingle();

    if (response == null) {
      return null;
    }

    return StoreModel.fromMap(response);
  }

  Future<StoreModel?> getStoreById(String storeId) async {
    final response = await _supabase
        .from('stores')
        .select(storeSelectColumns)
        .eq('id', storeId)
        .maybeSingle();

    if (response == null) {
      return null;
    }

    return StoreModel.fromMap(response);
  }

  Future<StoreModel> updateStore({
    required String storeId,
    required String name,
    String? description,
    String? phone,
    String? address,
    String? province,
    String? city,
    String? district,
    String? postalCode,
    String? notes,
    String? biteshipAreaId,
    double? latitude,
    double? longitude,
  }) async {
    final response = await _supabase
        .from('stores')
        .update({
          'name': name,
          'description': description,
          'phone': phone,
          'address': address,
          'province': ?province,
          'city': ?city,
          'district': ?district,
          'postal_code': ?postalCode,
          'notes': notes,
          'biteship_area_id': ?biteshipAreaId,
          'latitude': ?latitude,
          'longitude': ?longitude,
          'updated_at': DateTime.now().toIso8601String(),
        })
        .eq('id', storeId)
        .select(storeSelectColumns)
        .single();

    return StoreModel.fromMap(response);
  }

  Future<StoreModel> createStore({
    required String name,
    required String slug,
    String? description,
    String? phone,
    String? address,
    String? province,
    String? city,
    String? district,
    String? postalCode,
    String? notes,
    String? biteshipAreaId,
    double? latitude,
    double? longitude,
  }) async {
    final user = _supabase.auth.currentUser;

    if (user == null) {
      throw Exception('User not logged in');
    }

    try {
      final response = await _supabase
          .from('stores')
          .insert({
            'owner_id': user.id,
            'name': name,
            'slug': slug,
            'description': description,
            'phone': phone,
            'address': address,
            'province': ?province,
            'city': ?city,
            'district': ?district,
            'postal_code': ?postalCode,
            'notes': ?notes,
            'biteship_area_id': ?biteshipAreaId,
            'latitude': ?latitude,
            'longitude': ?longitude,
            'status': 'pending',
          })
          .select(storeSelectColumns)
          .single();

      return StoreModel.fromMap(response);
    } on PostgrestException catch (error) {
      if (error.code == '23505') {
        if (error.message.contains('stores_slug_key')) {
          throw StoreException('Store name is already used');
        }

        if (error.message.contains('stores_owner_unique')) {
          throw StoreException('Your account already has a store');
        }
      }

      if (error.code == '42501') {
        throw StoreException(
          'Your account cannot create this store. Check your seller status or existing store.',
        );
      }

      throw StoreException(error.message);
    } catch (e) {
      throw StoreException('Terjadi kesalahan yang tidak terduga.');
    }
  }

  Future<Map<String, dynamic>> getSellerCartInsights(String storeId) async {
    try {
      final response = await _supabase.rpc(
        'get_seller_cart_insights',
        params: {'p_store_id': storeId},
      );

      return Map<String, dynamic>.from(response as Map);
    } catch (e) {
      throw StoreException('Gagal mengambil insight keranjang: $e');
    }
  }

  Future<List<Map<String, dynamic>>> getStoreRecommendationMetrics(
    String storeId,
  ) async {
    try {
      final response = await _supabase.rpc(
        'get_store_product_recommendation_metrics',
        params: {'p_store_id': storeId},
      );
      final list = response as List<dynamic>;
      return list.map((item) => Map<String, dynamic>.from(item as Map)).toList();
    } catch (_) {
      final products = await _supabase
          .from('products')
          .select('''
            id,
            name,
            price,
            original_price,
            discount_percent,
            discount_amount,
            stock,
            status,
            thumbnail_url,
            product_recommendations (
              id,
              priority,
              badge_text,
              is_active,
              formula_score,
              formula_mode
            )
          ''')
          .eq('store_id', storeId)
          .order('created_at', ascending: false)
          .limit(200);

      return (products as List<dynamic>).map((raw) {
        final map = Map<String, dynamic>.from(raw as Map);
        final recRaw = map['product_recommendations'];
        final rec = recRaw is List && recRaw.isNotEmpty
            ? Map<String, dynamic>.from(recRaw.first as Map)
            : (recRaw is Map ? Map<String, dynamic>.from(recRaw) : null);
        return {
          'product_id': map['id'],
          'product_name': map['name'],
          'price': map['price'],
          'original_price': map['original_price'] ?? map['price'],
          'discount_percent': map['discount_percent'] ?? 0,
          'discount_amount': map['discount_amount'] ?? 0,
          'stock': map['stock'] ?? 0,
          'status': map['status'] ?? 'draft',
          'thumbnail_url': map['thumbnail_url'],
          'sold_qty': 0,
          'avg_rating': 0,
          'review_count': 0,
          'cart_qty': 0,
          'recommendation_id': rec?['id'],
          'is_recommended': rec != null && (rec['is_active'] ?? true) == true,
          'priority': rec?['priority'] ?? 0,
          'badge_text': rec?['badge_text'],
          'formula_score': rec?['formula_score'] ?? 0,
          'formula_mode': rec?['formula_mode'] ?? 'manual',
        };
      }).toList();
    }
  }

  Future<void> saveProductRecommendation({
    required String productId,
    required int priority,
    String? badgeText,
    required bool isActive,
    double formulaScore = 0,
    String formulaMode = 'formula',
    Map<String, dynamic>? formulaBreakdown,
  }) async {
    await _supabase.from('product_recommendations').upsert(
      {
        'product_id': productId,
        'priority': priority,
        'badge_text': badgeText,
        'is_active': isActive,
        'formula_score': formulaScore,
        'formula_mode': formulaMode,
        'formula_breakdown': formulaBreakdown ?? {},
        'updated_at': DateTime.now().toIso8601String(),
      },
      onConflict: 'product_id',
    );
  }

  Future<void> removeProductRecommendation(String productId) async {
    await _supabase
        .from('product_recommendations')
        .delete()
        .eq('product_id', productId);
  }

  Future<int> applyAutoStoreRecommendations({
    required String storeId,
    int topN = 3,
  }) async {
    final res = await _supabase.rpc(
      'apply_auto_store_recommendations',
      params: {
        'p_store_id': storeId,
        'p_top_n': topN,
      },
    );
    if (res is Map) {
      return (res['applied_count'] as num?)?.toInt() ?? 0;
    }
    return 0;
  }

  Future<StoreModel> updateLocalShippingSettings({
    required String storeId,
    required bool localOjekEnabled,
    required List<LocalShippingRateTier> localOjekRates,
    required bool localEkspedisiEnabled,
    required List<LocalShippingRateTier> localEkspedisiRates,
  }) async {
    final response = await _supabase
        .from('stores')
        .update({
          'local_ojek_enabled': localOjekEnabled,
          'local_ojek_rates': localOjekRates.map((e) => e.toMap()).toList(),
          'local_ekspedisi_enabled': localEkspedisiEnabled,
          'local_ekspedisi_rates': localEkspedisiRates
              .map((e) => e.toMap())
              .toList(),
          'updated_at': DateTime.now().toIso8601String(),
        })
        .eq('id', storeId)
        .select(storeSelectColumns)
        .single();

    return StoreModel.fromMap(response);
  }

  Future<List<Map<String, dynamic>>> getStoreCouriers(String storeId) async {
    final res = await _supabase.rpc(
      'get_store_couriers',
      params: {'p_store_id': storeId},
    );
    if (res is List) {
      return res
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
    }
    return [];
  }

  Future<Map<String, dynamic>> assignStoreCourierByEmail({
    required String storeId,
    required String email,
    required String courierType,
  }) async {
    final res = await _supabase.rpc(
      'assign_store_courier_by_email',
      params: {
        'p_store_id': storeId,
        'p_email': email.trim().toLowerCase(),
        'p_courier_type': courierType,
      },
    );
    return Map<String, dynamic>.from(res as Map);
  }

  Future<void> removeStoreCourier(String assignmentId) async {
    await _supabase.rpc(
      'remove_store_courier',
      params: {'p_assignment_id': assignmentId},
    );
  }
}
