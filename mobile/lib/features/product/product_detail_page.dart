import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'package:mobile/core/theme/app_colors.dart';
import 'package:mobile/features/flash_sale/models/sale_event_model.dart';
import 'package:mobile/features/flash_sale/providers/flash_sale_provider.dart';
import 'package:mobile/features/flash_sale/widgets/flash_sale_home_section.dart';
import 'package:mobile/features/product/providers/product_detail_provider.dart';
import 'package:mobile/features/cart/services/cart_service.dart';
import 'package:mobile/features/cart/providers/cart_provider.dart';
import 'package:mobile/features/cart/widgets/cart_action_button.dart';
import 'package:mobile/core/utils/currency_formatter.dart';
import 'package:mobile/features/product/models/product_model.dart';
import 'package:mobile/features/store/providers/store_provider.dart';
import 'package:mobile/features/product/providers/product_review_providers.dart';
import 'package:mobile/features/product/widgets/product_reviews_section.dart';

class ProductDetailPage extends ConsumerStatefulWidget {
  final String productId;
  static final cartService = CartService();

  const ProductDetailPage({super.key, required this.productId});

  @override
  ConsumerState<ProductDetailPage> createState() => _ProductDetailPageState();
}

class _ProductDetailPageState extends ConsumerState<ProductDetailPage> {
  String? selectedImageUrl;
  bool _isAddingToCart = false;

