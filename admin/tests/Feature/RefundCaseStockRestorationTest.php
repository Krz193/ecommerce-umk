<?php

use App\Models\AdminRefundCase;
use App\Models\User;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;
use Illuminate\Support\Str;

function setupMarketplaceSqliteTables(): void
{
    config([
        'database.connections.marketplace' => [
            'driver' => 'sqlite',
            'database' => ':memory:',
            'prefix' => '',
        ],
    ]);
    DB::purge('marketplace');

    $schema = Schema::connection('marketplace');

    $schema->create('products', function (Blueprint $table): void {
        $table->uuid('id')->primary();
        $table->integer('stock')->default(0);
        $table->timestamps();
    });

    $schema->create('orders', function (Blueprint $table): void {
        $table->uuid('id')->primary();
        $table->string('status')->default('paid');
        $table->string('payment_status')->default('paid');
        $table->boolean('stock_reserved')->default(true);
        $table->timestamp('cancelled_at')->nullable();
        $table->timestamps();
    });

    $schema->create('order_items', function (Blueprint $table): void {
        $table->uuid('id')->primary();
        $table->uuid('order_id');
        $table->uuid('product_id')->nullable();
        $table->integer('quantity');
    });

    $schema->create('payments', function (Blueprint $table): void {
        $table->uuid('id')->primary();
        $table->uuid('order_id');
        $table->string('status')->default('paid');
    });

    $schema->create('refunds', function (Blueprint $table): void {
        $table->uuid('id')->primary();
        $table->uuid('order_id');
        $table->string('status')->default('requested');
        $table->text('admin_notes')->nullable();
        $table->timestamp('resolved_at')->nullable();
    });
}

test('resolving refund with restore_stock true clears stock_reserved and restores stock once', function () {
    setupMarketplaceSqliteTables();
    $admin = User::factory()->create();
    $db = DB::connection('marketplace');

    $productId = (string) Str::uuid();
    $orderId = (string) Str::uuid();
    $refundId = (string) Str::uuid();

    $db->table('products')->insert([
        'id' => $productId,
        'stock' => 5,
        'created_at' => now(),
        'updated_at' => now(),
    ]);
    $db->table('orders')->insert([
        'id' => $orderId,
        'status' => 'paid',
        'payment_status' => 'paid',
        'stock_reserved' => true,
        'created_at' => now(),
        'updated_at' => now(),
    ]);
    $db->table('order_items')->insert([
        'id' => (string) Str::uuid(),
        'order_id' => $orderId,
        'product_id' => $productId,
        'quantity' => 3,
    ]);
    $db->table('payments')->insert([
        'id' => (string) Str::uuid(),
        'order_id' => $orderId,
        'status' => 'paid',
    ]);
    $db->table('refunds')->insert([
        'id' => $refundId,
        'order_id' => $orderId,
        'status' => 'requested',
    ]);

    $response = $this->actingAs($admin)->patch("/refund-cases/marketplace:{$refundId}", [
        'status' => 'resolved',
        'reason' => 'Approved buyer refund with stock restoration',
        'restore_stock' => true,
    ]);

    $response->assertRedirect();

    $order = $db->table('orders')->where('id', $orderId)->first();
    expect($order->status)->toBe('cancelled')
        ->and($order->payment_status)->toBe('refunded')
        ->and((bool) $order->stock_reserved)->toBeFalse();

    expect($db->table('payments')->where('order_id', $orderId)->value('status'))->toBe('refunded');
    expect((int) $db->table('products')->where('id', $productId)->value('stock'))->toBe(8);
});

test('resolving refund with restore_stock false clears stock_reserved and does not increment stock', function () {
    setupMarketplaceSqliteTables();
    $admin = User::factory()->create();
    $db = DB::connection('marketplace');

    $productId = (string) Str::uuid();
    $orderId = (string) Str::uuid();
    $refundId = (string) Str::uuid();

    $db->table('products')->insert([
        'id' => $productId,
        'stock' => 5,
        'created_at' => now(),
        'updated_at' => now(),
    ]);
    $db->table('orders')->insert([
        'id' => $orderId,
        'status' => 'paid',
        'payment_status' => 'paid',
        'stock_reserved' => true,
        'created_at' => now(),
        'updated_at' => now(),
    ]);
    $db->table('order_items')->insert([
        'id' => (string) Str::uuid(),
        'order_id' => $orderId,
        'product_id' => $productId,
        'quantity' => 3,
    ]);
    $db->table('payments')->insert([
        'id' => (string) Str::uuid(),
        'order_id' => $orderId,
        'status' => 'paid',
    ]);
    $db->table('refunds')->insert([
        'id' => $refundId,
        'order_id' => $orderId,
        'status' => 'requested',
    ]);

    $response = $this->actingAs($admin)->patch("/refund-cases/marketplace:{$refundId}", [
        'status' => 'resolved',
        'reason' => 'Damaged item refund without restocking',
        'restore_stock' => false,
    ]);

    $response->assertRedirect();

    $order = $db->table('orders')->where('id', $orderId)->first();
    expect($order->status)->toBe('cancelled')
        ->and($order->payment_status)->toBe('refunded')
        ->and((bool) $order->stock_reserved)->toBeFalse();

    expect($db->table('payments')->where('order_id', $orderId)->value('status'))->toBe('refunded');
    expect((int) $db->table('products')->where('id', $productId)->value('stock'))->toBe(5);
});

