import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mobile/core/theme/app_colors.dart';
import 'package:mobile/core/utils/currency_formatter.dart';
import 'package:mobile/core/utils/date_formatter.dart';
import 'package:mobile/features/flash_sale/models/sale_event_model.dart';
import 'package:mobile/features/flash_sale/providers/flash_sale_provider.dart';

String formatCountdownDuration(Duration d) {
  final totalSeconds = d.inSeconds.clamp(0, 86400 * 99);
  final days = totalSeconds ~/ 86400;
  final hours = (totalSeconds % 86400) ~/ 3600;
  final minutes = (totalSeconds % 3600) ~/ 60;
  final seconds = totalSeconds % 60;
  final hms =
      '${hours.toString().padLeft(2, '0')}:${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
  return days > 0 ? '${days}h $hms' : hms;
}

class FlashSaleHomeSection extends ConsumerStatefulWidget {
  const FlashSaleHomeSection({super.key});

  @override
  ConsumerState<FlashSaleHomeSection> createState() =>
      _FlashSaleHomeSectionState();
}

class _FlashSaleHomeSectionState extends ConsumerState<FlashSaleHomeSection> {
  bool _showUpcoming = false;

  @override
  Widget build(BuildContext context) {
    final eventsAsync = ref.watch(publicSaleEventsProvider);

    return eventsAsync.when(
      loading: () => const SizedBox.shrink(),
      error: (_, _) => const SizedBox.shrink(),
      data: (events) {
        final ongoingEvents = events.where((e) => e.isOngoing).toList();
        final upcomingEvents = events.where((e) => e.isUpcoming).toList();

        if (ongoingEvents.isEmpty && upcomingEvents.isEmpty) {
          return const SizedBox.shrink();
        }

        final showUpcomingTab =
            _showUpcoming && upcomingEvents.isNotEmpty || ongoingEvents.isEmpty;
        final visibleEvents = showUpcomingTab ? upcomingEvents : ongoingEvents;
        final primaryEvent = visibleEvents.first;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: showUpcomingTab
                      ? [const Color(0xFF1E293B), const Color(0xFF334155)]
                      : [const Color(0xFFEA580C), const Color(0xFFFB923C)],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.circular(20),
                boxShadow: [
                  BoxShadow(
                    color: (showUpcomingTab
                            ? const Color(0xFF1E293B)
                            : AppColors.primary)
                        .withValues(alpha: 0.18),
                    blurRadius: 16,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(
                        Icons.bolt_rounded,
                        color: Colors.white,
                        size: 20,
                      ),
                      const SizedBox(width: 4),
                      const Text(
                        'Flash Sale',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                          color: Colors.white,
                        ),
                      ),
                      const SizedBox(width: 8),
                      _FlashSaleCountdownPill(
                        event: primaryEvent,
                        isUpcoming: showUpcomingTab,
                      ),
                      const Spacer(),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      if (ongoingEvents.isNotEmpty)
                        _buildTabChip(
                          label: 'Aktif (${ongoingEvents.length})',
                          selected: !showUpcomingTab,
                          onTap: () => setState(() => _showUpcoming = false),
                        ),
                      if (ongoingEvents.isNotEmpty && upcomingEvents.isNotEmpty)
                        const SizedBox(width: 8),
                      if (upcomingEvents.isNotEmpty)
                        _buildTabChip(
                          label: 'Akan Datang (${upcomingEvents.length})',
                          selected: showUpcomingTab,
                          onTap: () => setState(() => _showUpcoming = true),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  ...visibleEvents.map(
                    (event) => Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  event.title,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 13,
                                    color: Colors.white,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              Text(
                                showUpcomingTab
                                    ? 'Mulai ${DateFormatter.format(event.startTime)}'
                                    : (event.storeName ?? 'Promo Platform'),
                                style: TextStyle(
                                  fontSize: 11,
                                  color: Colors.white.withValues(alpha: 0.85),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          SizedBox(
                            height: 236,
                            child: ListView.separated(
                              scrollDirection: Axis.horizontal,
                              addRepaintBoundaries: true,
                              itemCount: event.items.length,
                              separatorBuilder: (_, _) =>
                                  const SizedBox(width: 10),
                              itemBuilder: (context, index) {
                                final item = event.items[index];
                                return _FlashSaleProductCard(
                                  item: item,
                                  isUpcoming: showUpcomingTab,
                                );
                              },
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),
          ],
        );
      },
    );
  }

  Widget _buildTabChip({
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
        decoration: BoxDecoration(
          color: selected ? Colors.white : Colors.white.withValues(alpha: 0.18),
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w700,
            color: selected ? AppColors.ctaDark : Colors.white,
          ),
        ),
      ),
    );
  }
}

class _FlashSaleProductCard extends StatelessWidget {
  final SaleEventItemModel item;
  final bool isUpcoming;

  const _FlashSaleProductCard({
    required this.item,
    required this.isUpcoming,
  });

  @override
  Widget build(BuildContext context) {
    final product = item.product;
    if (product == null) return const SizedBox.shrink();

    final discountPct = item.effectiveDiscountPercent(product.price);
    final quotaText = item.saleQuota != null
        ? 'Terjual ${item.soldCount}/${item.saleQuota}'
        : 'Promo Terbatas';

    return GestureDetector(
      onTap: () => context.push('/products/${product.id}'),
      child: Container(
        width: 148,
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(16),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.08),
              blurRadius: 10,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Stack(
              children: [
                ClipRRect(
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(16),
                  ),
                  child: product.thumbnailUrl != null
                      ? Image.network(
                          product.thumbnailUrl!,
                          height: 102,
                          width: double.infinity,
                          fit: BoxFit.cover,
                          cacheWidth: 360,
                          gaplessPlayback: true,
                          filterQuality: FilterQuality.low,
                          errorBuilder: (_, _, _) => Container(
                            height: 102,
                            color: Colors.grey.shade200,
                            alignment: Alignment.center,
                            child: const Icon(Icons.image_not_supported_outlined),
                          ),
                        )
                      : Container(
                          height: 102,
                          color: Colors.grey.shade200,
                          alignment: Alignment.center,
                          child: const Icon(Icons.shopping_bag_outlined),
                        ),
                ),
                if (discountPct > 0)
                  Positioned(
                    top: 6,
                    left: 6,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFFDC2626),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        '-$discountPct%',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      product.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const Spacer(),
                    Text(
                      CurrencyFormatter.format(product.price),
                      style: TextStyle(
                        fontSize: 10,
                        color: Colors.grey.shade500,
                        decoration: TextDecoration.lineThrough,
                      ),
                    ),
                    Text(
                      isUpcoming
                          ? 'Segera: ${CurrencyFormatter.format(item.salePrice)}'
                          : CurrencyFormatter.format(item.salePrice),
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.bold,
                        color: isUpcoming
                            ? Colors.indigo.shade700
                            : AppColors.primaryHover,
                      ),
                    ),
                    const SizedBox(height: 4),
                    if (item.saleQuota != null) ...[
                      ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: LinearProgressIndicator(
                          value: item.soldRatio,
                          minHeight: 5,
                          backgroundColor: Colors.orange.shade100,
                          color: const Color(0xFFDC2626),
                        ),
                      ),
                      const SizedBox(height: 2),
                    ],
                    Text(
                      quotaText,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 10,
                        color: Colors.grey.shade700,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FlashSaleCountdownPill extends StatefulWidget {
  final SaleEventModel event;
  final bool isUpcoming;

  const _FlashSaleCountdownPill({
    required this.event,
    required this.isUpcoming,
  });

  @override
  State<_FlashSaleCountdownPill> createState() =>
      _FlashSaleCountdownPillState();
}

class _FlashSaleCountdownPillState extends State<_FlashSaleCountdownPill> {
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) {
        setState(() {});
      }
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Flexible(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: AppColors.ctaDark,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(
          '${widget.isUpcoming ? 'Mulai dalam' : 'Berakhir'} ${formatCountdownDuration(widget.event.countdownRemaining)}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 11,
            fontWeight: FontWeight.bold,
            fontFeatures: [FontFeature.tabularFigures()],
          ),
        ),
      ),
    );
  }
}
