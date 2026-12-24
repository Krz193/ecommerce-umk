import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mobile/core/theme/app_colors.dart';
import 'package:mobile/core/utils/currency_formatter.dart';
import 'package:mobile/core/utils/date_formatter.dart';
import 'package:mobile/core/utils/error_formatter.dart';
import 'package:mobile/features/assistant/models/store_content_model.dart';
import 'package:mobile/features/assistant/providers/assistant_providers.dart';
import 'package:mobile/features/donation/services/buyer_donation_service.dart';
import 'package:mobile/features/store/providers/store_provider.dart';
// ignore: depend_on_referenced_packages
import 'package:url_launcher/url_launcher.dart';

class StoreContentListPage extends ConsumerStatefulWidget {
  final String storeId;
  final String? storeName;
  final bool isReadOnly;

  const StoreContentListPage({
    super.key,
    required this.storeId,
    this.storeName,
    this.isReadOnly = false,
  });

  @override
  ConsumerState<StoreContentListPage> createState() =>
      _StoreContentListPageState();
}

class _StoreContentListPageState extends ConsumerState<StoreContentListPage> {
  final TextEditingController _searchController = TextEditingController();
  String _selectedPlatform = 'all';
  String _searchQuery = '';
  final Set<String> _syncingIds = <String>{};

