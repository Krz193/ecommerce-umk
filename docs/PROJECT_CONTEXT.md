# Konteks Project — Marketplace UMK

Dokumen acuan manusia untuk repo `ecommerce-umk`.
Terakhir diverifikasi dari kode dan migration: 24 Desember 2026 (`mobile` v1.1.0+2).

Aturan kerja agent ada di `AGENTS.md`. Dokumen ini memuat konteks produk, arsitektur, flow, data, status fitur, dan keputusan.
Schema source of truth tetap `supabase/migrations/`; perilaku source of truth tetap kode.

---

## 1. Ringkasan Produk

Marketplace UMK adalah platform e-commerce multi-vendor untuk pelaku Usaha Mikro dan Kecil (UMK) di Indonesia.
Fokus utamanya model operasional terdelegasi: pemilik toko yang kurang melek teknologi dibantu Asisten UMK untuk mengelola toko dan konten promosi.

Peran pengguna:

| Peran | Platform | Tanggung jawab |
| --- | --- | --- |
| `buyer` | Flutter | Cari produk, keranjang, checkout, bayar, lacak pengiriman, review, refund, donasi, training. |
| `seller` | Flutter | Onboarding toko, kelola produk, stok, voucher, flash sale, pesanan, pengiriman, laporan, balas review. |
| `assistant` | Flutter | Bantu toko yang di-assign: kelola produk, konten promosi, pesanan, catat log asistensi. |
| `admin` | Laravel (web) | Moderasi toko/produk, user & role/RBAC, refund, feedback, training, donasi, laporan, broadcast notifikasi, audit log. |
| `ekspedisi` / `ojek` | Flutter | Mitra logistik: klaim order pengiriman, update status, chat/call pembeli. |

Peran dikelola di tabel `roles`, `user_roles`, `permissions`, `role_permissions`, dengan helper Postgres `has_permission()` dan helper role lain (`is_admin`, `is_seller`, `is_assistant`, `is_ekspedisi`, `is_ojek`, `is_store_owner`, `is_store_assistant_user`).
Transisi peran tersedia lewat RPC: `become_seller`, `become_assistant`, `become_logistics_partner`.

---

## 2. Arsitektur & Stack

| Sub-sistem | Teknologi | Lokasi |
| --- | --- | --- |
| Mobile app | Flutter `v1.1.0+2`, Dart SDK `^3.11.5`; `flutter_riverpod ^3.3.1`, `go_router ^17.2.3`, `supabase_flutter ^2.12.4`, `flutter_map`, `flutter_webrtc`, `firebase_messaging`, `flutter_local_notifications` | `mobile/` |
| Admin panel | Laravel `^13.17`, PHP `^8.3`, Inertia `^3.0`, React `^19.2`, TypeScript, Tailwind CSS v4, Radix UI | `admin/` |
| Backend & DB | Supabase (PostgreSQL, RLS, trigger, PL/pgSQL RPC, Auth, Storage) | `supabase/migrations/` |
| Edge Functions | Deno + TypeScript | `supabase/functions/` |
| Payment | Midtrans (Snap/Core, webhook) | Edge Functions + tabel `payments` |
| Logistik | Biteship (area search, tarif, booking, waybill, webhook tracking) | Edge Functions `biteship-*`, `shipping-rates` |
| Push notif | Firebase Cloud Messaging + local notifications | `send-push`, tabel `user_fcm_tokens`, `notifications` |

Pola arsitektur:

* Monolith modular: Supabase sebagai backend utama, Flutter sebagai client, Laravel khusus admin.
* Flutter boleh direct read data publik/aman dan write data non-kritis sesuai RLS, tetapi tidak dipercaya untuk lifecycle transaksi.
* Checkout, pembayaran, settlement, stok, dan perubahan status kritis berjalan di Edge Function/RPC dengan service role atau RLS ketat.
* Admin memakai dua koneksi DB: lokal (session, audit admin) dan `marketplace` (Supabase Postgres).
* Design system Flutter (`v1.1.0+2`): canvas hangat `#FAF6F2`, aksen utama `#F97316`, CTA pill gelap `#111827`, border halus `#EAE2D8`, floating pill `CustomerShell` (`NavigationBar`), serta penanganan bottom safe area & `systemOverlayStyle` untuk Android 15 edge-to-edge (`targetSdk 35`) dan iOS home indicator.