  @override
  Widget build(BuildContext context) {
    final reviewStats = ref.watch(productReviewStatsProvider(widget.productId));

    return Scaffold(
      appBar: AppBar(
        title: const Text('Detail Produk'),
        actions: const [
          Padding(
            padding: EdgeInsets.only(right: 8),
            child: CartActionButton(),
          ),
        ],
      ),
      bottomNavigationBar: ref
          .watch(productDetailProvider(widget.productId))
          .maybeWhen(
            data: (product) {
              final flashInfo = ref
                  .watch(productFlashSaleProvider(product.id))
                  .asData
                  ?.value;
              final hasFlash =
                  flashInfo != null && flashInfo.salePrice < product.price;
              final displayPrice = hasFlash
                  ? flashInfo.salePrice
                  : product.price;
              final showStrike = hasFlash || product.hasDiscount;
              final strikePrice = hasFlash
                  ? product.price
                  : product.effectiveOriginalPrice;

              return SafeArea(
                top: false,
                child: Container(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
                  decoration: const BoxDecoration(
                    color: AppColors.surface,
                    border: Border(top: BorderSide(color: AppColors.border)),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        flex: 4,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (showStrike)
                              Text(
                                CurrencyFormatter.format(strikePrice),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 11,
                                  color: AppColors.textMuted,
                                  decoration: TextDecoration.lineThrough,
                                ),
                              ),
                            Text(
                              CurrencyFormatter.format(displayPrice),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.bold,
                                color: AppColors.primaryHover,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        flex: 6,
                        child: SizedBox(
                          height: 48,
                          child: ElevatedButton(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: AppColors.ctaDark,
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                              ),
                            ),
                            onPressed: (product.stock <= 0 || _isAddingToCart)
                                ? null
                                : () async {
                                    setState(() {
                                      _isAddingToCart = true;
                                    });
                                    try {
                                      await ProductDetailPage.cartService
                                          .addToCart(
                                            productId: product.id,
                                            storeId: product.storeId,
                                          );

                                      ref.invalidate(cartProvider);

                                      if (!context.mounted) {
                                        return;
                                      }

                                      ScaffoldMessenger.of(context)
                                          .showSnackBar(
                                            const SnackBar(
                                              content: Text(
                                                'Ditambahkan ke keranjang',
                                              ),
                                            ),
                                          );
                                    } catch (error) {
                                      if (!context.mounted) {
                                        return;
                                      }

                                      ScaffoldMessenger.of(context)
                                          .showSnackBar(
                                            SnackBar(
                                              content: Text(
                                                error.toString().replaceFirst(
                                                  'Exception: ',
                                                  '',
                                                ),
                                              ),
                                            ),
                                          );
                                    } finally {
                                      if (mounted) {
                                        setState(() {
                                          _isAddingToCart = false;
                                        });
                                      }
                                    }
                                  },
                            child: _isAddingToCart
                                ? const SizedBox(
                                    width: 20,
                                    height: 20,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: Colors.white,
                                    ),
                                  )
                                : Text(
                                    product.stock <= 0
                                        ? 'Stok Habis'
                                        : '+ Keranjang',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
            orElse: () => null,
          ),

      body: ref
          .watch(productDetailProvider(widget.productId))
          .when(
            data: (product) {
              final previewImageUrl =
                  selectedImageUrl ??
                  product.thumbnailUrl ??
                  firstImage(product);

              return ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                children: [
                  if (previewImageUrl != null) ...[
                    Container(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(24),
                        border: Border.all(color: AppColors.border),
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(23),
                        child: Image.network(
                          previewImageUrl,
                          height: 290,
                          width: double.infinity,
                          fit: BoxFit.cover,
                          cacheWidth: 1080,
                          gaplessPlayback: true,
                          filterQuality: FilterQuality.low,
                          errorBuilder: (context, error, stackTrace) {
                            return Container(
                              height: 240,
                              color: AppColors.surfaceMuted,
                              alignment: Alignment.center,
                              child: const Text(
                                'Gambar tidak tersedia',
                                style: TextStyle(color: AppColors.textSecondary),
                              ),
                            );
                          },
                        ),
                      ),
                    ),

                    const SizedBox(height: 16),
                  ],

                  Text(
                    product.name,
                    style: const TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.bold,
                      height: 1.25,
                      color: AppColors.textPrimary,
                    ),
                  ),

                  if (reviewStats.totalReviews > 0) ...[
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        const Icon(Icons.star, color: Colors.amber, size: 18),
                        const SizedBox(width: 4),
                        Text(
                          '${reviewStats.averageRating}',
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        Text(
                          ' (${reviewStats.totalReviews} ulasan)',
                          style: const TextStyle(color: Colors.grey),
                        ),
                      ],
                    ),
                  ],

                  const SizedBox(height: 16),

                  Builder(
                    builder: (context) {
                      final flashInfo = ref
                          .watch(productFlashSaleProvider(product.id))
                          .asData
                          ?.value;

                      if (flashInfo != null &&
                          flashInfo.salePrice < product.price) {
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _ProductFlashSaleBanner(info: flashInfo),
                            const SizedBox(height: 12),
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                Text(
                                  CurrencyFormatter.format(flashInfo.salePrice),
                                  style: const TextStyle(
                                    fontSize: 24,
                                    fontWeight: FontWeight.bold,
                                    color: AppColors.primaryHover,
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 3),
                                  child: Text(
                                    CurrencyFormatter.format(product.price),
                                    style: TextStyle(
                                      fontSize: 15,
                                      color: Colors.grey.shade500,
                                      decoration: TextDecoration.lineThrough,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        );
                      }

                      final upcomingEvents = ref
                          .watch(publicSaleEventsProvider)
                          .asData
                          ?.value;
                      SaleEventModel? upcomingEvent;
                      SaleEventItemModel? upcomingItem;
                      if (upcomingEvents != null) {
                        for (final ev in upcomingEvents) {
                          if (!ev.isUpcoming) continue;
                          final found = ev.items
                              .where((i) => i.productId == product.id)
                              .firstOrNull;
                          if (found != null) {
                            upcomingEvent = ev;
                            upcomingItem = found;
                            break;
                          }
                        }
                      }

                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (upcomingEvent != null && upcomingItem != null)
                            Container(
                              width: double.infinity,
                              margin: const EdgeInsets.only(bottom: 12),
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: Colors.indigo.shade50,
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: Colors.indigo.shade200,
                                ),
                              ),
                              child: Row(
                                children: [
                                  const Icon(
                                    Icons.bolt_rounded,
                                    color: Colors.indigo,
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      'Akan Flash Sale (${upcomingEvent.title}): ${CurrencyFormatter.format(upcomingItem.salePrice)} dalam ${formatCountdownDuration(upcomingEvent.countdownRemaining)}',
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                        color: Colors.indigo.shade900,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          if (product.hasDiscount)
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                Text(
                                  CurrencyFormatter.format(product.price),
                                  style: const TextStyle(
                                    fontSize: 24,
                                    fontWeight: FontWeight.bold,
                                    color: AppColors.primary,
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 3),
                                  child: Text(
                                    CurrencyFormatter.format(
                                      product.effectiveOriginalPrice,
                                    ),
                                    style: TextStyle(
                                      fontSize: 15,
                                      color: Colors.grey.shade500,
                                      decoration: TextDecoration.lineThrough,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 7,
                                    vertical: 3,
                                  ),
                                  decoration: BoxDecoration(
                                    color: Colors.red.shade600,
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Text(
                                    product.effectiveDiscountPercent > 0
                                        ? '-${product.effectiveDiscountPercent}%'
                                        : 'PROMO',
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 11,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
                              ],
                            )
                          else
                            Text(
                              CurrencyFormatter.format(product.price),
                              style: const TextStyle(
                                fontSize: 22,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                        ],
                      );
                    },
                  ),

                  if (product.images.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    const Text(
                      'Foto Produk',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      height: 84,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: product.images.length,
                        separatorBuilder: (context, index) =>
                            const SizedBox(width: 8),
                        itemBuilder: (context, index) {
                          final image = product.images[index];
                          final isSelected =
                              (selectedImageUrl ?? product.thumbnailUrl) ==
                              image.imageUrl;

                          return InkWell(
                            borderRadius: BorderRadius.circular(12),
                            onTap: () {
                              setState(() {
                                selectedImageUrl = image.imageUrl;
                              });
                            },
                            child: Container(
                              width: 84,
                              height: 84,
                              padding: const EdgeInsets.all(2),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: isSelected
                                      ? Theme.of(context).colorScheme.primary
                                      : Colors.transparent,
                                  width: 2,
                                ),
                              ),
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(10),
                                child: Image.network(
                                  image.imageUrl,
                                  fit: BoxFit.cover,
                                  cacheWidth: 240,
                                  gaplessPlayback: true,
                                  filterQuality: FilterQuality.low,
                                  errorBuilder: (context, error, stackTrace) {
                                    return Container(
                                      color: Colors.grey.shade200,
                                      alignment: Alignment.center,
                                      child: const Icon(
                                        Icons.image_not_supported_outlined,
                                      ),
                                    );
                                  },
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ],

                  const SizedBox(height: 24),

                  buildDescriptionSection(product),

                  const SizedBox(height: 16),

                  ProductReviewsSection(
                    productId: product.id,
                    storeId: product.storeId,
                  ),

                  const SizedBox(height: 96),
                ],
              );
            },

            error: (error, stackTrace) {
              return Center(child: Text(error.toString()));
            },

            loading: () {
              return const Center(child: CircularProgressIndicator());
            },
          ),
    );
  }

  Widget buildDescriptionSection(ProductModel product) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Deskripsi',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 10),
          Text(
            product.description ?? 'Belum ada deskripsi',
            style: const TextStyle(color: AppColors.textSecondary, height: 1.45),
          ),
          if (hasCharacteristics(product)) ...[
            const SizedBox(height: 16),
            const Text(
              'Karakteristik',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (product.productType?.isNotEmpty == true)
                  Chip(label: Text('Tipe: ${product.productType}')),
                if (product.size?.isNotEmpty == true)
                  Chip(label: Text('Ukuran: ${product.size}')),
                if (product.color?.isNotEmpty == true)
                  Chip(label: Text('Warna: ${product.color}')),
              ],
            ),
          ],
          const SizedBox(height: 16),
          buildStockNotice(product),
          if (product.categoryName != null) ...[
            const SizedBox(height: 12),
            Chip(label: Text(product.categoryName!)),
          ],
          const SizedBox(height: 16),
          buildStoreSummary(product.storeId),
        ],
      ),
    );
  }

  bool hasCharacteristics(ProductModel product) {
    return product.productType?.isNotEmpty == true ||
        product.size?.isNotEmpty == true ||
        product.color?.isNotEmpty == true;
  }

  String? firstImage(ProductModel product) {
    if (product.images.isEmpty) {
      return null;
    }

    final images = [...product.images]
      ..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));

    return images.first.imageUrl;
  }

  Widget buildStockNotice(ProductModel product) {
    final (label, color, icon) = switch (product.stock) {
      <= 0 => (
        'Stok habis',
        AppColors.error,
        Icons.remove_shopping_cart_outlined,
      ),
      <= 5 => (
        'Stok menipis: sisa ${product.stock}',
        AppColors.primaryHover,
        Icons.warning_amber_outlined,
      ),
      _ => (
        'Stok tersedia: ${product.stock}',
        AppColors.success,
        Icons.check_circle_outline,
      ),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: color, size: 18),
          const SizedBox(width: 8),
          Text(
            label,
            style: TextStyle(color: color, fontWeight: FontWeight.bold),
          ),
        ],
      ),
    );
  }

  Widget buildStoreSummary(String storeId) {
    final storeAsync = ref.watch(publicStoreProvider(storeId));

    return storeAsync.when(
      data: (store) {
        return InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () {
            context.push('/stores/$storeId');
          },
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: AppColors.background,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AppColors.border),
            ),
            child: Row(
              children: [
                const Icon(Icons.storefront_outlined),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        store.name,
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      if (store.description?.isNotEmpty == true) ...[
                        const SizedBox(height: 4),
                        Text(
                          store.description!,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ],
                  ),
                ),
                const Icon(Icons.chevron_right),
              ],
            ),
          ),
        );
      },
      error: (error, stackTrace) {
        return OutlinedButton.icon(
          onPressed: () {
            context.push('/stores/$storeId');
          },
          icon: const Icon(Icons.storefront_outlined),
          label: const Text('Visit Store'),
        );
      },
      loading: () => const LinearProgressIndicator(),
    );
  }
}

