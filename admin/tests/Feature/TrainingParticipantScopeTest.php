<?php

use App\Models\Training;
use App\Models\TrainingParticipant;
use App\Models\User;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;
use Illuminate\Support\Str;

function setupTrainingMarketplaceTables(): void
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

    $schema->create('trainings', function (Blueprint $table): void {
        $table->uuid('id')->primary();
        $table->string('title');
        $table->text('description')->nullable();
        $table->string('instructor');
        $table->timestamp('schedule_at');
        $table->string('location_or_url');
        $table->integer('max_participants')->default(30);
        $table->string('status')->default('upcoming');
        $table->text('report_summary')->nullable();
        $table->text('documentation_urls')->nullable();
        $table->string('material_url')->nullable();
        $table->timestamps();
    });

    $schema->create('training_participants', function (Blueprint $table): void {
        $table->uuid('id')->primary();
        $table->uuid('training_id');
        $table->uuid('store_id')->nullable();
        $table->uuid('user_id')->nullable();
        $table->string('status')->default('registered');
        $table->text('notes')->nullable();
        $table->timestamp('registered_at')->nullable();
        $table->timestamps();
    });
}

test('removeParticipant returns 404 without deleting participant when training and participant do not match', function () {
    setupTrainingMarketplaceTables();
    $admin = User::factory()->create();

    $trainingA = Training::create([
        'title' => 'Pelatihan A',
        'instructor' => 'Instruktur A',
        'schedule_at' => now()->addDay(),
        'location_or_url' => 'Zoom A',
        'max_participants' => 20,
        'status' => 'upcoming',
    ]);

    $trainingB = Training::create([
        'title' => 'Pelatihan B',
        'instructor' => 'Instruktur B',
        'schedule_at' => now()->addDays(2),
        'location_or_url' => 'Zoom B',
        'max_participants' => 20,
        'status' => 'upcoming',
    ]);

    $participant = TrainingParticipant::create([
        'training_id' => $trainingB->id,
        'store_id' => (string) Str::uuid(),
        'user_id' => (string) Str::uuid(),
        'status' => 'registered',
        'registered_at' => now(),
    ]);

    $response = $this->actingAs($admin)->delete(
        route('admin.trainings.participants.remove', [
            'training' => $trainingA->id,
            'participant' => $participant->id,
        ])
    );

    $response->assertNotFound();
    expect(TrainingParticipant::find($participant->id))->not->toBeNull();
});