Edge Functions yang ada:

* `checkout` — validasi cart, alamat, produk, stok; hitung total server-side; buat order, order_items snapshot, payment; buat transaksi Midtrans.
* `payment-webhook` — verifikasi signature Midtrans, idempotent settlement, potong stok, bersihkan cart.
* `check-payment-status` — polling read-only status pembayaran.
* `shipping-rates`, `biteship-areas`, `biteship-order`, `biteship-webhook` — tarif, area, booking, tracking pengiriman.
* `update-order-status` — mutasi status order operasional.
* `donation-checkout`, `delete-account`, `send-push`, `_shared`.

---

## 3. Flow Kritis

### 3.1 Auth & Onboarding

```text
Register Supabase Auth
→ trigger handle_new_user
→ insert public.users (role default buyer, user_roles)
→ alamat development default (trigger; sementara untuk testing)
→ session aktif → redirect Flutter
```

* Login/register/logout via Supabase Auth. Route guard di GoRouter berdasar session.
* Provider user-scoped (`autoDispose`) di-invalidate terpusat saat auth berubah untuk cegah bocor data antar akun.
* Buyer menjadi seller lewat `become_seller()` lalu insert `stores` dengan status `pending`; admin menyetujui toko.
* Asisten dan mitra logistik punya RPC transisi peran sendiri.

### 3.2 Checkout & Pembayaran

```text
Client → Edge Function checkout
→ validasi auth, cart milik user, alamat milik user
→ validasi produk published, stok, single-store (MVP)
→ hitung total server-side (harga, voucher, flash sale, ongkir)
→ buat order + order_items snapshot + payment
→ buat transaksi Midtrans → kembalikan token/URL
→ halaman payment: countdown + polling read-only check-payment-status
→ Midtrans webhook → payment-webhook
→ verifikasi signature → idempotency guard
→ paid: potong stok (RPC), bersihkan cart_items, update order/payment; expired/failed: update status
```

Status payment: `pending`, `paid`, `failed`, `expired`, `refunded`, `partially_refunded`.
Status order: `pending`, `confirmed`, `processing`, `shipped`, `completed`, `cancelled`.

Aturan:

* Webhook adalah source of truth lifecycle pembayaran/order. Status dari client tidak dipercaya.
* Settlement replay diabaikan; stok tidak boleh dipotong dua kali.
* Stok divalidasi saat checkout, dipotong hanya setelah settlement. Oversell under concurrency masih risiko yang diketahui.
* Order menyimpan snapshot pengiriman dan item immutable.

### 3.3 Stok

* Stok masuk: RPC `record_stock_in` + log di `stock_movements`.
* Koreksi/opname: RPC `record_stock_adjustment` + log.
* Reservasi/rollback: `reserve_order_stock`, `rollback_order_stock`, `reserve_flash_sale_quota`, `reserve_voucher_quota`.
* Customer tidak boleh update stok produk langsung.

### 3.4 Pengiriman & Logistik

* Seller memilih kurir/layanan; tarif dari `shipping-rates` (Biteship) atau kurir lokal toko (`store_couriers`).
* Booking via `biteship-order`; tracking via `biteship-webhook`; log di `biteship_api_logs`, selisih di `biteship_discrepancies`.
* Alur manual seller: input kurir + nomor resi (`shipment_proof`), buyer konfirmasi terima (`update-order-status`).
* Mitra ekspedisi/ojek mengambil order lewat RPC klaim, update status, dan punya fitur chat/GPS/call (WebRTC).

