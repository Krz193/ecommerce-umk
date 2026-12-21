# AGENTS.md — Panduan Kerja AI Agent

Acuan operasional agent untuk repo `ecommerce-umk` (Marketplace UMK).
Konteks produk, arsitektur, flow, dan status fitur ada di `docs/PROJECT_CONTEXT.md`.
Dokumen ini hanya memuat aturan kerja, peta repo, dan command verifikasi.

## 1. Urutan Baca

1. `AGENTS.md` (file ini)
2. Section relevan di `docs/PROJECT_CONTEXT.md` — jangan baca seluruh file bila tugas sempit
3. Kode / migration yang terkait langsung

`docs/PROJECT_CONTEXT.md` adalah acuan manusia sekaligus satu-satunya sumber status fitur.
Schema source of truth = `supabase/migrations/`. Perilaku source of truth = kode.

## 2. Peta Repo

| Path | Isi |
| --- | --- |
| `mobile/` | App Flutter (buyer, seller, assistant, logistics). Feature-based di `lib/features/`, core di `lib/core/`. |
| `admin/` | Laravel admin (Inertia + React + TypeScript). Controller di `app/Http/Controllers/Admin/`, route di `routes/web.php`. |
| `supabase/migrations/` | Semua perubahan schema, RLS, grant, RPC, trigger. Wajib lewat sini. |
| `supabase/functions/` | Edge Functions Deno: `checkout`, `payment-webhook`, `check-payment-status`, `biteship-*`, `shipping-rates`, `update-order-status`, `donation-checkout`, `send-push`, `delete-account`, `_shared`. |
| `docs/PROJECT_CONTEXT.md` | Konteks project lengkap (Bahasa Indonesia). |
| `.agents/` | Panduan lama, file referensi Excel, skill caveman. |

## 3. Aturan Wajib

### Gaya Respons
- Aktifkan skill `caveman` untuk respons chat: terse, substansi teknis utuh, tanpa fluff.
- Bahasa mengikuti bahasa user; kompres gaya, bukan bahasa.
- File yang ditulis ke repo (kode, docs, komentar, commit) pakai prose normal, bukan caveman.

### Kebersihan Kerja
- Jangan buat file scratch/temp di root, `mobile/`, `admin/`, atau `supabase/`.
- Scratch hanya di `.agents/scratch/`, wajib dihapus setelah selesai.
- Perubahan surgical: jangan refactor, rename, atau reformat kode/komentar yang tidak terkait tugas.
- Jangan hapus komentar atau logic existing yang tidak diminta.

### Backend & Data
- Semua perubahan schema/RLS/RPC wajib lewat file migration baru di `supabase/migrations/`. Jangan edit migration lama.
- RLS wajib aktif. Query data user harus di-scope ke pemilik/tenant (mis. `user_id = auth.uid()`, owner store, atau assistant yang di-assign).
- Total, harga, diskon, voucher, ongkir, status pembayaran/order = server-authoritative. Jangan percaya nilai dari client.
- Mutasi stok hanya lewat RPC (`record_stock_in`, `record_stock_adjustment`, `reserve_order_stock`, dll), bukan update langsung dari client.
- Webhook wajib verifikasi signature dan idempotent (Midtrans `payment-webhook`, Biteship `biteship-webhook`).
- Multi-table mutation kritis dibungkus transaksi/RPC.
- Jangan hardcode secret; pakai `.env`. Jangan tampilkan service role key / server key di client, log, atau respons.

### Flutter
- Riverpod untuk state, GoRouter untuk routing.
- Provider yang user-scoped wajib `autoDispose` dan di-invalidate saat auth state berubah (sentral di level app, bukan di tombol login/logout).
- Jangan pindahkan logic transaksi (checkout, settlement, stok) ke client.
- Checkout dan perubahan status order/payment lewat Edge Function / RPC.

