import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mobile/core/theme/app_colors.dart';
import 'package:mobile/core/utils/currency_formatter.dart';
import 'package:mobile/core/utils/error_formatter.dart';
import 'package:mobile/features/assistant/models/store_content_model.dart';
import 'package:mobile/features/assistant/providers/assistant_providers.dart';
import 'package:mobile/features/donation/services/buyer_donation_service.dart';
import 'package:mobile/features/store/providers/store_provider.dart';

/// Detects a supported social media platform from a pasted content URL.
String? detectSocialPlatformFromUrl(String rawUrl) {
  final trimmed = rawUrl.trim();
  if (trimmed.isEmpty) return null;

  final normalized = trimmed.contains('://') ? trimmed : 'https://$trimmed';
  final uri = Uri.tryParse(normalized);
  final host = uri?.host.toLowerCase() ?? '';
  if (host.isEmpty) return null;

  bool matchesHost(String domain) => host == domain || host.endsWith('.$domain');

  if (matchesHost('youtube.com') || matchesHost('youtu.be')) return 'youtube';
  if (matchesHost('instagram.com') || matchesHost('instagr.am')) {
    return 'instagram';
  }
  if (matchesHost('tiktok.com')) return 'tiktok';
  if (matchesHost('facebook.com') ||
      matchesHost('fb.watch') ||
      matchesHost('fb.com')) {
    return 'facebook';
  }
  if (matchesHost('wa.me') || matchesHost('whatsapp.com')) return 'whatsapp';
  return null;
}

class StoreContentFormPage extends ConsumerStatefulWidget {
  final String storeId;
  final StoreContentModel? existingContent;

  const StoreContentFormPage({
    super.key,
    required this.storeId,
    this.existingContent,
  });

  @override
  ConsumerState<StoreContentFormPage> createState() =>
      _StoreContentFormPageState();
}

class _StoreContentFormPageState extends ConsumerState<StoreContentFormPage> {
  final _formKey = GlobalKey<FormState>();
  late TextEditingController _titleController;
  late TextEditingController _bodyController;
  late TextEditingController _externalUrlController;
  late String _contentType;
  late String _mediaFormat;
  late String _socialPlatform;
  String? _productId;
  bool _isLoading = false;

  static const List<Map<String, String>> _contentTypeOptions = [
    {'value': 'promo', 'label': 'Promosi Diskon/Penawaran'},
    {'value': 'banner', 'label': 'Banner Spanduk/Situs'},
    {'value': 'storytelling', 'label': 'Kisah Produk/UMK'},
    {'value': 'social', 'label': 'Post Media Sosial'},
    {'value': 'educational', 'label': 'Materi Edukasi UMK'},
  ];

  static const List<Map<String, String>> _mediaFormatOptions = [
    {'value': 'image', 'label': 'Gambar / Foto'},
    {'value': 'video', 'label': 'Video'},
    {'value': 'short_video', 'label': 'Reels / TikTok / Shorts'},
    {'value': 'carousel', 'label': 'Carousel Slide'},
    {'value': 'article', 'label': 'Artikel / Teks'},
  ];

  static const List<Map<String, String>> _socialPlatformOptions = [
    {'value': 'instagram', 'label': 'Instagram'},
    {'value': 'tiktok', 'label': 'TikTok'},
    {'value': 'youtube', 'label': 'YouTube'},
    {'value': 'facebook', 'label': 'Facebook'},
    {'value': 'whatsapp', 'label': 'WhatsApp'},
  ];

  String _resolveOption(
    String? candidate,
    List<Map<String, String>> options,
    String fallback,
  ) {
    if (candidate != null && options.any((o) => o['value'] == candidate)) {
      return candidate;
    }
    return fallback;
  }

  @override
  void initState() {
    super.initState();
    final existing = widget.existingContent;
    _titleController = TextEditingController(text: existing?.title ?? '');
    _bodyController = TextEditingController(text: existing?.body ?? '');
    _externalUrlController = TextEditingController(
      text: existing?.externalUrl ?? '',
    );

    _contentType = _resolveOption(
      existing?.contentType,
      _contentTypeOptions,
      'promo',
    );
    _mediaFormat = _resolveOption(
      existing?.mediaFormat,
      _mediaFormatOptions,
      'image',
    );
    _socialPlatform = _resolveOption(
      existing?.socialPlatform,
      _socialPlatformOptions,
      'instagram',
    );
    _productId = existing?.productId;
  }

  @override
  void dispose() {
    _titleController.dispose();
    _bodyController.dispose();
    _externalUrlController.dispose();
    super.dispose();
  }