### 3.5 Refund, Voucher, Flash Sale, Donasi, Training

* Refund/pembatalan: buyer/seller membuat request di `refunds`; admin menangani `refund-cases` (status, catatan, audit).
* Voucher toko: `store_vouchers`, validasi/apply via RPC `validate_and_apply_voucher`.
* Flash sale: `sale_events`, `sale_event_items`, kuota via `reserve_flash_sale_quota`.
* Donasi: alur checkout sendiri (`donations`, `donation-checkout`), dikelola admin. Link publik donasi berupa magic link HTTPS `/donate?storeId=...` (dikonfigurasi via `DONATION_WEB_BASE_URL` di mobile) yang pada Android otomatis memicu intent `umk://donations/pay` dengan `S.browser_fallback_url` ke `?fallback=1` bila aplikasi belum terpasang, serta endpoint `/.well-known/assetlinks.json` (dari `ANDROID_APP_PACKAGE` dan `ANDROID_APP_SHA256_CERT_FINGERPRINTS` di admin).
* Training: `trainings`, `training_participants`, dikelola admin.
* Konten & promosi: `store_contents` (banner, promo, storytelling, sosial, edukasi), terikat opsional ke produk; dikelola seller/assistant/admin.
* Rekomendasi produk: `product_recommendations` + RPC `apply_auto_store_recommendations`.
* Feedback: `system_feedbacks` dari Flutter (`/feedback`), ditangani admin.
* Asistensi: `assistance_logs` dicatat via `log_assistance_activity`.
* Notifikasi: tabel `notifications`, trigger `fn_notify_*`, broadcast admin, push via `send-push` + `user_fcm_tokens`.

---

## 4. Data Model & RLS

Domain tabel utama (daftar lengkap ada di `supabase/migrations/`):

| Domain | Tabel |
| --- | --- |
| Identitas & akses | `users`, `addresses`, `roles`, `user_roles`, `permissions`, `role_permissions` |
| Marketplace | `stores`, `store_assistants`, `store_couriers`, `categories`, `products`, `product_images`, `product_reviews`, `product_recommendations`, `store_contents`, `store_vouchers` |
| Transaksi | `carts`, `cart_items`, `orders`, `order_items`, `payments`, `refunds` |
| Stok | `stock_movements` (plus kolom stok di `products`) |
| Promosi & event | `sale_events`, `sale_event_items` |
| Logistik | `biteship_api_logs`, `biteship_discrepancies` |
| Fitur lain | `donations`, `trainings`, `training_participants`, `system_feedbacks`, `assistance_logs`, `notifications`, `user_fcm_tokens`, `webhook_jobs`, `private_internal_secrets` |

RPC penting (lihat migration untuk definisi):

* Role/otorisasi: `has_permission`, `is_*`, `become_seller`, `become_assistant`, `become_logistics_partner`.
* Order/payment/stok: `process_order_payment_webhook`, `reserve_order_stock`, `rollback_order_stock`, `record_stock_in`, `record_stock_adjustment`, `cancel_pending_order_atomic`, `set_order_shipping_details`, `sweep_expired_pending_orders`.
* Logistik: `claim_logistics_order`, `execute_order_biteship_transaction`, `apply_biteship_webhook_tracking`, `apply_shipping_discrepancy`, `cancel_logistics_shipment`, `get_store_couriers`.
* Promosi: `validate_and_apply_voucher`, `reserve_voucher_quota`, `rollback_voucher_quota`, `reserve_flash_sale_quota`, `calculate_sale_price`.
* Konten & notifikasi: `log_assistance_activity`, `apply_auto_store_recommendations`, `create_notification`, `dispatch_push_notifications`, `mark_all_notifications_read`, `register_fcm_token`.
* Chat/GPS/VoIP: `append_order_driver_message`, `authorize_order_webrtc_call`, `is_order_call_participant`.
* Analitik seller: `get_seller_cart_insights`, `get_store_product_recommendation_metrics`.