  static const List<Map<String, String>> _platformFilters = [
    {'id': 'all', 'label': 'Semua'},
    {'id': 'instagram', 'label': 'Instagram'},
    {'id': 'tiktok', 'label': 'TikTok'},
    {'id': 'youtube', 'label': 'YouTube'},
    {'id': 'facebook', 'label': 'Facebook'},
    {'id': 'whatsapp', 'label': 'WhatsApp'},
  ];

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  List<StoreContentModel> _filterContents(List<StoreContentModel> contents) {
    final query = _searchQuery.trim().toLowerCase();
    return contents.where((item) {
      if (_selectedPlatform != 'all' &&
          item.socialPlatform != _selectedPlatform) {
        return false;
      }
      if (query.isEmpty) return true;
      final corpus = <String>[
        item.title,
        if (item.body != null) item.body!,
        if (item.creatorName != null) item.creatorName!,
        if (item.productName != null) item.productName!,
        item.socialPlatformLabel,
        item.contentTypeLabel,
        item.mediaFormatLabel,
        if (item.externalUrl != null) item.externalUrl!,
      ].join(' ').toLowerCase();
      return corpus.contains(query);
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final myStore = ref.watch(myStoreProvider).asData?.value;
    final selectedStore = ref.watch(selectedStoreProvider);
    final assignedStores = ref.watch(assignedStoresProvider).asData?.value;

    final effectiveStoreId = widget.storeId.trim().isNotEmpty
        ? widget.storeId.trim()
        : (widget.isReadOnly
              ? (myStore?.id ?? '')
              : (selectedStore?.storeId ??
                    myStore?.id ??
                    assignedStores?.firstOrNull?.storeId ??
                    ''));

    final effectiveStoreName =
        (widget.storeName != null && widget.storeName!.trim().isNotEmpty)
        ? widget.storeName!.trim()
        : (widget.isReadOnly
              ? myStore?.name
              : (selectedStore?.storeName ??
                    myStore?.name ??
                    assignedStores?.firstOrNull?.storeName));

    final appBarTitle = widget.isReadOnly
        ? 'Monitoring Konten & Engagement'
        : ((effectiveStoreName != null && effectiveStoreName.isNotEmpty)
              ? 'Konten & Engagement $effectiveStoreName'
              : 'Konten & Engagement');

    if (effectiveStoreId.isEmpty) {
      return Scaffold(
        appBar: AppBar(title: Text(appBarTitle)),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  Icons.store_outlined,
                  size: 64,
                  color: AppColors.textMuted,
                ),
                const SizedBox(height: 16),
                const Text(
                  'Toko Belum Ditemukan',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 8),
                Text(
                  'Tidak ada data toko yang dipilih atau ditugaskan untuk melihat konten.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: AppColors.textSecondary, fontSize: 13),
                ),
                const SizedBox(height: 16),
                ElevatedButton(
                  onPressed: () => context.pop(),
                  child: const Text('Kembali'),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final contentsAsync = ref.watch(storeContentsProvider(effectiveStoreId));

    return Scaffold(
      appBar: AppBar(
        title: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(appBarTitle),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: () =>
                ref.invalidate(storeContentsProvider(effectiveStoreId)),
          ),
        ],
      ),
      floatingActionButton: widget.isReadOnly
          ? null
          : FloatingActionButton.extended(
              onPressed: () => _openCreateForm(effectiveStoreId),
              icon: const Icon(Icons.add),
              label: const Text('Catat Konten'),
            ),
      body: contentsAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (err, stack) => Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(Icons.error_outline, color: Colors.red, size: 48),
                const SizedBox(height: 12),
                Text(
                  'Gagal memuat konten: ${formatUserFriendlyError(err)}',
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 12),
                ElevatedButton(
                  onPressed: () =>
                      ref.invalidate(storeContentsProvider(effectiveStoreId)),
                  child: const Text('Coba Lagi'),
                ),
              ],
            ),
          ),
        ),
        data: (contents) {
          final filtered = _filterContents(contents);

          return Column(
            children: [
              if (widget.isReadOnly)
                Container(
                  width: double.infinity,
                  margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppColors.primaryLight,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: Colors.orange.shade200),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.visibility_outlined,
                        color: AppColors.primaryHover,
                        size: 20,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          effectiveStoreName != null &&
                                  effectiveStoreName.isNotEmpty
                              ? 'Monitoring konten & engagement toko $effectiveStoreName yang diunggah Asisten UMK (Read-Only).'
                              : 'Monitoring konten & engagement yang diunggah Asisten UMK (Read-Only).',
                          style: const TextStyle(
                            fontSize: 12,
                            color: Color(0xFF9A3412),
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),

              // Search Bar
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
                child: TextField(
                  controller: _searchController,
                  decoration: InputDecoration(
                    prefixIcon: const Icon(
                      Icons.search_rounded,
                      color: AppColors.primary,
                    ),
                    hintText:
                        'Cari judul, platform, produk, atau nama asisten...',
                    isDense: true,
                    suffixIcon: _searchQuery.isEmpty
                        ? null
                        : IconButton(
                            onPressed: () {
                              _searchController.clear();
                              setState(() => _searchQuery = '');
                            },
                            icon: const Icon(Icons.close_rounded, size: 18),
                          ),
                  ),
                  onChanged: (val) => setState(() => _searchQuery = val),
                ),
              ),

              // Platform Filter Chips
              SizedBox(
                height: 46,
                child: ListView.separated(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  scrollDirection: Axis.horizontal,
                  itemCount: _platformFilters.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (context, index) {
                    final pf = _platformFilters[index];
                    final isSelected = _selectedPlatform == pf['id'];
                    return ChoiceChip(
                      label: Text(pf['label']!),
                      selected: isSelected,
                      selectedColor: AppColors.primary.withAlpha(35),
                      labelStyle: TextStyle(
                        color: isSelected
                            ? AppColors.primary
                            : AppColors.textPrimary,
                        fontWeight: isSelected
                            ? FontWeight.bold
                            : FontWeight.normal,
                        fontSize: 12,
                      ),
                      onSelected: (_) {
                        setState(() {
                          _selectedPlatform = pf['id']!;
                        });
                      },
                    );
                  },
                ),
              ),
              const Divider(height: 1),

              Expanded(
                child: RefreshIndicator(
                  onRefresh: () async {
                    ref.invalidate(storeContentsProvider(effectiveStoreId));
                  },
                  child: ListView(
                    padding: EdgeInsets.fromLTRB(
                      16,
                      16,
                      16,
                      widget.isReadOnly ? 24 : 88,
                    ),
                    children: [
                      _buildSummaryCard(filtered),
                      const SizedBox(height: 16),
                      if (contents.isEmpty)
                        _buildEmptyState(effectiveStoreId)
                      else if (filtered.isEmpty)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 40),
                          child: Column(
                            children: [
                              Icon(
                                Icons.filter_alt_off_outlined,
                                size: 52,
                                color: AppColors.textMuted,
                              ),
                              const SizedBox(height: 12),
                              const Text(
                                'Tidak ada konten yang cocok dengan filter',
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              const SizedBox(height: 6),
                              TextButton(
                                onPressed: () {
                                  _searchController.clear();
                                  setState(() {
                                    _selectedPlatform = 'all';
                                    _searchQuery = '';
                                  });
                                },
                                child: const Text('Reset Filter'),
                              ),
                            ],
                          ),
                        )
                      else
                        ...filtered.map(
                          (item) => Padding(
                            padding: const EdgeInsets.only(bottom: 12),
                            child: _buildContentCard(
                              context,
                              item,
                              effectiveStoreId,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _openCreateForm(String effectiveStoreId) async {
    final result = await context.push<bool>(
      '/assistant/contents/create?storeId=$effectiveStoreId',
    );
    if (result == true) {
      ref.invalidate(storeContentsProvider(effectiveStoreId));
      ref.invalidate(assistanceLogsProvider(effectiveStoreId));
    }
  }

  Future<void> _openEditForm(
    StoreContentModel item,
    String effectiveStoreId,
  ) async {
    final result = await context.push<bool>(
      '/assistant/contents/edit/${item.id}?storeId=$effectiveStoreId',
      extra: item,
    );
    if (result == true) {
      ref.invalidate(storeContentsProvider(effectiveStoreId));
      ref.invalidate(assistanceLogsProvider(effectiveStoreId));
    }
  }

  Widget _buildSummaryCard(List<StoreContentModel> items) {
    final totalContents = items.length;
    final totalReach = items.fold<int>(0, (s, c) => s + c.reachCount);
    final totalLikes = items.fold<int>(0, (s, c) => s + c.likesCount);
    final totalComments = items.fold<int>(0, (s, c) => s + c.commentsCount);
    final totalShares = items.fold<int>(0, (s, c) => s + c.sharesCount);
    final totalInquiries = items.fold<int>(0, (s, c) => s + c.inquiriesCount);

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [AppColors.primaryHover, AppColors.primary],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.insights_rounded, color: Colors.white, size: 20),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Ringkasan Konten & Performa Engagement',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 15,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              _buildSummaryPill('Total Konten', totalContents.toString()),
              _buildSummaryPill('Views / Reach', totalReach.toString()),
              _buildSummaryPill('Likes', totalLikes.toString()),
              _buildSummaryPill('Komentar', totalComments.toString()),
              _buildSummaryPill('Shares', totalShares.toString()),
              _buildSummaryPill('Leads / Chat', totalInquiries.toString()),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildSummaryPill(String label, String value) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.white.withAlpha(28),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            value,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 16,
              fontWeight: FontWeight.bold,
            ),
          ),
          Text(
            label,
            style: const TextStyle(color: Colors.white70, fontSize: 11),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyState(String effectiveStoreId) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 48),
      child: Column(
        children: [
          Icon(
            Icons.campaign_outlined,
            size: 64,
            color: AppColors.textMuted,
          ),
          const SizedBox(height: 16),
          Text(
            widget.isReadOnly
                ? 'Belum Ada Konten dari Asisten UMK'
                : 'Belum Ada Konten & Engagement',
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(
              widget.isReadOnly
                  ? 'Asisten pendamping belum mencatat link bukti konten platform eksternal atau angka engagement untuk toko ini.'
                  : 'Catat platform eksternal tempat konten UMK diupload, link bukti tayang, dan angka engagement (Reach, Likes, Komentar, Share, Leads).',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
            ),
          ),
          if (!widget.isReadOnly) ...[
            const SizedBox(height: 16),
            ElevatedButton.icon(
              onPressed: () => _openCreateForm(effectiveStoreId),
              icon: const Icon(Icons.add),
              label: const Text('Catat Konten Pertama'),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _syncContent(
    StoreContentModel item,
    String currentStoreId,
  ) async {
    if (_syncingIds.contains(item.id)) return;
    setState(() => _syncingIds.add(item.id));
    try {
      final service = ref.read(assistantServiceProvider);
      await service.syncContentEngagement(item.id);
      ref.invalidate(storeContentsProvider(currentStoreId));
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Sinkronisasi "${item.title}" selesai.'),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Gagal sinkronisasi: ${formatUserFriendlyError(e)}',
            ),
            backgroundColor: Colors.red.shade700,
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _syncingIds.remove(item.id));
      }
    }
  }

  Widget _buildSyncStatusBadge(StoreContentModel item) {
    final Color bg;
    final Color fg;
    final IconData icon;
    switch (item.syncStatus) {
      case 'synced':
        bg = AppColors.successLight;
        fg = Colors.green.shade800;
        icon = Icons.check_circle_outline;
      case 'unsupported':
        bg = AppColors.border;
        fg = Colors.grey.shade800;
        icon = Icons.block_outlined;
      case 'failed':
      case 'error':
        bg = AppColors.errorLight;
        fg = Colors.red.shade800;
        icon = Icons.error_outline;
      case 'pending':
      default:
        bg = Colors.amber.shade50;
        fg = Colors.amber.shade900;
        icon = Icons.schedule;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: fg),
          const SizedBox(width: 4),
          Text(
            item.syncStatusLabel,
            style: TextStyle(
              color: fg,
              fontSize: 11,
              fontWeight: FontWeight.bold,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildContentCard(
    BuildContext context,
    StoreContentModel item,
    String currentStoreId,
  ) {
    final hasExternalUrl =
        item.externalUrl != null && item.externalUrl!.trim().isNotEmpty;
    final hasProduct =
        item.productName != null && item.productName!.trim().isNotEmpty;
    final isSyncing = _syncingIds.contains(item.id);

    return Card(
      elevation: 2,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: AppColors.border),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: widget.isReadOnly
            ? null
            : () => _openEditForm(item, currentStoreId),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Badges & optional Edit/Delete actions
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: AppColors.primaryLight,
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: Colors.orange.shade200),
                          ),
                          child: Text(
                            item.socialPlatformLabel,
                            style: const TextStyle(
                              color: AppColors.primaryHover,
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.orange.shade100,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            item.contentTypeLabel,
                            style: TextStyle(
                              color: Colors.orange.shade900,
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: AppColors.surfaceMuted,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            item.mediaFormatLabel,
                            style: TextStyle(
                              color: Colors.grey.shade800,
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (!widget.isReadOnly)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          tooltip: 'Edit',
                          icon: const Icon(
                            Icons.edit_outlined,
                            size: 20,
                            color: AppColors.primary,
                          ),
                          onPressed: () => _openEditForm(item, currentStoreId),
                        ),
                        IconButton(
                          tooltip: 'Hapus',
                          icon: const Icon(
                            Icons.delete_outline,
                            size: 20,
                            color: Colors.red,
                          ),
                          onPressed: () =>
                              _confirmDelete(context, item, currentStoreId),
                        ),
                      ],
                    ),
                ],
              ),
              const SizedBox(height: 10),

              Text(
                item.title,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                ),
              ),

              const SizedBox(height: 6),
              Row(
                children: [
                  Icon(
                    Icons.person_outline,
                    size: 14,
                    color: AppColors.textSecondary,
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      'Diupload oleh Asisten: ${item.creatorName ?? 'Asisten UMK'}',
                      style: TextStyle(
                        fontSize: 12,
                        color: AppColors.textSecondary,
                        fontWeight: FontWeight.w500,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    DateFormatter.format(item.createdAt),
                    style: TextStyle(fontSize: 11, color: AppColors.textSecondary),
                  ),
                ],
              ),

              if (item.body != null && item.body!.trim().isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  item.body!,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 13, color: Colors.grey.shade800),
                ),
              ],

              if (hasProduct) ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.primarySurface,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: Colors.orange.shade200),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.shopping_bag_outlined,
                        size: 16,
                        color: AppColors.primaryHover,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          item.productName!,
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (item.productPrice != null)
                        Text(
                          CurrencyFormatter.format(item.productPrice!),
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            color: AppColors.primary,
                          ),
                        ),
                    ],
                  ),
                ),
              ],

