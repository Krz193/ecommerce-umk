import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mobile/core/providers/product_recommendation_provider.dart';
import 'package:mobile/core/theme/app_colors.dart';
import 'package:mobile/core/utils/currency_formatter.dart';
import 'package:mobile/features/cart/providers/cart_provider.dart';
import 'package:mobile/features/cart/services/cart_service.dart';
import 'package:mobile/features/cart/widgets/cart_action_button.dart';
import 'package:mobile/features/flash_sale/widgets/flash_sale_home_section.dart';
import 'package:mobile/features/notification/widgets/notification_bell_button.dart';
import 'package:mobile/features/product/models/product_model.dart';
import 'package:mobile/features/product/providers/category_provider.dart';
import 'package:mobile/features/product/providers/product_provider.dart';
import 'package:mobile/features/product/providers/product_review_providers.dart';

class HomePage extends ConsumerStatefulWidget {
  const HomePage({super.key});

  @override
  ConsumerState<HomePage> createState() => _HomePageState();
}

class _HomePageState extends ConsumerState<HomePage> {
  static const int _pageSize = 20;

  final ScrollController _scrollController = ScrollController();
  final searchController = TextEditingController();
  final minPriceController = TextEditingController();
  final maxPriceController = TextEditingController();
  final _cartService = CartService();
  final Set<String> _addingProductIds = <String>{};