Prinsip RLS:

* Semua tabel publik pakai RLS. Buyer hanya akses cart/order/address/review miliknya.
* Seller hanya akses data toko miliknya; assistant hanya toko yang di-assign di `store_assistants`.
* Data publik (produk published, toko published) boleh dibaca guest/authenticated lewat policy terkait.
* Mutasi lifecycle sensitif via service role di Edge Function atau RPC `security definer` dengan pengecekan eksplisit.
* Grant eksplisit per role (`authenticated`, `anon`, `service_role`) ada di migration.
* Kolom sensitif toko/produk dilindungi trigger guard (`enforce_store_sensitive_columns_guard`, dll).

---

## 5. Status Fitur

Status diverifikasi dari kode dan migration. Kolom "Implementasi" menyebut bukti utama, bukan klaim marketing.

### 5.1 Buyer (Flutter)

| Fitur | Status | Bukti / Lokasi |
| --- | --- | --- |
| Auth, profil, ubah password, hapus akun | Selesai | fitur `auth`, `account`, edge `delete-account` |
| Alamat CRUD + pencarian area Biteship | Selesai | fitur `address`, `biteship-areas` |
| Katalog, pencarian, kategori, filter harga | Selesai (redesign v1.1.0) | `home` (filter sheet, kategori 1 baris, quick-add `+`), `explore`, `product` (sticky CTA 2 sisi) |
| Rekomendasi & flash sale & voucher | Selesai (redesign v1.1.0) | `product_recommendations`, `sale_events`, `store_vouchers`, `flash_sale_home_section` |
| Cart & checkout single-store | Selesai (redesign v1.1.0) | `cart` (stepper pill, Bahasa Indonesia), `checkout` (inset bawah dinamis), edge `checkout` |
| Pembayaran Midtrans, countdown, polling | Selesai (redesign v1.1.0) | `payment` (hero status, salin VA, panduan accordion, `SafeArea`), edge `payment-webhook`, `check-payment-status` |
| Riwayat & detail order, timeline | Selesai (redesign v1.1.0) | `orders` (filter status, progress bar 3 tahap), `order_detail` (Bahasa Indonesia, inset bawah) |
| Tracking pengiriman + peta | Selesai | `logistics`, `flutter_map` |
| Confirm received | Selesai | edge `update-order-status` |
| Review & rating bintang | Selesai | `product_reviews`, fitur `product` |
| Refund/pembatalan | Selesai | fitur `order`, tabel `refunds` |
| Donasi | Selesai | `donations`, edge `donation-checkout`, rute `/donations` |
| Training | Selesai | `trainings`, `training_participants`, rute `/trainings` |
| Feedback/helpdesk | Selesai | `system_feedbacks`, rute `/feedback` |
| Notifikasi in-app + push FCM | Selesai | fitur `notification`, `send-push` |
| Chat, VoIP call, GPS dengan driver/ojek | Selesai | `flutter_webrtc`, RPC chat/call, migration `batch_2a_buyer_gps_voip_chat` |

### 5.2 Seller (Flutter)

| Fitur | Status | Bukti / Lokasi |
| --- | --- | --- |
| Onboarding & profil toko | Selesai (redesign v1.1.0) | rute `/seller/onboarding`, `/seller/edit-store`, `/seller/store` (dual quick action `+ Produk` & `Flash Sale`) |
| CRUD produk, gambar, karakteristik (tipe/ukuran/warna), draft/publish | Selesai | `seller/products`, `product_images` |
| Stok masuk, adjustment, stock opname, riwayat movement | Selesai | RPC `record_stock_in`, `record_stock_adjustment`, `stock_movements` |
| Manajemen pesanan, filter/cari, ship order | Selesai | `seller/orders`, `order` |
| Voucher, flash sale | Selesai | `/seller/vouchers`, `/seller/flash-sales` |
| Kurir lokal toko | Selesai | `/seller/local-shipping`, `store_couriers` |
| Konten & promosi | Selesai | `store_contents`, `/seller/content-monitoring` |
| Rekomendasi produk & cart insights | Selesai | `/seller/recommendations`, `/seller/buyer-carts` |
| Laporan barang, keuangan, pembeli, pengiriman | Selesai | `/seller/reports` |
| Balas review pembeli | Selesai | `/seller/reviews` |
| Refund/pembatalan request | Selesai | `refunds`, detail order seller |
| Pengiriman via Biteship | Selesai | edge `biteship-order`, `shipping-rates`, `biteship-webhook` |