test('resolving refund for an already cancelled order does not increment stock again', function () {
    setupMarketplaceSqliteTables();
    $admin = User::factory()->create();
    $db = DB::connection('marketplace');

    $productId = (string) Str::uuid();
    $orderId = (string) Str::uuid();

    $db->table('products')->insert([
        'id' => $productId,
        'stock' => 8,
        'created_at' => now(),
        'updated_at' => now(),
    ]);
    $db->table('orders')->insert([
        'id' => $orderId,
        'status' => 'cancelled',
        'payment_status' => 'refunded',
        'stock_reserved' => false,
        'created_at' => now(),
        'updated_at' => now(),
    ]);
    $db->table('order_items')->insert([
        'id' => (string) Str::uuid(),
        'order_id' => $orderId,
        'product_id' => $productId,
        'quantity' => 3,
    ]);

    $case = AdminRefundCase::query()->create([
        'order_id' => $orderId,
        'status' => 'open',
        'reason' => 'Duplicate local refund case',
        'created_by' => $admin->id,
    ]);

    $response = $this->actingAs($admin)->patch("/refund-cases/local:{$case->id}", [
        'status' => 'resolved',
        'reason' => 'Duplicate resolution attempt',
        'restore_stock' => true,
    ]);

    $response->assertRedirect();
    expect((int) $db->table('products')->where('id', $productId)->value('stock'))->toBe(8);
});

test('resolving local refund case rolls back local update when marketplace settlement throws', function () {
    setupMarketplaceSqliteTables();
    $admin = User::factory()->create();
    $db = DB::connection('marketplace');

    $orderId = (string) Str::uuid();

    $db->table('orders')->insert([
        'id' => $orderId,
        'status' => 'paid',
        'payment_status' => 'paid',
        'stock_reserved' => true,
        'created_at' => now(),
        'updated_at' => now(),
    ]);

    $case = AdminRefundCase::query()->create([
        'order_id' => $orderId,
        'status' => 'open',
        'reason' => 'Local refund rollback test',
        'created_by' => $admin->id,
    ]);

    // Drop payments table so applyOrderRefundSettlement fails after updating orders.
    Schema::connection('marketplace')->drop('payments');

    expect(fn () => $this->withoutExceptionHandling()
        ->actingAs($admin)
        ->patch("/refund-cases/local:{$case->id}", [
            'status' => 'resolved',
            'reason' => 'Should roll back both local case and marketplace order',
            'restore_stock' => false,
        ]))->toThrow(\Illuminate\Database\QueryException::class);

    $case->refresh();
    expect($case->status)->toBe('open')
        ->and($case->resolved_by)->toBeNull()
        ->and($case->resolved_at)->toBeNull();

    $order = $db->table('orders')->where('id', $orderId)->first();
    expect($order->status)->toBe('paid')
        ->and($order->payment_status)->toBe('paid')
        ->and((bool) $order->stock_reserved)->toBeTrue();
});

test('resolving local refund case does not commit marketplace settlement when local update fails', function () {
    setupMarketplaceSqliteTables();
    $admin = User::factory()->create();
    $db = DB::connection('marketplace');

    $orderId = (string) Str::uuid();

    $db->table('orders')->insert([
        'id' => $orderId,
        'status' => 'paid',
        'payment_status' => 'paid',
        'stock_reserved' => true,
        'created_at' => now(),
        'updated_at' => now(),
    ]);

    $case = AdminRefundCase::query()->create([
        'order_id' => $orderId,
        'status' => 'open',
        'reason' => 'Local update failure test',
        'created_by' => $admin->id,
    ]);

    AdminRefundCase::updating(function (): void {
        throw new \RuntimeException('Simulated local update failure');
    });

    try {
        expect(fn () => $this->withoutExceptionHandling()
            ->actingAs($admin)
            ->patch("/refund-cases/local:{$case->id}", [
                'status' => 'resolved',
                'reason' => 'Should fail before marketplace settlement runs',
                'restore_stock' => false,
            ]))->toThrow(\RuntimeException::class, 'Simulated local update failure');
    } finally {
        AdminRefundCase::flushEventListeners();
    }

    $case->refresh();
    expect($case->status)->toBe('open');

    $order = $db->table('orders')->where('id', $orderId)->first();
    expect($order->status)->toBe('paid')
        ->and($order->payment_status)->toBe('paid')
        ->and((bool) $order->stock_reserved)->toBeTrue();
});

test('admin routes reject non-uuid ids with 404', function (string $uri) {
    $admin = User::factory()->create();

    $this->actingAs($admin)
        ->get($uri)
        ->assertNotFound();
})->with([
    '/orders/not-a-uuid',
    '/stores/123',
    '/products/abc',
    '/users/invalid-id',
    '/sale-events/not-uuid',
]);
