import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mobile/core/config/supabase_provider.dart';
import 'package:mobile/core/theme/app_colors.dart';
import 'package:mobile/features/assistant/providers/assistant_providers.dart';
import 'package:mobile/features/auth/providers/auth_provider.dart';
import 'package:mobile/features/auth/providers/saved_accounts_provider.dart';
import 'package:mobile/features/notification/services/push_notification_service.dart';
import 'package:mobile/features/store/providers/store_provider.dart';

class AccountPage extends ConsumerStatefulWidget {
  const AccountPage({super.key});

  @override
  ConsumerState<AccountPage> createState() => _AccountPageState();
}

class _AccountPageState extends ConsumerState<AccountPage> {
  bool _isDeletingAccount = false;

  Future<void> _confirmAndDeleteAccount() async {
    if (_isDeletingAccount) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => const _DeleteAccountConfirmDialog(),
    );

    if (confirmed != true || !mounted) return;

    setState(() {
      _isDeletingAccount = true;
    });

    try {
      await ref.read(authServiceProvider).deleteAccount();
      ref.invalidate(savedAccountsProvider);

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Akun Anda berhasil dihapus.')),
      );
    } catch (error) {
      if (!mounted) return;
      final message = error.toString().replaceFirst('Exception: ', '');
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(message),
          backgroundColor: AppColors.error,
        ),
      );
    } finally {
      if (mounted) {
        setState(() {
          _isDeletingAccount = false;
        });
      }
    }
  }

  Future<void> logout(BuildContext context) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Keluar dari Akun?'),
        content: const Text('Apakah Anda yakin ingin keluar dari akun ini?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Batal'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(context).pop(true),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.error,
              foregroundColor: Colors.white,
            ),
            child: const Text('Keluar'),
          ),
        ],
      ),
    );

    if (confirm == true) {
      await PushNotificationService.instance.revokeOnLogout();
      await supabase.auth.signOut();
    }
  }

  @override
  Widget build(BuildContext context) {
    final appUser = ref.watch(appUserProvider);
    final currentUser = appUser.asData?.value;

    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Akun Saya',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          // Profile Header Card
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(24),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.03),
                  blurRadius: 10,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: appUser.when(
              data: (user) {
                final displayName = user?.fullName ?? 'Pengguna UMK';
                final emailDisplay = user?.email.isNotEmpty == true
                    ? user!.email
                    : (supabase.auth.currentUser?.email ?? user?.phone ?? '');
                final initial = displayName.isNotEmpty
                    ? displayName[0].toUpperCase()
                    : 'U';

                return Row(
                  children: [
                    CircleAvatar(
                      radius: 32,
                      backgroundColor: AppColors.primaryLight,
                      child: Text(
                        initial,
                        style: const TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.bold,
                          color: AppColors.primary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            displayName,
                            style: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                              color: AppColors.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            emailDisplay,
                            style: const TextStyle(
                              fontSize: 13,
                              color: AppColors.textSecondary,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: AppColors.primaryLight,
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Text(
                              user?.roleBadgeLabel ?? 'Pembeli 🛒',
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                                color: AppColors.primaryHover,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                );
              },
              error: (error, stackTrace) => Text(error.toString()),
              loading: () => const LinearProgressIndicator(),
            ),
          ),
          const SizedBox(height: 24),

          // Section 1: Profil Saya
          buildSectionTitle('Profil & Belanja'),
          const SizedBox(height: 10),
          buildActionCard(
            children: [
              buildActionTile(
                icon: Icons.person_outline_rounded,
                iconColor: AppColors.primary,
                title: 'Ubah Profil Saya',
                subtitle: 'Nama lengkap, email, dan nomor HP',
                onTap: () => context.push('/account/edit'),
              ),
              Divider(
                height: 1,
                indent: 66,
                endIndent: 16,
                color: Colors.grey.shade200,
              ),
              buildActionTile(
                icon: Icons.location_on_outlined,
                iconColor: AppColors.primary,
                title: 'Alamat Pengiriman',
                subtitle: 'Atur alamat utama untuk checkout',
                onTap: () => context.push('/addresses'),
              ),
              Divider(
                height: 1,
                indent: 66,
                endIndent: 16,
                color: Colors.grey.shade200,
              ),
              buildActionTile(
                icon: Icons.receipt_long_outlined,
                iconColor: AppColors.primary,
                title: 'Riwayat Pesanan',
                subtitle: 'Lihat status dan riwayat pembelian',
                onTap: () => context.go('/orders'),
              ),
              Divider(
                height: 1,
                indent: 66,
                endIndent: 16,
                color: Colors.grey.shade200,
              ),
              buildActionTile(
                icon: Icons.volunteer_activism_outlined,
                iconColor: AppColors.primary,
                title: 'Donasi UMK Saya',
                subtitle: 'Kelola & lihat riwayat donasi dari konten UMK',
                onTap: () => context.push('/donations'),
              ),
            ],
          ),
          const SizedBox(height: 24),

          // Section 2: Keamanan Akun
          buildSectionTitle('Keamanan & Sandi'),
          const SizedBox(height: 10),
          buildActionCard(
            children: [
              buildActionTile(
                icon: Icons.lock_outline_rounded,
                iconColor: AppColors.primary,
                title: 'Ubah Kata Sandi',
                subtitle: 'Perbarui kata sandi akun Anda',
                onTap: () => context.push('/account/change-password'),
              ),
            ],
          ),
          const SizedBox(height: 24),

          // Section 3: Area Penjual UMK (Highlighted role card)
          buildSectionTitle('Usaha UMK'),
          const SizedBox(height: 10),
          Material(
            color: Colors.transparent,
            child: InkWell(
              borderRadius: BorderRadius.circular(20),
              onTap: () => openSellerArea(context, ref),
              child: Ink(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [Color(0xFF1C1917), Color(0xFFEA580C)],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  borderRadius: BorderRadius.circular(20),
                  boxShadow: [
                    BoxShadow(
                      color: AppColors.primary.withValues(alpha: 0.16),
                      blurRadius: 14,
                      offset: const Offset(0, 6),
                    ),
                  ],
                ),
                child: Row(
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: const Icon(
                        Icons.storefront_rounded,
                        color: Colors.white,
                        size: 22,
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Mode Mitra UMK',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w500,
                              color: Colors.white.withValues(alpha: 0.8),
                            ),
                          ),
                          const Text(
                            'Toko UMK Saya',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.bold,
                              color: Colors.white,
                            ),
                          ),
                          Text(
                            'Kelola produk, stok, dan pesanan toko',
                            style: TextStyle(
                              fontSize: 12,
                              color: Colors.white.withValues(alpha: 0.85),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: const Text(
                        'Buka',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: AppColors.ctaDark,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 24),

          // Section 3.5: Area Asisten UMK
          buildSectionTitle('Pendampingan UMK'),
          const SizedBox(height: 10),
          buildActionCard(
            children: [
              buildActionTile(
                icon: Icons.handshake_outlined,
                iconColor: AppColors.primary,
                title: 'Dashboard Asisten UMK',
                subtitle: currentUser?.role == 'assistant'
                    ? 'Pendampingan toko UMK, riwayat, & konten promosi'
                    : 'Daftar atau masuk sebagai Asisten Pendamping UMK',
                onTap: () => openAssistantArea(context, ref),
              ),
              buildActionTile(
                icon: Icons.school_outlined,
                iconColor: AppColors.primaryHover,
                title: 'Pelatihan & Pembinaan UMK',
                subtitle: 'Jadwal webinar & program pengembangan bisnis UMK',
                onTap: () => context.push('/trainings'),
              ),
            ],
          ),
          const SizedBox(height: 24),

          // Section 3.6: Area Mitra Logistik & Pengiriman (Hanya tampil bagi role ekspedisi, ojek, atau admin)
          if (currentUser != null &&
              (currentUser.isEkspedisi ||
                  currentUser.isOjek ||
                  currentUser.isAdmin)) ...[
            buildSectionTitle('Mitra Logistik & Pengantaran'),
            const SizedBox(height: 10),
            buildActionCard(
              children: [
                if (currentUser.isEkspedisi || currentUser.isAdmin)
                  buildActionTile(
                    icon: Icons.local_shipping_outlined,
                    iconColor: AppColors.primaryHover,
                    title: 'Portal Kurir Ekspedisi',
                    subtitle:
                        'Kelola no resi, status tracking, & pembatalan logistik',
                    onTap: () => openLogisticsArea(context, ref, 'ekspedisi'),
                  ),
                if (currentUser.isAdmin)
                  Divider(
                    height: 1,
                    indent: 66,
                    endIndent: 16,
                    color: Colors.grey.shade200,
                  ),
                if (currentUser.isOjek || currentUser.isAdmin)
                  buildActionTile(
                    icon: Icons.two_wheeler_outlined,
                    iconColor: Colors.deepOrange.shade700,
                    title: 'Portal Driver Ojek',
                    subtitle:
                        'Penerimaan antar lokal, update GPS, & call/chat pembeli',
                    onTap: () => openLogisticsArea(context, ref, 'ojek'),
                  ),
              ],
            ),
            const SizedBox(height: 24),
          ],

          // Section 4: Bantuan & Masukan Sistem
          buildSectionTitle('Bantuan & Masukan'),
          const SizedBox(height: 10),
          buildActionCard(
            children: [
              buildActionTile(
                icon: Icons.support_agent_rounded,
                iconColor: AppColors.primary,
                title: 'Pusat Bantuan & Masukan',
                subtitle: 'Kirim kritik, saran, atau kendala sistem ke admin',
                onTap: () => context.push('/feedback'),
              ),
            ],
          ),
          const SizedBox(height: 24),

          // Section 5: Logout & Hapus Akun
          buildActionCard(
            children: [
              buildActionTile(
                icon: Icons.logout_rounded,
                iconColor: AppColors.error,
                title: 'Keluar Akun',
                subtitle: 'Sign out dari sesi ini',
                textColor: AppColors.error,
                onTap: () => logout(context),
              ),
              Divider(
                height: 1,
                indent: 66,
                endIndent: 16,
                color: Colors.grey.shade200,
              ),
              buildActionTile(
                icon: Icons.delete_forever_outlined,
                iconColor: AppColors.error,
                title: 'Hapus Akun',
                subtitle: _isDeletingAccount
                    ? 'Menghapus akun...'
                    : 'Hapus akun dan data secara permanen',
                textColor: AppColors.error,
                trailing: _isDeletingAccount
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : null,
                onTap: _isDeletingAccount ? null : _confirmAndDeleteAccount,
              ),
            ],
          ),
          const SizedBox(height: 32),
        ],
      ),
    );
  }

  Widget buildSectionTitle(String title) {
    return Text(
      title,
      style: const TextStyle(
        fontSize: 14,
        fontWeight: FontWeight.bold,
        color: AppColors.textSecondary,
        letterSpacing: 0.5,
      ),
    );
  }

  Widget buildActionCard({required List<Widget> children}) {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.02),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(children: children),
    );
  }

  Widget buildActionTile({
    required IconData icon,
    required Color iconColor,
    required String title,
    required String subtitle,
    required VoidCallback? onTap,
    Color? textColor,
    Widget? trailing,
  }) {
    return InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: iconColor.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(icon, color: iconColor, size: 20),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 15,
                      color: textColor ?? AppColors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppColors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            trailing ??
                const Icon(
                  Icons.chevron_right_rounded,
                  color: AppColors.textMuted,
                ),
          ],
        ),
      ),
    );
  }

  Future<void> openSellerArea(BuildContext context, WidgetRef ref) async {
    final store = await ref.read(myStoreProvider.future);
    if (!context.mounted) return;

    if (store == null) {
      context.push('/seller/onboarding');
      return;
    }

    context.push('/seller/store');
  }

  Future<void> openLogisticsArea(
    BuildContext context,
    WidgetRef ref,
    String targetRole,
  ) async {
    final user = await ref.read(appUserProvider.future);
    if (!context.mounted) return;

    final isAuthorized =
        (targetRole == 'ekspedisi' && user?.isEkspedisi == true) ||
        (targetRole == 'ojek' && user?.isOjek == true) ||
        user?.isAdmin == true;

    if (!isAuthorized) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Akses ditolak: Akun Anda tidak memiliki role mitra logistik terkait.',
          ),
        ),
      );
      return;
    }

    context.push('/logistics/$targetRole');
  }

  Future<void> openAssistantArea(BuildContext context, WidgetRef ref) async {
    final user = await ref.read(appUserProvider.future);

    if (!context.mounted) return;

    if (user != null && user.isAssistant) {
      context.push('/assistant/dashboard');
      return;
    }

    if (user != null && user.isSeller) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Akun Penjual UMK tidak dapat diubah menjadi Asisten UMK.',
          ),
        ),
      );
      return;
    }

    final confirm = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        title: const Text('Daftar Sebagai Asisten UMK'),
        content: const Text(
          'Sebagai Asisten UMK, Anda akan dapat mendampingi toko UMK dalam mengelola produk, pesanan, dan membuat konten promosi.\n\nApakah Anda ingin mengaktifkan akun Asisten UMK?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogCtx, false),
            child: const Text('Batal'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(dialogCtx, true),
            child: const Text('Aktifkan Akun Asisten'),
          ),
        ],
      ),
    );

    if (confirm == true) {
      try {
        final service = ref.read(assistantServiceProvider);
        await service.becomeAssistant();
        ref.invalidate(appUserProvider);

        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Selamat! Akun Anda telah diubah menjadi Asisten UMK.',
              ),
            ),
          );
          context.push('/assistant/dashboard');
        }
      } catch (e) {
        if (context.mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text('Gagal mengubah peran: $e')));
        }
      }
    }
  }
}