### 5.3 Asisten UMK & Mitra Logistik (Flutter)

| Fitur | Status | Bukti / Lokasi |
| --- | --- | --- |
| Dashboard & profil asisten | Selesai | `/assistant/dashboard`, `/assistant/profile` |
| Kelola konten toko | Selesai | `/assistant/contents` |
| Log asistensi otomatis | Selesai | `assistance_logs`, `/assistant/logs` |
| Donasi (sisi asisten) | Selesai | `/assistant/donations` |
| Portal ekspedisi & ojek, klaim order, update status | Selesai | `/logistics/ekspedisi`, `/logistics/ojek`, RPC klaim |

### 5.4 Admin (Laravel)

| Fitur | Status | Controller / Route |
| --- | --- | --- |
| Login admin, guard middleware `admin` | Selesai | Fortify + middleware |
| Dashboard ringkasan | Selesai | `DashboardController` |
| User lookup & CRUD | Selesai | `UserLookupController` |
| Role & permission/RBAC | Selesai | `RoleController` |
| Kategori | Selesai | `CategoryController` |
| Moderasi toko + assign assistant | Selesai | `StoreModerationController` |
| Moderasi produk (CRUD, archive, restore) | Selesai | `ProductModerationController` |
| Konten toko & rekomendasi produk | Selesai | `StoreContentController`, `ProductRecommendationController` |
| Flash sale | Selesai | `SaleEventController` |
| Broadcast notifikasi | Selesai | `NotificationBroadcastController` |
| Order & payment lookup | Selesai | `OrderLookupController` |
| Refund cases (termasuk request dari mobile) | Selesai | `RefundCaseController` |
| System feedback | Selesai | `SystemFeedbackController` |
| Training & peserta | Selesai | `TrainingController` |
| Donasi | Selesai | `DonationController` |
| Laporan UMK, keuangan, stok rendah | Selesai | `ReportController` |
| Audit log | Selesai | `AuditLogController` |

### 5.5 Integrasi & Infrastruktur

| Area | Status | Catatan |
| --- | --- | --- |
| Midtrans checkout + webhook + polling | Selesai | Sandbox; verifikasi signature, idempotent |
| Biteship area, tarif, booking, tracking | Selesai | Ada fallback mock untuk development |
| FCM push notification | Selesai | `send-push`, `user_fcm_tokens`, admin broadcast |
| Deployment admin ke Railway | Ada panduan | `Railway Deployment Guide.md` |
| Pembayaran payout seller otomatis | Belum | Arah: semi-manual di admin |
| Testing & QA otomatis menyeluruh | Sebagian | Pest tersedia di admin; verifikasi Flutter masih manual/analyze |

---

## 6. Keputusan Terkunci & Larangan

Keputusan yang sudah final:

* Single-store checkout untuk MVP.
* Supabase sebagai backend utama; Laravel hanya admin.
* Settlement pembayaran berbasis webhook; inventory dipotong setelah settlement.
* Snapshot transaksi immutable (`order_items`, alamat pengiriman).
* Desain RLS-first dan migration-first.
* delegated assistant model untuk toko non-teknologi.
* Payout seller semi-manual (bukan otomatis di MVP).
* Flutter tidak dipercaya untuk lifecycle transaksi.
* Hindari microservices prematur dan arsitektur realtime-first.

