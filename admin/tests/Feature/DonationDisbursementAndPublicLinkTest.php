<?php

use App\Models\AdminAuditLog;
use App\Models\Donation;
use App\Models\DonationDisbursement;
use App\Models\Store;
use App\Models\User;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Http\Client\Request as ClientRequest;
use Illuminate\Http\UploadedFile;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Http;
use Illuminate\Support\Facades\Schema;
use Illuminate\Support\Str;
use Inertia\Testing\AssertableInertia as Assert;

function setupDonationMarketplaceTables(): void
{
    config([
        'database.connections.marketplace' => [
            'driver' => 'sqlite',
            'database' => ':memory:',
            'prefix' => '',
        ],
        'services.supabase.url' => 'https://example.supabase.co',
        'services.supabase.service_role_key' => 'test-service-role-key',
        'services.supabase.disbursement_bucket' => 'donation-disbursements',
    ]);
    DB::purge('marketplace');

    $schema = Schema::connection('marketplace');

    $schema->create('users', function (Blueprint $table): void {
        $table->uuid('id')->primary();
        $table->string('full_name');
        $table->string('username')->nullable();
        $table->string('phone')->nullable();
        $table->string('role')->default('buyer');
        $table->timestamps();
    });

    $schema->create('stores', function (Blueprint $table): void {
        $table->uuid('id')->primary();
        $table->uuid('owner_id')->nullable();
        $table->string('name');
        $table->string('slug')->nullable();
        $table->text('description')->nullable();
        $table->string('logo_url')->nullable();
        $table->string('city')->nullable();
        $table->string('province')->nullable();
        $table->string('status')->default('active');
        $table->string('phone')->nullable();
        $table->text('address')->nullable();
        $table->timestamps();
    });

    $schema->create('store_contents', function (Blueprint $table): void {
        $table->uuid('id')->primary();
        $table->uuid('store_id');
        $table->string('title');
        $table->boolean('is_active')->default(true);
        $table->timestamps();
    });

    $schema->create('donations', function (Blueprint $table): void {
        $table->uuid('id')->primary();
        $table->uuid('user_id')->nullable();
        $table->uuid('store_id');
        $table->uuid('order_id')->nullable();
        $table->uuid('content_id')->nullable();
        $table->string('donation_number')->nullable();
        $table->decimal('amount', 14, 2);
        $table->string('donor_name');
        $table->string('donor_email')->nullable();
        $table->string('donor_phone')->nullable();
        $table->text('note')->nullable();
        $table->string('status')->default('pending');
        $table->timestamp('paid_at')->nullable();
        $table->timestamp('distributed_at')->nullable();
        $table->decimal('distributed_amount', 14, 2)->nullable();
        $table->timestamps();
    });

    $schema->create('donation_disbursements', function (Blueprint $table): void {
        $table->uuid('id')->primary();
        $table->uuid('store_id');
        $table->date('disbursed_at');
        $table->decimal('amount', 14, 2);
        $table->text('note');
        $table->text('proof_photo_url');
        $table->string('created_by_admin_email')->nullable();
        $table->timestamps();
    });
}

test('donations index computes accurate per-store summaries and ordered disbursements', function () {
    setupDonationMarketplaceTables();
    $admin = User::factory()->create();

    $store = Store::create([
        'name' => 'Warung Berkah',
        'slug' => 'warung-berkah',
        'status' => 'active',
    ]);

    Donation::create([
        'store_id' => $store->id,
        'amount' => 150000,
        'donor_name' => 'Budi',
        'status' => 'paid',
    ]);
    Donation::create([
        'store_id' => $store->id,
        'amount' => 50000,
        'donor_name' => 'Siti',
        'status' => 'distributed',
        'distributed_at' => now(),
        'distributed_amount' => 50000,
    ]);
    Donation::create([
        'store_id' => $store->id,
        'amount' => 999999,
        'donor_name' => 'Belum Bayar',
        'status' => 'pending',
    ]);

    DonationDisbursement::create([
        'id' => (string) Str::uuid(),
        'store_id' => $store->id,
        'disbursed_at' => '2026-12-01',
        'amount' => 40000,
        'note' => 'Tahap 1',
        'proof_photo_url' => 'https://example.supabase.co/storage/v1/object/public/donation-disbursements/1.webp',
        'created_by_admin_email' => 'admin@example.com',
    ]);
    $latestDisbursement = DonationDisbursement::create([
        'id' => (string) Str::uuid(),
        'store_id' => $store->id,
        'disbursed_at' => '2026-12-10',
        'amount' => 35000,
        'note' => 'Tahap 2',
        'proof_photo_url' => 'https://example.supabase.co/storage/v1/object/public/donation-disbursements/2.webp',
        'created_by_admin_email' => 'admin@example.com',
    ]);

    $this->actingAs($admin)
        ->get(route('admin.donations.index'))
        ->assertOk()
        ->assertInertia(fn (Assert $page) => $page
            ->component('admin/donations/index')
            ->where('metrics.total_collected', 200000)
            ->where('metrics.total_distributed', 75000)
            ->where('metrics.total_pending', 125000)
            ->where('metrics.distributed_count', 2)
            ->has('storeSummaries', 1)
            ->where('storeSummaries.0.store_id', $store->id)
            ->where('storeSummaries.0.store_name', 'Warung Berkah')
            ->where('storeSummaries.0.store_status', 'active')
            ->where('storeSummaries.0.total_in', 200000)
            ->where('storeSummaries.0.total_out', 75000)
            ->where('storeSummaries.0.remaining_balance', 125000)
            ->where('storeSummaries.0.donor_count', 2)
            ->has('storeSummaries.0.disbursements', 2)
            ->where('storeSummaries.0.disbursements.0.id', $latestDisbursement->id)
            ->where('storeSummaries.0.disbursements.0.note', 'Tahap 2')
        );
});