class _DeleteAccountConfirmDialog extends StatefulWidget {
  const _DeleteAccountConfirmDialog();

  @override
  State<_DeleteAccountConfirmDialog> createState() =>
      _DeleteAccountConfirmDialogState();
}

class _DeleteAccountConfirmDialogState
    extends State<_DeleteAccountConfirmDialog> {
  final TextEditingController _confirmController = TextEditingController();

  @override
  void dispose() {
    _confirmController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isMatched = _confirmController.text.trim() == 'HAPUS';
    return AlertDialog(
      title: const Text('Hapus Akun Permanen?'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Tindakan ini bersifat permanen dan tidak dapat dibatalkan. Profil, alamat, keranjang, dan sesi Anda akan dihapus.',
          ),
          const SizedBox(height: 12),
          const Text(
            'Ketik HAPUS untuk melanjutkan:',
            style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _confirmController,
            textCapitalization: TextCapitalization.characters,
            decoration: const InputDecoration(
              hintText: 'HAPUS',
              border: OutlineInputBorder(),
              isDense: true,
            ),
            onChanged: (_) => setState(() {}),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Batal'),
        ),
        ElevatedButton(
          onPressed: isMatched ? () => Navigator.of(context).pop(true) : null,
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColors.error,
            foregroundColor: Colors.white,
          ),
          child: const Text('Hapus Akun'),
        ),
      ],
    );
  }
}