Jangan lakukan:

* Ganti Supabase atau pindahkan admin ke Flutter.
* Checkout/order mutation langsung dari client tanpa validasi server.
* Potong stok sebelum settlement atau memproses settlement tanpa idempotency/signature.
* Taruh service role key / server key di client atau repo.
* Reset state user hanya di tombol login/logout; reset harus terpusat dan provider user-scoped `autoDispose`.
* Edit migration lama untuk perubahan schema baru.
* Menganggap dokumen lama sebagai status terkini.

---

## 7. Risiko & Technical Debt

* Oversell saat concurrency tinggi: stok divalidasi saat checkout, dipotong saat settlement (reservasi stok sudah ada via RPC, tetap perlu diuji beban).
* Konsistensi status order/payment antara webhook Midtrans, Biteship webhook, dan aksi manual seller/buyer butuh pengujian regresi.
* RLS dan RPC sangat banyak; perubahan policy wajib diuji terhadap semua peran (buyer, seller, assistant, ekspedisi, ojek, admin, service role).
* Trigger alamat development default masih ada; pastikan tidak bocor ke flow produksi.
* Stale state antar akun di Flutter pernah terjadi; provider baru yang user-scoped wajib ikut pola `autoDispose` + invalidasi terpusat.
* Perbedaan perilaku debug vs release perlu dicek saat ubah auth/state.
* Cakupan test otomatis masih terbatas; banyak verifikasi manual.
* Beberapa fitur eksternal (Midtrans, Biteship, FCM) punya fallback mock; pastikan konfigurasi produksi memakai kredensial asli dan webhook URL benar.

---

## 8. Dokumen Lama & Statusnya

Dokumen berikut tetap disimpan sebagai arsip/log historis, tetapi bisa usang dan saling bertentangan. Jangan pakai sebagai acuan status.

| Dokumen | Isi | Catatan |
| --- | --- | --- |
| `AI Handoff.md` | Briefing agent lama | Sebagian status sudah tertinggal (mis. fitur yang dulu "pending"). |
| `Development Progress.md` | Progress tracker lama | Tabel status tidak sinkron dengan implementasi terbaru. |
| `Admin Development Progress.md` | Progress admin lama | Status admin sudah jauh berkembang. |
| `.agents/agent.md` | Panduan agent lama | Menyebut stack/versi dan status deferred yang tidak akurat (mis. Laravel 11/12, fitur yang sebenarnya sudah ada). |
| `Excel Completed Feature Mapping.md` | Mapping requirement Excel | Referensi requirement; status detail pakai section 5 dokumen ini. |
| `Admin Panel Guide.md` | Panduan penggunaan admin | Panduan operasional, bukan status. |
| `Flutter User Guide.md` | Panduan pengguna Flutter | Panduan operasional. |
| `Railway Deployment Guide.md` | Panduan deploy admin | Panduan operasional. |
| `Monthly Report - Biteship Integration.md` | Laporan integrasi Biteship | Historis. |

Konflik lama yang sudah diputuskan mengikuti kode:

* Laravel admin memakai `^13.17` (bukan 11/12).
* Donasi, training, GPS, chat, VoIP, portal ekspedisi/ojek, dan flash sale sudah terimplementasi (bukan deferred).
* Laravel admin sudah berjalan dan mencakup RBAC, refund case, training, donasi, laporan, audit log.

---

## 9. Referensi Cepat

* Aturan kerja agent + command verifikasi: `AGENTS.md`
* Schema & perubahan DB: `supabase/migrations/`
* Edge Functions: `supabase/functions/`
* Routing Flutter: `mobile/lib/core/router/app_router.dart`
* Fitur Flutter: `mobile/lib/features/`
* Route & controller admin: `admin/routes/web.php`, `admin/app/Http/Controllers/Admin/`
* Requirement Excel asli: `.agents/files/Copy of Analisa E-Commerce UMK.xlsx`
