import 'dart:convert';

const notificationShellRoutes = {
  '/home',
  '/explore',
  '/orders',
  '/account',
  '/feedback',
};

/// Validates and normalizes an internal GoRouter route from a notification.
/// Falls back to `/notifications` when empty, relative, protocol-relative,
/// or pointing to an external URL.
String resolveNotificationRoute(String? raw) {
  final route = raw?.trim() ?? '';
  if (route.isEmpty ||
      !route.startsWith('/') ||
      route.startsWith('//') ||
      route.contains('://')) {
    return '/notifications';
  }
  return route;
}

class PushPayload {
  final String? notificationId;
  final String route;
  final String category;
  final String type;

  const PushPayload({
    this.notificationId,
    required this.route,
    this.category = 'system',
    this.type = 'general',
  });

  factory PushPayload.fromData(Map<String, dynamic> data) {
    final rawId = data['notification_id']?.toString().trim();
    final notificationId =
        (rawId == null || rawId.isEmpty) ? null : rawId;

    return PushPayload(
      notificationId: notificationId,
      route: resolveNotificationRoute(data['target_route']?.toString()),
      category: _nonEmptyOr(data['category']?.toString(), 'system'),
      type: _nonEmptyOr(data['type']?.toString(), 'general'),
    );
  }

  String toJsonString() => jsonEncode({
        'notification_id': notificationId ?? '',
        'target_route': route,
        'category': category,
        'type': type,
      });

  static PushPayload? fromJsonString(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        return PushPayload.fromData(Map<String, dynamic>.from(decoded));
      }
    } catch (_) {
      return null;
    }
    return null;
  }

  static String _nonEmptyOr(String? value, String fallback) {
    final trimmed = value?.trim() ?? '';
    return trimmed.isEmpty ? fallback : trimmed;
  }
}