### Laravel Admin
- Admin saja. Jangan gabungkan fitur admin ke Flutter.
- Route admin wajib di middleware `auth` + `admin`.
- Koneksi `marketplace` ke Supabase Postgres; koneksi lokal untuk session/audit admin. Jangan expose kredensial DB ke frontend.
- Hindari `prompt()` browser; pakai dialog komponen yang ada.

### Dokumen
- Kalau menambah/mengubah fitur, tabel, RPC, edge function, atau keputusan arsitektur: update section terkait di `docs/PROJECT_CONTEXT.md`.
- Satu fakta satu tempat. Jangan duplikasi isi `docs/PROJECT_CONTEXT.md` ke `AGENTS.md`.
- Dokumen lama (`AI Handoff.md`, `Development Progress.md`, `Admin Development Progress.md`, `.agents/agent.md`, dll) bersifat historis. Jangan jadikan acuan status.

## 4. Command Verifikasi

Jalankan yang relevan setelah edit.

| Area | Command | Working dir |
| --- | --- | --- |
| Flutter | `flutter analyze` | `mobile/` |
| Admin TypeScript | `npm run types:check` | `admin/` |
| Admin PHP lint | `php -l app/Http/Controllers/Admin/<File>.php` | `admin/` |
| Admin route | `php artisan route:list` | `admin/` |
| Admin lint/format | `npm run lint:check`, `npm run format:check`, `composer lint:check` | `admin/` |
| Admin test | `php artisan test` (Pest) | `admin/` |

Edge Functions Deno: tidak ada script check khusus di root; gunakan `deno check <file>` bila Deno tersedia.

## 5. Aturan Engineering Global (selaras ~/.gemini/AGENTS.md)

Aturan berikut melengkapi aturan repo di atas dan mengikuti standar global agent.

### Engineering Discipline
- Nyatakan asumsi secara eksplisit; jangan menebak diam-diam saat requirement ambigu.
- KISS: tulis kode minimum yang menyelesaikan tugas; tanpa fitur spekulatif.
- DRY Rule of Three: ekstrak komponen/logic bersama hanya jika duplikat di 3+ tempat dengan alasan perubahan yang sama.
- YAGNI: jangan tambah abstraksi/factory/pattern untuk satu implementasi.
- Gunakan guard clause/early return agar nesting tetap dangkal.

### Sensitive Data
- Strip field sensitif (`password`, `token`, `secret`, `card_number`) dari log, error report, dan respons API.
- Matikan debug mode, stack trace verbose, dan source map publik di build produksi.

### Query Performance
- Cegah N+1: eager-load relasi secara eksplisit (mis. `with([...])` di Laravel).
- Index kolom foreign key dan kolom yang sering dipakai `WHERE`/`ORDER BY`/`JOIN`.
- Paginate semua endpoint list; jangan `Model::all()`.
- Mutasi multi-table dibungkus transaksi; pakai idempotency key atau unique constraint untuk payment/mutasi kritis.

### Network & Resilience
- Rate-limit endpoint auth, registrasi, reset password, dan endpoint publik yang write-heavy.
- CORS ketat; jangan `Access-Control-Allow-Origin: *` pada route terautentikasi atau berbasis cookie.
- HTTP request keluar wajib timeout eksplisit (5-10 detik) dan retry exponential backoff.
- Offload task lambat (email, webhook, export berat) ke background queue/job.

### Verifikasi & Batas Eksekusi
- Ubah tugas jadi kriteria terverifikasi; untuk bug/input invalid, tulis test gagal dulu lalu perbaiki sampai lulus.
- Selalu jalankan lint, test, atau build yang relevan setelah edit.
- **ASK FIRST** sebelum menambah package pihak ketiga, alter/drop kolom destruktif, atau drop schema.
- **NEVER** overwrite secret, bypass validasi/auth agar test lulus, atau commit merge conflict marker.

## 6. Sebelum Selesai

- Lint/analyze area yang disentuh lulus.
- Scratch sudah dihapus.
- Tidak ada secret baru di kode.
- `docs/PROJECT_CONTEXT.md` ter-update bila ada perubahan schema/fitur/flow.
- Respons chat tetap caveman dan menyebut file yang diubah.