  Timer? _searchDebounce;
  String searchQuery = '';
  String? selectedCategoryId;
  int? minPrice;
  int? maxPrice;
  _ProductSort sort = _ProductSort.newest;
  bool inStockOnly = false;
  bool promoOnly = false;
  int _visibleLimit = _pageSize;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _scrollController.dispose();
    searchController.dispose();
    minPriceController.dispose();
    maxPriceController.dispose();
    super.dispose();
  }

  bool _hasMoreProducts = false;
  List<ProductModel>? _cachedSourceProducts;
  String? _cachedFilterKey;
  List<ProductModel> _cachedVisible = const [];

  void _onScroll() {
    if (!_scrollController.hasClients || !_hasMoreProducts) return;
    final position = _scrollController.position;
    if (position.pixels >= position.maxScrollExtent - 300) {
      setState(() {
        _visibleLimit += _pageSize;
      });
    }
  }

  List<ProductModel> visibleProducts(List<ProductModel> products) {
    final filterKey =
        '$searchQuery|$selectedCategoryId|$inStockOnly|$promoOnly|$minPrice|$maxPrice|${sort.name}';
    if (identical(_cachedSourceProducts, products) &&
        _cachedFilterKey == filterKey) {
      return _cachedVisible;
    }

    final filtered = products.where((product) {
      final matchesQuery = product.matchesSearchQuery(searchQuery);
      final matchesStock = !inStockOnly || product.stock > 0;
      final matchesPromo = !promoOnly || product.hasDiscount;
      final matchesCategory =
          selectedCategoryId == null ||
          product.categoryId == selectedCategoryId;
      final matchesMinPrice = minPrice == null || product.price >= minPrice!;
      final matchesMaxPrice = maxPrice == null || product.price <= maxPrice!;

      return matchesQuery &&
          matchesStock &&
          matchesPromo &&
          matchesCategory &&
          matchesMinPrice &&
          matchesMaxPrice;
    }).toList();

    switch (sort) {
      case _ProductSort.newest:
        break;
      case _ProductSort.priceLow:
        filtered.sort((a, b) => a.price.compareTo(b.price));
      case _ProductSort.priceHigh:
        filtered.sort((a, b) => b.price.compareTo(a.price));
      case _ProductSort.stockHigh:
        filtered.sort((a, b) => b.stock.compareTo(a.stock));
    }

    _cachedSourceProducts = products;
    _cachedFilterKey = filterKey;
    _cachedVisible = filtered;
    return filtered;
  }

  int get _activeFilterCount {
    var count = 0;
    if (inStockOnly) count++;
    if (promoOnly) count++;
    if (sort != _ProductSort.newest) count++;
    if (minPrice != null || maxPrice != null) count++;
    return count;
  }

  Future<void> _quickAddToCart(ProductModel product) async {
    if (product.stock <= 0 || _addingProductIds.contains(product.id)) return;
    setState(() => _addingProductIds.add(product.id));
    try {
      await _cartService.addToCart(
        productId: product.id,
        storeId: product.storeId,
      );
      ref.invalidate(cartProvider);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${product.name} ditambahkan ke keranjang')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(error.toString().replaceFirst('Exception: ', '')),
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _addingProductIds.remove(product.id));
      }
    }
  }

  Future<void> _openFilterSheet() async {
    var tempInStock = inStockOnly;
    var tempPromo = promoOnly;
    var tempSort = sort;

    final applied = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            return SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Text(
                          'Filter & Urutkan',
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.bold,
                            color: AppColors.textPrimary,
                          ),
                        ),
                        const Spacer(),
                        TextButton(
                          onPressed: () {
                            setModalState(() {
                              tempInStock = false;
                              tempPromo = false;
                              tempSort = _ProductSort.newest;
                            });
                          },
                          child: const Text('Reset'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    const Text(
                      'Ketersediaan & Promo',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        FilterChip(
                          label: const Text('Stok Tersedia'),
                          selected: tempInStock,
                          selectedColor: AppColors.primaryLight,
                          checkmarkColor: AppColors.primaryHover,
                          labelStyle: TextStyle(
                            color: tempInStock
                                ? AppColors.primaryHover
                                : AppColors.textPrimary,
                            fontWeight: FontWeight.w600,
                            fontSize: 13,
                          ),
                          onSelected: (v) =>
                              setModalState(() => tempInStock = v),
                        ),
                        FilterChip(
                          label: const Text('Sedang Promo'),
                          selected: tempPromo,
                          selectedColor: AppColors.primaryLight,
                          checkmarkColor: AppColors.primaryHover,
                          labelStyle: TextStyle(
                            color: tempPromo
                                ? AppColors.primaryHover
                                : AppColors.textPrimary,
                            fontWeight: FontWeight.w600,
                            fontSize: 13,
                          ),
                          onSelected: (v) => setModalState(() => tempPromo = v),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    const Text(
                      'Urutkan',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final entry in const [
                          (_ProductSort.newest, 'Terbaru'),
                          (_ProductSort.priceLow, 'Termurah'),
                          (_ProductSort.priceHigh, 'Termahal'),
                          (_ProductSort.stockHigh, 'Stok Terbanyak'),
                        ])
                          ChoiceChip(
                            label: Text(entry.$2),
                            selected: tempSort == entry.$1,
                            selectedColor: AppColors.ctaDark,
                            labelStyle: TextStyle(
                              color: tempSort == entry.$1
                                  ? Colors.white
                                  : AppColors.textPrimary,
                              fontWeight: FontWeight.w600,
                              fontSize: 12,
                            ),
                            onSelected: (_) =>
                                setModalState(() => tempSort = entry.$1),
                          ),
                      ],
                    ),
                    const SizedBox(height: 20),
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.ctaDark,
                        ),
                        onPressed: () => Navigator.of(sheetContext).pop(true),
                        child: const Text('Terapkan Filter'),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );

    if (applied == true && mounted) {
      setState(() {
        inStockOnly = tempInStock;
        promoOnly = tempPromo;
        sort = tempSort;
        _visibleLimit = _pageSize;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final categoriesAsync = ref.watch(categoriesProvider);

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 16,
        title: const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Belanja Produk Lokal',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w500,
                color: AppColors.textSecondary,
              ),
            ),
            Text(
              'E-commerce UMK',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                color: AppColors.textPrimary,
              ),
            ),
          ],
        ),
        actions: const [
          NotificationBellButton(),
          Padding(
            padding: EdgeInsets.only(right: 6),
            child: CartActionButton(),
          ),
        ],
      ),
      body: ref
          .watch(productsProvider)
          .when(
            data: (products) {
              final visible = visibleProducts(products);
              final pagedVisible = visible.take(_visibleLimit).toList();
              final hasMore = visible.length > pagedVisible.length;
              _hasMoreProducts = hasMore;
              final recommendedAsync = ref.watch(
                productRecommendationsProvider,
              );
              final reviewStatsMap =
                  ref.watch(allProductReviewStatsProvider).asData?.value ??
                  const {};

              return CustomScrollView(
                controller: _scrollController,
                physics: const AlwaysScrollableScrollPhysics(),
                slivers: [
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                    sliver: SliverToBoxAdapter(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // Single-row Search + Filter Sheet trigger
                          Row(
                            children: [
                              Expanded(
                                child: TextField(
                                  controller: searchController,
                                  textInputAction: TextInputAction.search,
                                  decoration: InputDecoration(
                                    isDense: true,
                                    prefixIcon: const Icon(
                                      Icons.search_rounded,
                                      color: AppColors.primary,
                                      size: 20,
                                    ),
                                    hintText:
                                        'Cari kopi, kerajinan, toko UMK...',
                                    suffixIcon:
                                        searchController.text.isEmpty &&
                                            searchQuery.isEmpty
                                        ? null
                                        : IconButton(
                                            tooltip: 'Bersihkan pencarian',
                                            onPressed: () {
                                              _searchDebounce?.cancel();
                                              searchController.clear();
                                              setState(() {
                                                searchQuery = '';
                                                _visibleLimit = _pageSize;
                                              });
                                            },
                                            icon: const Icon(
                                              Icons.close_rounded,
                                              size: 18,
                                            ),
                                          ),
                                  ),
                                  onChanged: (value) {
                                    _searchDebounce?.cancel();
                                    _searchDebounce = Timer(
                                      const Duration(milliseconds: 300),
                                      () {
                                        if (!mounted) return;
                                        setState(() {
                                          searchQuery = value;
                                          _visibleLimit = _pageSize;
                                        });
                                      },
                                    );
                                  },
                                ),
                              ),
                              const SizedBox(width: 10),
                              Badge(
                                isLabelVisible: _activeFilterCount > 0,
                                backgroundColor: AppColors.primary,
                                label: Text('$_activeFilterCount'),
                                child: Material(
                                  color: _activeFilterCount > 0
                                      ? AppColors.ctaDark
                                      : AppColors.surface,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(16),
                                    side: BorderSide(
                                      color: _activeFilterCount > 0
                                          ? AppColors.ctaDark
                                          : AppColors.border,
                                    ),
                                  ),
                                  child: InkWell(
                                    borderRadius: BorderRadius.circular(16),
                                    onTap: _openFilterSheet,
                                    child: SizedBox(
                                      width: 48,
                                      height: 48,
                                      child: Icon(
                                        Icons.tune_rounded,
                                        size: 20,
                                        color: _activeFilterCount > 0
                                            ? Colors.white
                                            : AppColors.textPrimary,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),

                          // Single-row Category Pills
                          categoriesAsync.when(
                            data: (categories) {
                              return Padding(
                                padding: const EdgeInsets.only(top: 12),
                                child: SingleChildScrollView(
                                  scrollDirection: Axis.horizontal,
                                  child: Row(
                                    children: [
                                      ChoiceChip(
                                        label: const Text('Semua'),
                                        showCheckmark: false,
                                        selected: selectedCategoryId == null,
                                        selectedColor: AppColors.ctaDark,
                                        labelStyle: TextStyle(
                                          color: selectedCategoryId == null
                                              ? Colors.white
                                              : AppColors.textPrimary,
                                          fontWeight: FontWeight.w600,
                                          fontSize: 12,
                                        ),
                                        onSelected: (_) {
                                          setState(() {
                                            selectedCategoryId = null;
                                            _visibleLimit = _pageSize;
                                          });
                                        },
                                      ),
                                      const SizedBox(width: 8),
                                      ...categories.map((category) {
                                        final isSelected =
                                            selectedCategoryId == category.id;
                                        return Padding(
                                          padding: const EdgeInsets.only(
                                            right: 8,
                                          ),
                                          child: ChoiceChip(
                                            label: Text(category.name),
                                            showCheckmark: false,
                                            selected: isSelected,
                                            selectedColor: AppColors.ctaDark,
                                            labelStyle: TextStyle(
                                              color: isSelected
                                                  ? Colors.white
                                                  : AppColors.textPrimary,
                                              fontWeight: FontWeight.w600,
                                              fontSize: 12,
                                            ),
                                            onSelected: (_) {
                                              setState(() {
                                                selectedCategoryId =
                                                    category.id;
                                                _visibleLimit = _pageSize;
                                              });
                                            },
                                          ),
                                        );
                                      }),
                                    ],
                                  ),
                                ),
                              );
                            },
                            error: (error, stackTrace) =>
                                const SizedBox.shrink(),
                            loading: () => const Padding(
                              padding: EdgeInsets.only(top: 12),
                              child: LinearProgressIndicator(minHeight: 2),
                            ),
                          ),

                          if (searchQuery.isNotEmpty ||
                              selectedCategoryId != null ||
                              inStockOnly ||
                              promoOnly ||
                              sort != _ProductSort.newest ||
                              minPrice != null ||
                              maxPrice != null)
                            Align(
                              alignment: Alignment.centerRight,
                              child: TextButton.icon(
                                onPressed: clearFilters,
                                icon: const Icon(
                                  Icons.filter_alt_off_outlined,
                                  size: 16,
                                ),
                                label: const Text('Reset filter'),
                              ),
                            ),

                          const SizedBox(height: 14),
                        ],
                      ),
                    ),
                  ),

                  // Flash Sale Ongoing & Upcoming Section
                  const SliverPadding(
                    padding: EdgeInsets.symmetric(horizontal: 16),
                    sliver: SliverToBoxAdapter(
                      child: RepaintBoundary(child: FlashSaleHomeSection()),
                    ),
                  ),

                  // Recommended Products Horizontal Scroll
                  SliverPadding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    sliver: SliverToBoxAdapter(
                      child: RepaintBoundary(
                        child: recommendedAsync.when(
                            data: (recommendedItems) {
                              if (recommendedItems.isEmpty) {
                                return const SizedBox.shrink();
                              }

                              return Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Row(
                                    children: [
                                      Icon(
                                        Icons.recommend_rounded,
                                        color: AppColors.primary,
                                        size: 22,
                                      ),
                                      SizedBox(width: 6),
                                      Text(
                                        'Rekomendasi Produk',
                                        style: TextStyle(
                                          fontSize: 17,
                                          fontWeight: FontWeight.bold,
                                          color: AppColors.textPrimary,
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 12),
                                  SizedBox(
                                    height: 268,
                                    child: ListView.separated(
                                      scrollDirection: Axis.horizontal,
                                      addRepaintBoundaries: true,
                                      itemCount: recommendedItems.length,
                                      separatorBuilder: (context, index) =>
                                          const SizedBox(width: 12),
                                      itemBuilder: (context, index) {
                                        final recommendation =
                                            recommendedItems[index];
                                        if (recommendation.product == null) {
                                          return const SizedBox.shrink();
                                        }

                                        return SizedBox(
                                          width: 165,
                                          child: Stack(
                                            children: [
                                              _ShopeeProductCard(
                                                product:
                                                    recommendation.product!,
                                                totalReviews:
                                                    reviewStatsMap[recommendation
                                                            .product!
                                                            .id]
                                                        ?.totalReviews ??
                                                    0,
                                                averageRating:
                                                    reviewStatsMap[recommendation
                                                            .product!
                                                            .id]
                                                        ?.averageRating ??
                                                    0.0,
                                                isRecommended:
                                                    recommendation.badgeText ==
                                                        null ||
                                                    recommendation
                                                        .badgeText!
                                                        .isEmpty,
                                                isAdding: _addingProductIds
                                                    .contains(
                                                      recommendation
                                                          .product!
                                                          .id,
                                                    ),
                                                onQuickAdd: () =>
                                                    _quickAddToCart(
                                                      recommendation.product!,
                                                    ),
                                              ),
                                              if (recommendation.badgeText !=
                                                      null &&
                                                  recommendation
                                                      .badgeText!
                                                      .isNotEmpty)
                                                Positioned(
                                                  top: 8,
                                                  left: 8,
                                                  child: Container(
                                                    padding:
                                                        const EdgeInsets.symmetric(
                                                          horizontal: 8,
                                                          vertical: 4,
                                                        ),
                                                    decoration: BoxDecoration(
                                                      color: Colors.amber,
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                            999,
                                                          ),
                                                    ),
                                                    child: Text(
                                                      recommendation
                                                          .badgeText!,
                                                      style: const TextStyle(
                                                        color: Colors.black87,
                                                        fontSize: 10,
                                                        fontWeight:
                                                            FontWeight.bold,
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                            ],
                                          ),
                                        );
                                      },
                                    ),
                                  ),
                                  const SizedBox(height: 24),
                                ],
                              );
                            },
                            error: (error, stack) => const SizedBox.shrink(),
                            loading: () => const Center(
                              child: CircularProgressIndicator(),
                            ),
                        ),
                      ),
                    ),
                  ),

                  // Main Product Title
                  SliverPadding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    sliver: SliverToBoxAdapter(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const Icon(
                                Icons.grid_view_rounded,
                                color: AppColors.primary,
                                size: 20,
                              ),
                              const SizedBox(width: 6),
                              const Text(
                                'Semua Produk',
                                style: TextStyle(
                                  fontSize: 17,
                                  fontWeight: FontWeight.bold,
                                  color: AppColors.textPrimary,
                                ),
                              ),
                              const Spacer(),
                              Text(
                                '${visible.length} produk',
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: AppColors.textSecondary,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 14),

                          if (products.isEmpty)
                            const Padding(
                              padding: EdgeInsets.symmetric(vertical: 40),
                              child: Center(
                                child: Text(
                                  'Belum ada produk yang dipublikasi.',
                                  style: TextStyle(
                                    color: AppColors.textSecondary,
                                  ),
                                ),
                              ),
                            ),

                          if (products.isNotEmpty && visible.isEmpty)
                            const Padding(
                              padding: EdgeInsets.symmetric(vertical: 40),
                              child: Center(
                                child: Text(
                                  'Tidak ada produk yang cocok dengan pencarian.',
                                  style: TextStyle(
                                    color: AppColors.textSecondary,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),

                  // Shopee-Style 2 Column Sliver Grid Layout
                  if (pagedVisible.isNotEmpty)
                    SliverPadding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      sliver: SliverGrid(
                        gridDelegate:
                            const SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: 2,
                              childAspectRatio: 0.60,
                              mainAxisSpacing: 12,
                              crossAxisSpacing: 12,
                            ),
                        delegate: SliverChildBuilderDelegate(
                          (context, index) {
                            final product = pagedVisible[index];
                            final stats = reviewStatsMap[product.id];
                            return RepaintBoundary(
                              child: _ShopeeProductCard(
                                product: product,
                                totalReviews: stats?.totalReviews ?? 0,
                                averageRating: stats?.averageRating ?? 0.0,
                                isAdding: _addingProductIds.contains(product.id),
                                onQuickAdd: () => _quickAddToCart(product),
                              ),
                            );
                          },
                          childCount: pagedVisible.length,
                        ),
                      ),
                    ),

                  if (hasMore)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
                        child: Center(
                          child: OutlinedButton(
                            onPressed: () {
                              setState(() {
                                _visibleLimit += _pageSize;
                              });
                            },
                            child: Text(
                              'Muat Lebih Banyak (${visible.length - pagedVisible.length} lagi)',
                            ),
                          ),
                        ),
                      ),
                    )
                  else
                    const SliverToBoxAdapter(child: SizedBox(height: 24)),
                ],
              );
            },
            error: (error, stackTrace) => Center(child: Text(error.toString())),
            loading: () => const Center(child: CircularProgressIndicator()),
          ),
    );
  }

  void clearFilters() {
    _searchDebounce?.cancel();
    searchController.clear();
    minPriceController.clear();
    maxPriceController.clear();

    setState(() {
      searchQuery = '';
      selectedCategoryId = null;
      minPrice = null;
      maxPrice = null;
      inStockOnly = false;
      promoOnly = false;
      sort = _ProductSort.newest;
      _visibleLimit = _pageSize;
    });
  }
}

class _ShopeeProductCard extends StatelessWidget {
  final ProductModel product;
  final int totalReviews;
  final double averageRating;
  final bool isRecommended;
  final bool isAdding;
  final VoidCallback? onQuickAdd;

  const _ShopeeProductCard({
    required this.product,
    this.totalReviews = 0,
    this.averageRating = 0.0,
    this.isRecommended = false,
    this.isAdding = false,
    this.onQuickAdd,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () {
        context.push('/products/${product.id}');
      },
      child: Container(
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: AppColors.border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Top Product Image with Badges
            Expanded(
              child: Stack(
                children: [
                  ClipRRect(
                    borderRadius: const BorderRadius.vertical(
                      top: Radius.circular(19),
                    ),
                    child: product.thumbnailUrl != null
                        ? Image.network(
                            product.thumbnailUrl!,
                            width: double.infinity,
                            height: double.infinity,
                            fit: BoxFit.cover,
                            cacheWidth: 420,
                            gaplessPlayback: true,
                            filterQuality: FilterQuality.low,
                            errorBuilder: (context, error, stackTrace) {
                              return _buildImagePlaceholder();
                            },
                          )
                        : _buildImagePlaceholder(),
                  ),
                  if (isRecommended)
                    Positioned(
                      top: 8,
                      left: 8,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.surface.withValues(alpha: 0.94),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: const Text(
                          'Pilihan',
                          style: TextStyle(
                            color: AppColors.primaryHover,
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                  if (product.hasDiscount && product.stock > 0)
                    Positioned(
                      top: 8,
                      right: 8,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.ctaDark,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          product.effectiveDiscountPercent > 0
                              ? '-${product.effectiveDiscountPercent.toStringAsFixed(0)}%'
                              : 'PROMO',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                  if (product.stock <= 0)
                    Positioned(
                      top: 8,
                      right: 8,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.error,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: const Text(
                          'Habis',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),

            // Bottom Product Details
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 10, 10, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (product.categoryName != null)
                    Text(
                      product.categoryName!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 10,
                        color: AppColors.textSecondary,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  const SizedBox(height: 2),
                  Text(
                    product.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      height: 1.25,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Icon(
                        Icons.star_rounded,
                        color: totalReviews > 0
                            ? Colors.amber.shade700
                            : AppColors.textMuted,
                        size: 14,
                      ),
                      const SizedBox(width: 2),
                      Text(
                        totalReviews > 0
                            ? '$averageRating ($totalReviews)'
                            : 'Baru',
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              CurrencyFormatter.format(product.price),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.bold,
                                color: AppColors.primaryHover,
                              ),
                            ),
                            if (product.hasDiscount)
                              Text(
                                CurrencyFormatter.format(
                                  product.effectiveOriginalPrice,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 10,
                                  color: AppColors.textMuted,
                                  decoration: TextDecoration.lineThrough,
                                ),
                              ),
                          ],
                        ),
                      ),
                      if (product.stock > 0 && onQuickAdd != null)
                        Material(
                          color: AppColors.ctaDark,
                          shape: const CircleBorder(),
                          child: InkWell(
                            customBorder: const CircleBorder(),
                            onTap: isAdding ? null : onQuickAdd,
                            child: SizedBox(
                              width: 30,
                              height: 30,
                              child: isAdding
                                  ? const Padding(
                                      padding: EdgeInsets.all(7),
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: Colors.white,
                                      ),
                                    )
                                  : const Icon(
                                      Icons.add_rounded,
                                      size: 18,
                                      color: Colors.white,
                                    ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildImagePlaceholder() {
    return Container(
      color: Colors.grey.shade100,
      alignment: Alignment.center,
      child: const Icon(
        Icons.image_outlined,
        color: AppColors.textMuted,
        size: 32,
      ),
    );
  }
}

enum _ProductSort { newest, priceLow, priceHigh, stockHigh }