  Future<void> _submitForm() async {
    if (!_formKey.currentState!.validate()) return;

    setState(() {
      _isLoading = true;
    });

    try {
      final service = ref.read(assistantServiceProvider);
      final externalUrl = _externalUrlController.text.trim();
      final bodyText = _bodyController.text.trim();

      if (widget.existingContent == null) {
        await service.createStoreContent(
          storeId: widget.storeId,
          title: _titleController.text.trim(),
          contentType: _contentType,
          socialPlatform: _socialPlatform,
          mediaFormat: _mediaFormat,
          externalUrl: externalUrl,
          body: bodyText.isEmpty ? null : bodyText,
          productId: _productId,
        );
      } else {
        await service.updateStoreContent(
          contentId: widget.existingContent!.id,
          storeId: widget.storeId,
          title: _titleController.text.trim(),
          contentType: _contentType,
          socialPlatform: _socialPlatform,
          mediaFormat: _mediaFormat,
          externalUrl: externalUrl,
          body: bodyText.isEmpty ? null : bodyText,
          productId: _productId,
        );
      }

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              widget.existingContent == null
                  ? 'Konten berhasil dicatat!'
                  : 'Konten berhasil diperbarui!',
            ),
          ),
        );
        Navigator.pop(context, true);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Gagal menyimpan konten: ${formatUserFriendlyError(e)}'),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isEditing = widget.existingContent != null;
    final productsAsync = ref.watch(
      publicStoreProductsProvider(widget.storeId),
    );

    return Scaffold(
      appBar: AppBar(
        title: Text(
          isEditing ? 'Edit Konten' : 'Catat Konten',
        ),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.primaryLight,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: Colors.orange.shade200),
                ),
                child: const Row(
                  children: [
                    Icon(
                      Icons.link_rounded,
                      color: AppColors.primaryHover,
                      size: 20,
                    ),
                    SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Catat platform eksternal dan link bukti tayang konten UMK. Metrik engagement disinkronkan otomatis dari platform melalui tombol Sync.',
                        style: TextStyle(
                          fontSize: 12,
                          color: Color(0xFF9A3412),
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 16),

              TextFormField(
                controller: _titleController,
                decoration: const InputDecoration(
                  labelText: 'Judul Konten *',
                  hintText: 'Contoh: Reels Promo Kemerdekaan Toko Kerajinan',
                  border: OutlineInputBorder(),
                ),
                validator: (val) {
                  if (val == null || val.trim().isEmpty) {
                    return 'Judul konten wajib diisi';
                  }
                  return null;
                },
              ),

              const SizedBox(height: 16),

              DropdownButtonFormField<String>(
                key: ValueKey(_socialPlatform),
                isExpanded: true,
                initialValue: _socialPlatform,
                decoration: const InputDecoration(
                  labelText: 'Platform Media Sosial *',
                  helperText: 'Otomatis menyesuaikan saat link ditempel',
                  border: OutlineInputBorder(),
                ),
                items: _socialPlatformOptions.map((opt) {
                  return DropdownMenuItem<String>(
                    value: opt['value']!,
                    child: Text(
                      opt['label']!,
                      overflow: TextOverflow.ellipsis,
                      maxLines: 1,
                    ),
                  );
                }).toList(),
                onChanged: (val) {
                  if (val != null) {
                    setState(() {
                      _socialPlatform = val;
                    });
                  }
                },
              ),

              const SizedBox(height: 16),

              TextFormField(
                controller: _externalUrlController,
                keyboardType: TextInputType.url,
                onChanged: (val) {
                  final detected = detectSocialPlatformFromUrl(val);
                  if (detected != null && detected != _socialPlatform) {
                    setState(() {
                      _socialPlatform = detected;
                    });
                  }
                },
                decoration: const InputDecoration(
                  labelText: 'Link Bukti Konten Eksternal *',
                  hintText:
                      'https://www.instagram.com/reel/... atau https://vt.tiktok.com/...',
                  border: OutlineInputBorder(),
                ),
                validator: (val) {
                  final trimmed = val?.trim() ?? '';
                  if (trimmed.isEmpty) {
                    return 'Link bukti konten wajib diisi';
                  }
                  final uri = Uri.tryParse(trimmed);
                  if (uri == null ||
                      (uri.scheme != 'http' && uri.scheme != 'https') ||
                      uri.host.isEmpty) {
                    return 'Masukkan URL valid (diawali http:// atau https://)';
                  }
                  return null;
                },
              ),

              const SizedBox(height: 16),

              DropdownButtonFormField<String>(
                isExpanded: true,
                initialValue: _contentType,
                decoration: const InputDecoration(
                  labelText: 'Jenis Konten *',
                  border: OutlineInputBorder(),
                ),
                items: _contentTypeOptions.map((opt) {
                  return DropdownMenuItem<String>(
                    value: opt['value']!,
                    child: Text(
                      opt['label']!,
                      overflow: TextOverflow.ellipsis,
                      maxLines: 1,
                    ),
                  );
                }).toList(),
                onChanged: (val) {
                  if (val != null) {
                    setState(() {
                      _contentType = val;
                    });
                  }
                },
              ),

              const SizedBox(height: 16),

              DropdownButtonFormField<String>(
                isExpanded: true,
                initialValue: _mediaFormat,
                decoration: const InputDecoration(
                  labelText: 'Bentuk Konten (Format Media) *',
                  border: OutlineInputBorder(),
                ),
                items: _mediaFormatOptions.map((opt) {
                  return DropdownMenuItem<String>(
                    value: opt['value']!,
                    child: Text(
                      opt['label']!,
                      overflow: TextOverflow.ellipsis,
                      maxLines: 1,
                    ),
                  );
                }).toList(),
                onChanged: (val) {
                  if (val != null) {
                    setState(() {
                      _mediaFormat = val;
                    });
                  }
                },
              ),

              const SizedBox(height: 16),

              productsAsync.when(
                data: (products) {
                  final validProductId =
                      products.any((p) => p.id == _productId)
                          ? _productId
                          : null;
                  return DropdownButtonFormField<String?>(
                    isExpanded: true,
                    initialValue: validProductId,
                    decoration: const InputDecoration(
                      labelText: 'Produk yang Dipromosikan (Opsional)',
                      hintText: 'Pilih produk yang ditautkan pada konten ini',
                      border: OutlineInputBorder(),
                    ),
                    items: [
                      const DropdownMenuItem<String?>(
                        value: null,
                        child: Text(
                          'Tanpa Produk Spesifik (Konten Non-Produk / Branding UMK)',
                          overflow: TextOverflow.ellipsis,
                          maxLines: 1,
                        ),
                      ),
                      ...products.map((p) {
                        return DropdownMenuItem<String?>(
                          value: p.id,
                          child: Text(
                            '${p.name} (${CurrencyFormatter.format(p.price)})',
                            overflow: TextOverflow.ellipsis,
                            maxLines: 1,
                          ),
                        );
                      }),
                    ],
                    onChanged: (val) {
                      setState(() {
                        _productId = val;
                      });
                    },
                  );
                },
                error: (err, stack) => const SizedBox.shrink(),
                loading: () => const LinearProgressIndicator(),
              ),

              const SizedBox(height: 16),

              TextFormField(
                controller: _bodyController,
                maxLines: 4,
                decoration: const InputDecoration(
                  labelText: 'Caption / Catatan Konten (Opsional)',
                  hintText:
                      'Tuliskan ringkasan caption, target audiens, atau catatan evaluasi konten...',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  OutlinedButton.icon(
                    onPressed: () {
                      final donationLink = buildDonationPageLink(
                        storeId: widget.storeId,
                        contentId: widget.existingContent?.id,
                      );
                      final currentText = _bodyController.text.trimRight();
                      _bodyController.text = currentText.isEmpty
                          ? 'Dukung UMK via link donasi: $donationLink'
                          : '$currentText\n\nDukung UMK via link donasi: $donationLink';
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text(
                            'Link halaman donasi disisipkan ke caption konten.',
                          ),
                        ),
                      );
                    },
                    icon: const Icon(Icons.add_link, size: 16),
                    label: Text(
                      widget.existingContent != null
                          ? 'Sisipkan Link Donasi Konten'
                          : 'Sisipkan Link Donasi Toko',
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: () async {
                      final donationLink = buildDonationPageLink(
                        storeId: widget.storeId,
                        contentId: widget.existingContent?.id,
                      );
                      await Clipboard.setData(ClipboardData(text: donationLink));
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Link halaman donasi disalin!'),
                          ),
                        );
                      }
                    },
                    icon: const Icon(Icons.copy_outlined, size: 15),
                    label: const Text(
                      'Salin Link Donasi',
                      style: TextStyle(fontSize: 12),
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 24),

              SizedBox(
                width: double.infinity,
                height: 48,
                child: ElevatedButton(
                  onPressed: _isLoading ? null : _submitForm,
                  child: _isLoading
                      ? const SizedBox(
                          height: 20,
                          width: 20,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : Text(
                          isEditing ? 'Simpan Perubahan' : 'Simpan Konten',
                          style: const TextStyle(fontSize: 16),
                        ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