              // Engagement Metrics Box
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.grey.shade50,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppColors.border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Wrap(
                            spacing: 8,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                'Performa Engagement',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.bold,
                                  color: AppColors.textSecondary,
                                ),
                              ),
                              _buildSyncStatusBadge(item),
                            ],
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          '${item.totalInteractions} Interaksi',
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                            color: AppColors.primaryHover,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 12,
                      runSpacing: 6,
                      children: [
                        _buildSmallStat(
                          Icons.visibility_outlined,
                          '${item.reachCount} Reach',
                        ),
                        _buildSmallStat(
                          Icons.favorite_border,
                          '${item.likesCount} Likes',
                        ),
                        _buildSmallStat(
                          Icons.chat_bubble_outline,
                          '${item.commentsCount} Komentar',
                        ),
                        _buildSmallStat(
                          Icons.share_outlined,
                          '${item.sharesCount} Share',
                        ),
                        _buildSmallStat(
                          Icons.mark_chat_unread_outlined,
                          '${item.inquiriesCount} Leads',
                        ),
                      ],
                    ),
                    if (item.lastSyncedAt != null ||
                        (item.syncError != null &&
                            item.syncError!.trim().isNotEmpty)) ...[
                      const SizedBox(height: 8),
                      if (item.lastSyncedAt != null)
                        Text(
                          'Terakhir sinkron: ${DateFormatter.format(item.lastSyncedAt!)}',
                          style: TextStyle(
                            fontSize: 11,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      if (item.syncError != null &&
                          item.syncError!.trim().isNotEmpty)
                        Text(
                          item.syncError!,
                          style: TextStyle(
                            fontSize: 11,
                            color: Colors.red.shade700,
                          ),
                        ),
                    ],
                  ],
                ),
              ),

              if (!widget.isReadOnly) ...[
                const SizedBox(height: 10),
                Align(
                  alignment: Alignment.centerLeft,
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                    ),
                    onPressed: isSyncing
                        ? null
                        : () => _syncContent(item, currentStoreId),
                    icon: isSyncing
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.sync_rounded, size: 15),
                    label: Text(
                      isSyncing ? 'Menyinkronkan...' : 'Sync',
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                ),
              ],

              if (hasExternalUrl) ...[
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.primary,
                        foregroundColor: Colors.white,
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                      ),
                      onPressed: () =>
                          _openExternalUrl(context, item.externalUrl!),
                      icon: const Icon(Icons.open_in_new, size: 15),
                      label: Text(
                        'Buka Bukti di ${item.socialPlatformLabel}',
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 8,
                        ),
                      ),
                      onPressed: () async {
                        await Clipboard.setData(
                          ClipboardData(text: item.externalUrl!.trim()),
                        );
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('Link bukti konten berhasil disalin!'),
                            ),
                          );
                        }
                      },
                      icon: const Icon(Icons.copy_outlined, size: 15),
                      label: const Text(
                        'Salin Link',
                        style: TextStyle(fontSize: 12),
                      ),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 10),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  foregroundColor: AppColors.primaryHover,
                  side: BorderSide(color: Colors.orange.shade300),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                ),
                onPressed: () async {
                  final donationLink = buildDonationPageLink(
                    storeId: currentStoreId,
                    contentId: item.id,
                  );
                  await Clipboard.setData(ClipboardData(text: donationLink));
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text(
                          'Link halaman donasi konten berhasil disalin untuk caption!',
                        ),
                      ),
                    );
                  }
                },
                icon: const Icon(Icons.volunteer_activism_outlined, size: 15),
                label: const Text(
                  'Salin Link Donasi Konten',
                  style: TextStyle(fontSize: 12),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSmallStat(IconData icon, String text) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 14, color: Colors.indigo.shade700),
        const SizedBox(width: 4),
        Text(
          text,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: Colors.grey.shade800,
          ),
        ),
      ],
    );
  }

  Future<void> _openExternalUrl(BuildContext context, String rawUrl) async {
    final trimmed = rawUrl.trim();
    final normalized =
        trimmed.startsWith('http://') || trimmed.startsWith('https://')
        ? trimmed
        : 'https://$trimmed';
    final uri = Uri.tryParse(normalized);
    if (uri == null) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Format link bukti tidak valid.')),
        );
      }
      return;
    }
    final launched = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!launched && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Tidak dapat membuka tautan eksternal.')),
      );
    }
  }

  void _confirmDelete(
    BuildContext context,
    StoreContentModel item,
    String currentStoreId,
  ) {
    showDialog(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        title: const Text('Hapus Konten UMK'),
        content: Text(
          'Apakah Anda yakin ingin menghapus konten "${item.title}"?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogCtx),
            child: const Text('Batal'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () async {
              Navigator.pop(dialogCtx);
              try {
                final service = ref.read(assistantServiceProvider);
                await service.deleteStoreContent(
                  contentId: item.id,
                  storeId: currentStoreId,
                  title: item.title,
                );
                ref.invalidate(storeContentsProvider(currentStoreId));
                ref.invalidate(assistanceLogsProvider(currentStoreId));
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Konten berhasil dihapus')),
                  );
                }
              } catch (e) {
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        'Gagal menghapus konten: ${formatUserFriendlyError(e)}',
                      ),
                    ),
                  );
                }
              }
            },
            child: const Text('Hapus', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
  }
}