class _ProductFlashSaleBanner extends StatefulWidget {
  final ProductFlashSaleInfo info;

  const _ProductFlashSaleBanner({required this.info});

  @override
  State<_ProductFlashSaleBanner> createState() =>
      _ProductFlashSaleBannerState();
}

class _ProductFlashSaleBannerState extends State<_ProductFlashSaleBanner> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final remaining = widget.info.remainingDuration;
    final pct = widget.info.effectiveDiscountPercent;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFFEA580C), Color(0xFFDC2626)],
        ),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.bolt_rounded, color: Colors.amber, size: 20),
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  'FLASH SALE • ${widget.info.eventTitle}',
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                    fontSize: 13,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (pct > 0)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.amber,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    '-$pct%',
                    style: const TextStyle(
                      color: Colors.black87,
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Text(
                'Berakhir dalam ${formatCountdownDuration(remaining)}',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const Spacer(),
              if (widget.info.remainingSaleQuota != null)
                Text(
                  'Sisa kuota: ${widget.info.remainingSaleQuota}',
                  style: const TextStyle(color: Colors.white, fontSize: 12),
                ),
            ],
          ),
          if (widget.info.maxQtyPerUser != null) ...[
            const SizedBox(height: 4),
            Text(
              'Maks ${widget.info.maxQtyPerUser} pcs harga promo/pembeli (sudah beli ${widget.info.userPurchasedQty} pcs). Kelebihan otomatis harga normal.',
              style: const TextStyle(color: Colors.white70, fontSize: 11),
            ),
          ],
        ],
      ),
    );
  }
}