test('storeDisbursement rejects amount exceeding remaining balance without uploading', function () {
    setupDonationMarketplaceTables();
    Http::fake();
    $admin = User::factory()->create();

    $store = Store::create([
        'name' => 'Toko Kopi Nusantara',
        'slug' => 'toko-kopi-nusantara',
        'status' => 'active',
    ]);

    Donation::create([
        'store_id' => $store->id,
        'amount' => 100000,
        'donor_name' => 'Donatur A',
        'status' => 'paid',
    ]);

    DonationDisbursement::create([
        'id' => (string) Str::uuid(),
        'store_id' => $store->id,
        'disbursed_at' => '2026-12-05',
        'amount' => 60000,
        'note' => 'Sudah disalurkan',
        'proof_photo_url' => 'https://example.supabase.co/storage/v1/object/public/donation-disbursements/prev.webp',
        'created_by_admin_email' => $admin->email,
    ]);

    $response = $this->actingAs($admin)->post(
        route('admin.donations.disbursements.store', ['store' => $store->id]),
        [
            'disbursed_at' => '2026-12-21',
            'amount' => 50000,
            'note' => 'Melebihi sisa saldo 40rb',
            'proof_photo' => UploadedFile::fake()->image('bukti.png', 1800, 1200),
        ]
    );

    $response->assertSessionHasErrors('amount');
    Http::assertNothingSent();
    expect(DonationDisbursement::count())->toBe(1);
});

test('storeDisbursement uploads proof photo, inserts disbursement, and logs audit entry', function () {
    setupDonationMarketplaceTables();
    Http::fake([
        'https://example.supabase.co/storage/v1/object/*' => Http::response(['Key' => 'ok'], 200),
    ]);
    $admin = User::factory()->create(['email' => 'ops-admin@example.com']);

    $store = Store::create([
        'name' => 'Kriya Batik Lestari',
        'slug' => 'kriya-batik-lestari',
        'status' => 'active',
    ]);

    Donation::create([
        'store_id' => $store->id,
        'amount' => 250000,
        'donor_name' => 'Donatur B',
        'status' => 'paid',
    ]);

    $response = $this->actingAs($admin)->post(
        route('admin.donations.disbursements.store', ['store' => $store->id]),
        [
            'disbursed_at' => '2026-12-21',
            'amount' => 150000,
            'note' => 'Transfer bantuan modal produksi',
            'proof_photo' => UploadedFile::fake()->image('bukti-transfer.jpg', 2000, 1200),
        ]
    );

    $response->assertRedirect();
    $response->assertSessionHas('success');

    Http::assertSent(function (ClientRequest $request) use ($store): bool {
        return $request->method() === 'POST'
            && str_starts_with(
                $request->url(),
                "https://example.supabase.co/storage/v1/object/donation-disbursements/stores/{$store->id}/"
            )
            && $request->hasHeader('Authorization', 'Bearer test-service-role-key')
            && $request->hasHeader('apikey', 'test-service-role-key')
            && $request->hasHeader('x-upsert', 'false');
    });

    $record = DonationDisbursement::first();
    expect($record)->not->toBeNull();
    expect($record->store_id)->toBe($store->id);
    expect((float) $record->amount)->toBe(150000.0);
    expect($record->note)->toBe('Transfer bantuan modal produksi');
    expect($record->created_by_admin_email)->toBe('ops-admin@example.com');
    expect($record->proof_photo_url)->toStartWith(
        "https://example.supabase.co/storage/v1/object/public/donation-disbursements/stores/{$store->id}/"
    );

    $audit = AdminAuditLog::where('action', 'donation.disbursement.create')->first();
    expect($audit)->not->toBeNull();
    expect($audit->target_id)->toBe($store->id);
});

