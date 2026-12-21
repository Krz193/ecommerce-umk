import 'dart:async';
import 'dart:io';

import 'package:mobile/core/config/supabase_provider.dart';
import 'package:mobile/core/utils/error_formatter.dart';
import 'package:mobile/features/order/models/order_detail_model.dart';
import 'package:mobile/features/order/models/order_model.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class OrderStatusException implements Exception {
  final String message;

  OrderStatusException(this.message);

  @override
  String toString() => message;
}

class OrderStatusService {
  final SupabaseClient _supabase = supabase;

  String _extractFunctionError(FunctionException fe, String fallback) {
    if (fe.details is Map) {
      final map = fe.details as Map;
      return map['error']?.toString() ?? map['message']?.toString() ?? fallback;
    }
    if (fe.details is String && (fe.details as String).isNotEmpty) {
      return fe.details as String;
    }
    if (fe.reasonPhrase != null) {
      return fe.reasonPhrase!;
    }
    return fallback;
  }

  Future<OrderModel> shipOrder({
    required String orderId,
    required String shippingProvider,
    String? trackingNumber,
    String? driverName,
    String? driverPhone,
  }) {
    return updateOrderStatus(
      orderId: orderId,
      status: 'shipped',
      shippingProvider: shippingProvider,
      trackingNumber: trackingNumber,
      driverName: driverName,
      driverPhone: driverPhone,
    );
  }

  Future<OrderModel> confirmReceived({required String orderId}) {
    return updateOrderStatus(orderId: orderId, status: 'completed');
  }

  Future<OrderModel> cancelPendingOrder({required String orderId}) async {
    try {
      final response = await _supabase.functions
          .invoke(
            'update-order-status',
            body: {'order_id': orderId, 'action': 'cancel_pending'},
          )
          .timeout(const Duration(seconds: 15));

      if (response.status != 200) {
        final data = response.data;
        if (data is Map && data['error'] != null) {
          throw OrderStatusException(data['error'].toString());
        }
        throw OrderStatusException('Gagal membatalkan pesanan');
      }

      final data = response.data;
      if (data is! Map || data['order'] == null) {
        throw OrderStatusException('Gagal membaca data pesanan dari server');
      }

      return OrderModel.fromJson(Map<String, dynamic>.from(data['order']));
    } on FunctionException catch (fe) {
      throw OrderStatusException(
        _extractFunctionError(fe, 'Gagal membatalkan pesanan'),
      );
    } on TimeoutException catch (e) {
      throw OrderStatusException(formatUserFriendlyError(e));
    } on SocketException catch (e) {
      throw OrderStatusException(formatUserFriendlyError(e));
    } catch (e) {
      if (e is OrderStatusException) rethrow;
      throw OrderStatusException('Terjadi kendala: $e');
    }
  }

  Future<OrderDetailModel?> syncOrderTracking({required String orderId}) async {
    try {
      final response = await _supabase.functions
          .invoke(
            'update-order-status',
            body: {'order_id': orderId, 'action': 'sync_tracking'},
          )
          .timeout(const Duration(seconds: 15));

      if (response.status != 200) {
        final data = response.data;
        if (data is Map && data['error'] != null) {
          throw OrderStatusException(data['error'].toString());
        }
        throw OrderStatusException('Gagal menyinkronkan status pengiriman');
      }

      final data = response.data;
      if (data is Map && data['order'] is Map) {
        return OrderDetailModel.fromJson(
          Map<String, dynamic>.from(data['order'] as Map),
        );
      }
      return null;
    } on FunctionException catch (fe) {
      throw OrderStatusException(
        _extractFunctionError(fe, 'Gagal menyinkronkan pelacakan pengiriman'),
      );
    } on TimeoutException catch (e) {
      throw OrderStatusException(formatUserFriendlyError(e));
    } on SocketException catch (e) {
      throw OrderStatusException(formatUserFriendlyError(e));
    } catch (e) {
      if (e is OrderStatusException) rethrow;
      throw OrderStatusException('Terjadi kendala sinkronisasi: $e');
    }
  }

  Future<OrderModel> updateOrderStatus({
    required String orderId,
    required String status,
    String? shippingProvider,
    String? trackingNumber,
    String? driverName,
    String? driverPhone,
  }) async {
    final body = <String, dynamic>{
      'order_id': orderId,
      'status': status,
      'shipping_provider': ?shippingProvider,
      'tracking_number': ?trackingNumber,
      'driver_name': ?driverName,
      'driver_phone': ?driverPhone,
    };

    try {
      final response = await _supabase.functions
          .invoke('update-order-status', body: body)
          .timeout(const Duration(seconds: 15));

      if (response.status != 200) {
        final data = response.data;

        if (data is Map && data['error'] != null) {
          throw OrderStatusException(data['error'].toString());
        }

        throw OrderStatusException('Gagal memperbarui status pesanan');
      }

      final data = response.data;

      if (data is! Map || data['order'] == null) {
        throw OrderStatusException('Gagal membaca data pesanan dari server');
      }

      return OrderModel.fromJson(Map<String, dynamic>.from(data['order']));
    } on FunctionException catch (fe) {
      throw OrderStatusException(
        _extractFunctionError(fe, 'Gagal memproses pesanan pengiriman'),
      );
    } on TimeoutException catch (e) {
      throw OrderStatusException(formatUserFriendlyError(e));
    } on SocketException catch (e) {
      throw OrderStatusException(formatUserFriendlyError(e));
    } catch (e) {
      if (e is OrderStatusException) rethrow;
      throw OrderStatusException('Terjadi kendala: $e');
    }
  }
}
