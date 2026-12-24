import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'package:mobile/core/theme/app_colors.dart';
import 'package:mobile/features/address/models/address_model.dart';
import 'package:mobile/features/address/providers/address_provider.dart';

class AddressListPage extends ConsumerStatefulWidget {
  const AddressListPage({super.key});

  @override
  ConsumerState<AddressListPage> createState() => _AddressListPageState();
}

class _AddressListPageState extends ConsumerState<AddressListPage> {
  String? updatingAddressId;

  Future<void> setDefault(AddressModel address) async {
    setState(() {
      updatingAddressId = address.id;
    });

    try {
      final service = ref.read(addressServiceProvider);

      await service.setDefaultAddress(address.id);

      ref.invalidate(addressProvider);
    } finally {
      if (mounted) {
        setState(() {
          updatingAddressId = null;
        });
      }
    }
  }

  Future<void> deleteAddress(AddressModel address) async {
    final shouldDelete = await showDialog<bool>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Hapus Alamat?'),
          content: const Text(
            'Alamat ini akan dihapus dari daftar alamat pengiriman Anda.',
          ),
          actions: [
            TextButton(
              onPressed: () {
                Navigator.of(context).pop(false);
              },
              child: const Text('Batal'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: AppColors.error),
              onPressed: () {
                Navigator.of(context).pop(true);
              },
              child: const Text('Hapus'),
            ),
          ],
        );
      },
    );

    if (shouldDelete != true) {
      return;
    }

    setState(() {
      updatingAddressId = address.id;
    });

    try {
      final service = ref.read(addressServiceProvider);

      await service.deleteAddress(address.id);

      ref.invalidate(addressProvider);

      if (!mounted) {
        return;
      }

      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Alamat berhasil dihapus')));
    } catch (error) {
      if (!mounted) {
        return;
      }

      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(error.toString())));
    } finally {
      if (mounted) {
        setState(() {
          updatingAddressId = null;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final addressAsync = ref.watch(addressProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('Daftar Alamat')),
      bottomNavigationBar: SafeArea(
        top: false,
        child: Container(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
          decoration: const BoxDecoration(
            color: AppColors.background,
            border: Border(top: BorderSide(color: AppColors.border)),
          ),
          child: SizedBox(
            width: double.infinity,
            height: 48,
            child: ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.ctaDark,
              ),
              onPressed: () => context.push('/addresses/create'),
              icon: const Icon(Icons.add_location_alt_outlined, size: 18),
              label: const Text('Tambah Alamat Baru'),
            ),
          ),
        ),
      ),
      body: addressAsync.when(
        data: (addresses) {
          if (addresses.isEmpty) {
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
                        Icons.location_on_outlined,
                        size: 32,
                        color: AppColors.primaryHover,
                      ),
                    ),
                    const SizedBox(height: 12),
                    const Text(
                      'Belum Ada Alamat Tersimpan',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      'Tambahkan alamat pengiriman agar proses checkout lebih cepat.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: AppColors.textSecondary),
                    ),
                  ],
                ),
              ),
            );
          }

          return RefreshIndicator(
            onRefresh: () async {
              ref.invalidate(addressProvider);
            },
            child: ListView.separated(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
              itemCount: addresses.length,
              separatorBuilder: (context, index) => const SizedBox(height: 12),
              itemBuilder: (context, index) {
                return buildAddressCard(addresses[index]);
              },
            ),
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

  Widget buildAddressCard(AddressModel address) {
    final isUpdating = updatingAddressId == address.id;

    return InkWell(
      borderRadius: BorderRadius.circular(20),
      onTap: (isUpdating || address.isDefault)
          ? null
          : () => setDefault(address),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: address.isDefault
              ? AppColors.primarySurface
              : AppColors.surface,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: address.isDefault ? AppColors.primary : AppColors.border,
            width: address.isDefault ? 1.4 : 1,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  address.isDefault
                      ? Icons.radio_button_checked_rounded
                      : Icons.radio_button_off_rounded,
                  size: 18,
                  color: address.isDefault
                      ? AppColors.primary
                      : AppColors.textMuted,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    address.label?.isNotEmpty == true
                        ? address.label!
                        : address.recipientName,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.bold,
                      color: AppColors.textPrimary,
                    ),
                  ),
                ),
                if (address.isDefault) buildDefaultBadge(),
              ],
            ),
            if (address.latitude != null && address.longitude != null) ...[
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: AppColors.infoLight,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.gps_fixed_rounded,
                      size: 12,
                      color: AppColors.info,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      'GPS Terpasang (${address.latitude!.toStringAsFixed(4)}, ${address.longitude!.toStringAsFixed(4)})',
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: AppColors.info,
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 10),
            Text(
              '${address.recipientName} • ${address.phoneNumber}',
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: AppColors.textPrimary,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              address.fullAddress,
              style: const TextStyle(
                fontSize: 13,
                color: AppColors.textSecondary,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              '${address.city}, ${address.province}',
              style: const TextStyle(
                fontSize: 12,
                color: AppColors.textSecondary,
              ),
            ),
            if (address.notes != null && address.notes!.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                'Patokan: ${address.notes!}',
                style: const TextStyle(
                  fontSize: 12,
                  fontStyle: FontStyle.italic,
                  color: AppColors.textSecondary,
                ),
              ),
            ],
            const SizedBox(height: 10),
            const Divider(height: 1),
            Row(
              children: [
                if (!address.isDefault)
                  TextButton(
                    onPressed: isUpdating ? null : () => setDefault(address),
                    child: const Text('Jadikan Utama'),
                  ),
                const Spacer(),
                TextButton.icon(
                  onPressed: isUpdating
                      ? null
                      : () => context.push('/addresses/${address.id}/edit'),
                  icon: const Icon(Icons.edit_outlined, size: 16),
                  label: const Text('Ubah'),
                ),
                IconButton(
                  tooltip: 'Hapus alamat',
                  onPressed: isUpdating ? null : () => deleteAddress(address),
                  icon: const Icon(
                    Icons.delete_outline_rounded,
                    size: 18,
                    color: AppColors.error,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget buildDefaultBadge() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: AppColors.primaryLight,
        borderRadius: BorderRadius.circular(999),
      ),
      child: const Text(
        'Utama',
        style: TextStyle(
          fontSize: 11,
          color: AppColors.primaryHover,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
  }
}