test('public donate landing page renders store details and deep links without auth', function () {
    setupDonationMarketplaceTables();

    $ownerId = (string) Str::uuid();
    $storeId = (string) Str::uuid();
    $contentId = (string) Str::uuid();

    DB::connection('marketplace')->table('stores')->insert([
        'id' => $storeId,
        'owner_id' => $ownerId,
        'name' => 'Sambal Rumahan Ibu Ani',
        'slug' => 'sambal-rumahan-ibu-ani',
        'description' => 'Produk UMKM lokal tanpa bahan pengawet.',
        'logo_url' => 'https://example.com/logo.png',
        'city' => 'Bandung',
        'province' => 'Jawa Barat',
        'status' => 'active',
        'phone' => '081299998888',
        'address' => 'Jl. Rahasia No. 1',
    ]);

    DB::connection('marketplace')->table('store_contents')->insert([
        'id' => $contentId,
        'store_id' => $storeId,
        'title' => 'Kisah Perjalanan Dapur Ibu Ani',
        'is_active' => true,
    ]);

    $response = $this->get("/donate?storeId={$storeId}&contentId={$contentId}");

    $response->assertOk();
    $response->assertSee('Sambal Rumahan Ibu Ani');
    $response->assertSee('Produk UMKM lokal tanpa bahan pengawet.');
    $response->assertSee('Bandung, Jawa Barat');
    $response->assertSee('Kisah Perjalanan Dapur Ibu Ani');
    $response->assertSee('Buka di Aplikasi UMK');
    $expectedFallbackUrl = url('/donate').'?'.http_build_query([
        'storeId' => $storeId,
        'contentId' => $contentId,
        'fallback' => '1',
    ]);
    $expectedIntentUrl = "intent://donations/pay?storeId={$storeId}&contentId={$contentId}#Intent;scheme=umk;package=com.ecommerceumk.app;S.browser_fallback_url=".rawurlencode($expectedFallbackUrl).';end';

    $response->assertSee("umk://donations/pay?storeId={$storeId}&amp;contentId={$contentId}", false);
    $response->assertSee(e($expectedIntentUrl), false);
    $response->assertSee('setTimeout', false);
    $response->assertDontSee('Aplikasi UMK belum terpasang di perangkat ini.');
    $response->assertDontSee('081299998888');
    $response->assertDontSee('Jl. Rahasia No. 1');
    $response->assertDontSee($ownerId);
});

test('public donate fallback query shows banner and skips auto-redirect', function () {
    setupDonationMarketplaceTables();

    $storeId = (string) Str::uuid();

    $response = $this->get("/donate?storeId={$storeId}&fallback=1");

    $response->assertOk();
    $response->assertSee('Aplikasi UMK belum terpasang di perangkat ini.');
    $response->assertSee('var isFallback = true;', false);
    $response->assertSee('if (!isFallback)', false);
});

test('assetlinks endpoint returns empty list when fingerprints unset and valid JSON when configured', function () {
    config([
        'services.android_app.package' => 'com.ecommerceumk.app',
        'services.android_app.sha256_fingerprints' => [],
    ]);

    $this->get('/.well-known/assetlinks.json')
        ->assertOk()
        ->assertExactJson([]);

    config([
        'services.android_app.sha256_fingerprints' => [
            'AA:BB:CC:DD:EE:FF',
        ],
    ]);

    $this->get('/.well-known/assetlinks.json')
        ->assertOk()
        ->assertExactJson([
            [
                'relation' => ['delegate_permission/common.handle_all_urls'],
                'target' => [
                    'namespace' => 'android_app',
                    'package_name' => 'com.ecommerceumk.app',
                    'sha256_cert_fingerprints' => ['AA:BB:CC:DD:EE:FF'],
                ],
            ],
        ]);
});

test('public donate landing page handles missing and invalid uuid params gracefully', function () {
    setupDonationMarketplaceTables();

    $this->get('/donate?storeId=not-a-uuid&contentId=also-invalid')
        ->assertOk()
        ->assertSee('Buka di Aplikasi UMK')
        ->assertSee('umk://donations/pay');
});
