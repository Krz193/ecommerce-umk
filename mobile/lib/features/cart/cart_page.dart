import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:mobile/core/theme/app_colors.dart';
import 'package:mobile/core/utils/currency_formatter.dart';
import 'package:mobile/features/cart/models/cart_item_model.dart';
import 'package:mobile/features/cart/models/cart_model.dart';
import 'package:mobile/features/cart/providers/cart_provider.dart';
import 'package:mobile/features/cart/services/cart_service.dart';
import 'package:mobile/features/checkout/checkout_page.dart';
import 'package:mobile/features/flash_sale/models/sale_event_model.dart';
import 'package:mobile/features/flash_sale/providers/flash_sale_provider.dart';

class CartPage extends ConsumerStatefulWidget {
  const CartPage({super.key});
  static final cartService = CartService();

  @override
  ConsumerState<CartPage> createState() => _CartPageState();
}

class _CartPageState extends ConsumerState<CartPage> {
  final Set<String> _busyItemIds = <String>{};
  final Map<String, int> _optimisticQuantities = <String, int>{};

  int _effectiveQty(CartItemModel item) {
    return _optimisticQuantities[item.id] ?? item.quantity;
  }

  Future<void> _updateQuantityOptimistic(
    CartItemModel item,
    int nextQty,
  ) async {
    if (_busyItemIds.contains(item.id)) return;
    if (nextQty > item.productStock) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Stok tidak mencukupi (tersisa ${item.productStock})'),
        ),
      );
      return;
    }

    setState(() {
      _busyItemIds.add(item.id);
      _optimisticQuantities[item.id] = nextQty;
    });

    try {
      await CartPage.cartService.updateCartQuantity(
        cartItemId: item.id,
        quantity: nextQty,
      );
      await ref.refresh(cartProvider.future).then((_) {});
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
          _busyItemIds.remove(item.id);
          _optimisticQuantities.remove(item.id);
        });
      }
    }
  }

  Future<void> _showQuantityPickerDialog(CartItemModel item) async {
    if (item.productStock <= 0) return;
    final controller = TextEditingController(text: '${_effectiveQty(item)}');
    final picked = await showDialog<int>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Ubah Jumlah'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              item.productName,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: controller,
              autofocus: true,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: InputDecoration(
                labelText: 'Jumlah (maks ${item.productStock})',
                border: const OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Batal'),
          ),
          ElevatedButton(
            onPressed: () {
              final parsed = int.tryParse(controller.text.trim());
              if (parsed == null || parsed <= 0) {
                Navigator.of(dialogContext).pop(0);
                return;
              }
              final clamped = parsed > item.productStock
                  ? item.productStock
                  : parsed;
              Navigator.of(dialogContext).pop(clamped);
            },
            child: const Text('Simpan'),
          ),
        ],
      ),
    );
    controller.dispose();

    if (picked != null && mounted && picked != _effectiveQty(item)) {
      await _updateQuantityOptimistic(item, picked);
    }
  }

  Future<void> _runItemAction(
    String itemId,
    Future<void> Function() action,
  ) async {
    if (_busyItemIds.contains(itemId)) return;
    setState(() {
      _busyItemIds.add(itemId);
    });
    try {
      await action();
      ref.invalidate(cartProvider);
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
          _busyItemIds.remove(itemId);
        });
      }
    }
  }

  int _computeCartTotal(
    CartModel cart,
    Map<String, ProductFlashSaleInfo> flashSales,
  ) {
    return cart.items.fold<int>(0, (sum, item) {
      final qty = _effectiveQty(item);
      if (qty <= 0) return sum;
      final split = flashSales[item.productId]?.splitForQuantity(
        qty,
        fallbackRegularPrice: item.productPrice,
      );
      return sum + (split?.totalSubtotal ?? (item.productPrice * qty));
    });
  }

  @override
  Widget build(BuildContext context) {
    final flashSales =
        ref.watch(cartFlashSalesProvider).asData?.value ?? const {};

    return Scaffold(
      appBar: AppBar(title: const Text('Keranjang')),
      body: ref.watch(cartProvider).when(
        data: (carts) {
          final nonEmptyCarts =
              carts.where((c) => c.items.isNotEmpty).toList();

          if (nonEmptyCarts.isEmpty) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 64,
                      height: 64,
                      decoration: const BoxDecoration(
                        color: AppColors.primaryLight,
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.shopping_bag_outlined,
                        size: 32,
                        color: AppColors.primaryHover,
                      ),
                    ),
                    const SizedBox(height: 12),
                    const Text(
                      'Keranjang Masih Kosong',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      'Tambahkan produk lokal UMK favoritmu dulu.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: AppColors.textSecondary),
                    ),
                  ],
                ),
              ),
            );
          }

          return ListView.separated(
            padding: EdgeInsets.fromLTRB(
              16,
              8,
              16,
              24 + MediaQuery.paddingOf(context).bottom,
            ),
            itemCount: nonEmptyCarts.length,
            separatorBuilder: (context, index) => const SizedBox(height: 16),
            itemBuilder: (context, cartIndex) {
              final cart = nonEmptyCarts[cartIndex];
              final cartTotal = _computeCartTotal(cart, flashSales);

              return Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: AppColors.border),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.03),
                      blurRadius: 10,
                      offset: const Offset(0, 3),
                    ),
                  ],
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Row(
                          children: [
                            const Icon(
                              Icons.storefront_outlined,
                              size: 18,
                              color: AppColors.primaryHover,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              'Toko #${cartIndex + 1}',
                              style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ],
                        ),
                        Text(
                          '${cart.totalItems} item',
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                    const Divider(height: 24),
                    ...List.generate(cart.items.length, (itemIndex) {
                      final item = cart.items[itemIndex];
                      return Column(
                        children: [
                          if (itemIndex > 0) const Divider(height: 24),
                          _buildCartItem(item, flashSales),
                        ],
                      );
                    }),
                    const Divider(height: 24),
                    LayoutBuilder(
                      builder: (context, constraints) {
                        final totalLabel = Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Total Toko',
                              style: TextStyle(
                                fontSize: 12,
                                color: AppColors.textSecondary,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              CurrencyFormatter.format(cartTotal),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.bold,
                                color: AppColors.primaryHover,
                              ),
                            ),
                          ],
                        );

                        final checkoutButton = SizedBox(
                          height: 46,
                          child: ElevatedButton.icon(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: AppColors.ctaDark,
                            ),
                            onPressed: () {
                              Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => CheckoutPage(cartId: cart.id),
                                ),
                              );
                            },
                            icon: const Icon(
                              Icons.shopping_cart_checkout,
                              size: 18,
                            ),
                            label: const Text('Checkout'),
                          ),
                        );

                        if (constraints.maxWidth < 320) {
                          return Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              totalLabel,
                              const SizedBox(height: 12),
                              checkoutButton,
                            ],
                          );
                        }

                        return Row(
                          children: [
                            Expanded(child: totalLabel),
                            const SizedBox(width: 12),
                            ConstrainedBox(
                              constraints: const BoxConstraints(
                                minWidth: 140,
                                maxWidth: 172,
                              ),
                              child: checkoutButton,
                            ),
                          ],
                        );
                      },
                    ),
                  ],
                ),
              );
            },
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

  Widget _buildCartItem(
    CartItemModel item,
    Map<String, ProductFlashSaleInfo> flashSales,
  ) {
    final isBusy = _busyItemIds.contains(item.id);
    final qty = _effectiveQty(item);
    final split = flashSales[item.productId]?.splitForQuantity(
      qty,
      fallbackRegularPrice: item.productPrice,
    );
    final itemSubtotal = split?.totalSubtotal ?? (item.productPrice * qty);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: item.productThumbnail != null
                  ? Image.network(
                      item.productThumbnail!,
                      width: 78,
                      height: 78,
                      fit: BoxFit.cover,
                      cacheWidth: 240,
                      gaplessPlayback: true,
                      filterQuality: FilterQuality.low,
                      errorBuilder: (context, error, stackTrace) {
                        return Container(
                          width: 78,
                          height: 78,
                          color: AppColors.surfaceMuted,
                          alignment: Alignment.center,
                          child: const Icon(
                            Icons.image_not_supported_outlined,
                            color: AppColors.textMuted,
                            size: 22,
                          ),
                        );
                      },
                    )
                  : Container(
                      width: 78,
                      height: 78,
                      color: AppColors.surfaceMuted,
                      alignment: Alignment.center,
                      child: const Icon(
                        Icons.shopping_bag_outlined,
                        color: AppColors.textMuted,
                        size: 22,
                      ),
                    ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Text(
                          item.productName,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.bold,
                            height: 1.25,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Hapus item',
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(
                          minWidth: 28,
                          minHeight: 28,
                        ),
                        onPressed: isBusy
                            ? null
                            : () => _runItemAction(
                                item.id,
                                () => CartPage.cartService.removeCartItem(
                                  cartItemId: item.id,
                                ),
                              ),
                        icon: const Icon(
                          Icons.delete_outline_rounded,
                          size: 18,
                          color: AppColors.textMuted,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  if (split != null && split.hasFlashSale && !split.isSplit)
                    Wrap(
                      spacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: AppColors.ctaDark,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: const Text(
                            'Flash Sale',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                        Text(
                          CurrencyFormatter.format(split.salePrice),
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.bold,
                            color: AppColors.primaryHover,
                          ),
                        ),
                        Text(
                          CurrencyFormatter.format(split.regularPrice),
                          style: const TextStyle(
                            fontSize: 11,
                            color: AppColors.textMuted,
                            decoration: TextDecoration.lineThrough,
                          ),
                        ),
                      ],
                    )
                  else
                    Text(
                      CurrencyFormatter.format(item.productPrice),
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.bold,
                        color: AppColors.primaryHover,
                      ),
                    ),
                  const SizedBox(height: 2),
                  Text(
                    item.productStock > 0
                        ? 'Stok tersedia: ${item.productStock}'
                        : 'Stok habis',
                    style: TextStyle(
                      fontSize: 11,
                      color: item.productStock > 0
                          ? AppColors.textSecondary
                          : AppColors.error,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        if (split != null && split.isSplit) ...[
          const SizedBox(height: 10),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: AppColors.primaryLight,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: AppColors.primary.withValues(alpha: 0.25),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${split.saleQty} pcs × ${CurrencyFormatter.format(split.salePrice)} (Harga Flash Sale)',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                    color: AppColors.primaryHover,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '${split.regularQty} pcs × ${CurrencyFormatter.format(split.regularPrice)} (Harga Normal — Melewati kuota promo)',
                  style: const TextStyle(
                    fontSize: 11,
                    color: AppColors.textPrimary,
                  ),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 12),
        Row(
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
              decoration: BoxDecoration(
                color: AppColors.surfaceMuted,
                borderRadius: BorderRadius.circular(999),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Material(
                    color: AppColors.surface,
                    shape: const CircleBorder(),
                    child: InkWell(
                      customBorder: const CircleBorder(),
                      onTap: isBusy
                          ? null
                          : () => _updateQuantityOptimistic(item, qty - 1),
                      child: const SizedBox(
                        width: 28,
                        height: 28,
                        child: Icon(Icons.remove_rounded, size: 16),
                      ),
                    ),
                  ),
                  InkWell(
                    borderRadius: BorderRadius.circular(8),
                    onTap: isBusy ? null : () => _showQuantityPickerDialog(item),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Text(
                        '$qty',
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 13,
                        ),
                      ),
                    ),
                  ),
                  Material(
                    color: AppColors.ctaDark,
                    shape: const CircleBorder(),
                    child: InkWell(
                      customBorder: const CircleBorder(),
                      onTap: (isBusy || qty >= item.productStock)
                          ? null
                          : () => _updateQuantityOptimistic(item, qty + 1),
                      child: const SizedBox(
                        width: 28,
                        height: 28,
                        child: Icon(
                          Icons.add_rounded,
                          size: 16,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const Spacer(),
            Text(
              CurrencyFormatter.format(itemSubtotal),
              style: const TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 14,
                color: AppColors.textPrimary,
              ),
            ),
          ],
        ),
      ],
    );
  }
}
