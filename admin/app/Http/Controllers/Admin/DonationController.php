<?php

namespace App\Http\Controllers\Admin;

use App\Http\Controllers\Controller;
use App\Models\Donation;
use App\Models\DonationDisbursement;
use App\Models\Store;
use App\Services\AdminAuditLogger;
use App\Services\SupabaseStorageService;
use Illuminate\Http\RedirectResponse;
use Illuminate\Http\Request;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Log;
use Illuminate\Support\Str;
use Illuminate\Validation\ValidationException;
use Inertia\Inertia;
use Inertia\Response;
use RuntimeException;
use Throwable;

class DonationController extends Controller
{
    public function index(Request $request): Response
    {
        $status = $request->query('status');
        $storeId = $request->query('store_id');

        $query = Donation::query()
            ->with(['store:id,name', 'user:id,full_name,phone'])
            ->orderByDesc('created_at');

        if ($status) {
            $query->where('status', $status);
        }

        if ($storeId) {
            $query->where('store_id', $storeId);
        }

        $donations = $query->paginate(20)->withQueryString();

        $stores = Store::query()
            ->select('id', 'name')
            ->orderBy('name')
            ->get();

        $totalCollected = round((float) Donation::whereIn('status', ['paid', 'distributed'])->sum('amount'), 2);
        $totalDistributed = round((float) DonationDisbursement::query()->sum('amount'), 2);

        $metrics = [
            'total_collected' => $totalCollected,
            'total_distributed' => $totalDistributed,
            'total_pending' => max(0.0, round($totalCollected - $totalDistributed, 2)),
            'distributed_count' => DonationDisbursement::query()->count(),
            'total_donors' => Donation::whereIn('status', ['paid', 'distributed'])->count(),
            'total_stores_supported' => Donation::whereIn('status', ['paid', 'distributed'])->distinct('store_id')->count('store_id'),
        ];

        $storeSummaries = $this->buildStoreSummaries(is_string($storeId) && $storeId !== '' ? $storeId : null);

        return Inertia::render('admin/donations/index', [
            'donations' => $donations,
            'stores' => $stores,
            'metrics' => $metrics,
            'storeSummaries' => $storeSummaries,
            'filters' => [
                'status' => $status,
                'store_id' => $storeId,
            ],
        ]);
    }

    /**
     * @return array<int, array<string, mixed>>
     */
    private function buildStoreSummaries(?string $storeId): array
    {
        $donationAggQuery = Donation::query()
            ->selectRaw('store_id, SUM(amount) as total_in, COUNT(*) as donor_count')
            ->whereIn('status', ['paid', 'distributed'])
            ->groupBy('store_id');

        $allDonationStoreIdsQuery = Donation::query()->distinct();

        $disbursementsQuery = DonationDisbursement::query()
            ->select([
                'id',
                'store_id',
                'disbursed_at',
                'amount',
                'note',
                'proof_photo_url',
                'created_by_admin_email',
                'created_at',
            ])
            ->orderByDesc('disbursed_at')
            ->orderByDesc('created_at');

        if ($storeId !== null) {
            $donationAggQuery->where('store_id', $storeId);
            $allDonationStoreIdsQuery->where('store_id', $storeId);
            $disbursementsQuery->where('store_id', $storeId);
        }

        $donationAggs = $donationAggQuery->get()->keyBy('store_id');
        $donationStoreIds = $allDonationStoreIdsQuery->pluck('store_id');
        $disbursementsByStore = $disbursementsQuery->get()->groupBy('store_id');

        $storeIds = $donationStoreIds
            ->merge($disbursementsByStore->keys())
            ->filter()
            ->unique()
            ->values();

        if ($storeIds->isEmpty()) {
            return [];
        }

        $storeMap = Store::query()
            ->select('id', 'name', 'status')
            ->whereIn('id', $storeIds)
            ->get()
            ->keyBy('id');

        return $storeIds
            ->map(function (string $id) use ($storeMap, $donationAggs, $disbursementsByStore): array {
                $store = $storeMap->get($id);
                $agg = $donationAggs->get($id);
                $disbursements = $disbursementsByStore->get($id, collect());

                $totalIn = round((float) ($agg->total_in ?? 0), 2);
                $totalOut = round((float) $disbursements->sum(fn (DonationDisbursement $item) => (float) $item->amount), 2);
                $remainingBalance = max(0.0, round($totalIn - $totalOut, 2));

                return [
                    'store_id' => $id,
                    'store_name' => $store?->name ?? '-',
                    'store_status' => $store?->status ?? 'unknown',
                    'total_in' => $totalIn,
                    'total_out' => $totalOut,
                    'remaining_balance' => $remainingBalance,
                    'donor_count' => (int) ($agg->donor_count ?? 0),
                    'disbursements' => $disbursements->map(fn (DonationDisbursement $item): array => [
                        'id' => $item->id,
                        'store_id' => $item->store_id,
                        'disbursed_at' => $item->disbursed_at?->format('Y-m-d'),
                        'amount' => (float) $item->amount,
                        'note' => $item->note,
                        'proof_photo_url' => $item->proof_photo_url,
                        'created_by_admin_email' => $item->created_by_admin_email,
                        'created_at' => $item->created_at?->toIso8601String(),
                    ])->values()->all(),
                ];
            })
            ->sort(function (array $a, array $b): int {
                $balanceCmp = $b['remaining_balance'] <=> $a['remaining_balance'];
                if ($balanceCmp !== 0) {
                    return $balanceCmp;
                }

                return strcmp((string) $a['store_name'], (string) $b['store_name']);
            })
            ->values()
            ->all();
    }

    public function storeDisbursement(
        Request $request,
        string $store,
        SupabaseStorageService $storage,
        AdminAuditLogger $auditLogger,
    ): RedirectResponse {
        $validated = $request->validate([
            'disbursed_at' => ['required', 'date'],
            'amount' => ['required', 'numeric', 'gt:0'],
            'note' => ['required', 'string', 'max:1000'],
            'proof_photo' => ['required', 'image', 'mimes:jpg,jpeg,png,webp', 'max:5120'],
        ]);

        $requestedAmount = round((float) $validated['amount'], 2);

        try {
            [$storeModel, $disbursement] = DB::connection('marketplace')->transaction(
                function () use ($request, $store, $validated, $requestedAmount, $storage): array {
                    $storeModel = Store::query()
                        ->whereKey($store)
                        ->lockForUpdate()
                        ->firstOrFail();

                    $totalIn = round((float) Donation::query()
                        ->where('store_id', $storeModel->id)
                        ->whereIn('status', ['paid', 'distributed'])
                        ->sum('amount'), 2);

                    $totalOut = round((float) DonationDisbursement::query()
                        ->where('store_id', $storeModel->id)
                        ->sum('amount'), 2);

                    $remainingBalance = max(0.0, round($totalIn - $totalOut, 2));

                    if ($requestedAmount > $remainingBalance) {
                        throw ValidationException::withMessages([
                            'amount' => 'Besaran penyaluran melebihi sisa dana donasi (Rp '.number_format($remainingBalance, 0, ',', '.').').',
                        ]);
                    }

                    $proofPhotoUrl = $storage->compressAndUploadImage(
                        $request->file('proof_photo'),
                        "stores/{$storeModel->id}",
                    );

                    try {
                        $disbursement = DonationDisbursement::query()->create([
                            'id' => (string) Str::uuid(),
                            'store_id' => $storeModel->id,
                            'disbursed_at' => $validated['disbursed_at'],
                            'amount' => $requestedAmount,
                            'note' => trim($validated['note']),
                            'proof_photo_url' => $proofPhotoUrl,
                            'created_by_admin_email' => $request->user()?->email,
                        ]);
                    } catch (Throwable $e) {
                        $storage->deleteByPublicUrl($proofPhotoUrl);
                        throw $e;
                    }

                    return [$storeModel, $disbursement];
                },
            );
        } catch (RuntimeException $e) {
            Log::error('Donation disbursement proof upload failed', [
                'store_id' => $store,
                'error' => $e->getMessage(),
            ]);

            throw ValidationException::withMessages([
                'proof_photo' => 'Gagal mengunggah foto bukti penyaluran. Silakan coba lagi.',
            ]);
        }

        $auditLogger->log(
            $request,
            'donation.disbursement.create',
            'store',
            $storeModel->id,
            "Menyalurkan dana donasi ke toko {$storeModel->name} sebesar {$requestedAmount}",
            [
                'disbursement_id' => $disbursement->id,
                'disbursed_at' => $validated['disbursed_at'],
                'amount' => $requestedAmount,
                'note' => $disbursement->note,
                'proof_photo_url' => $disbursement->proof_photo_url,
            ],
        );

        return back()->with('success', 'Penyaluran dana donasi berhasil dicatat.');
    }

    public function update(Request $request, Donation $donation, AdminAuditLogger $auditLogger): RedirectResponse
    {
        $validated = $request->validate([
            'status' => 'required|in:paid,distributed,cancelled',
            'note' => 'nullable|string|max:500',
            'distributed_at' => 'nullable|date',
            'distributed_amount' => ['nullable', 'numeric', 'gt:0', 'max:'.$donation->amount],
        ]);

        $isDistributed = $validated['status'] === 'distributed';

        if ($isDistributed && !in_array($donation->status, ['paid', 'distributed'], true)) {
            throw ValidationException::withMessages([
                'status' => 'Hanya donasi yang sudah dibayar (lunas) yang dapat disalurkan.',
            ]);
        }

        // Distribution date/amount only apply to distributed donations; default to now / full amount.
        $validated['distributed_at'] = $isDistributed ? ($validated['distributed_at'] ?? now()) : null;
        $validated['distributed_amount'] = $isDistributed ? ($validated['distributed_amount'] ?? $donation->amount) : null;
        if ($validated['status'] === 'paid') {
            $validated['paid_at'] = $donation->paid_at ?? now();
        }

        $oldStatus = $donation->status;
        $donation->update($validated);

        $auditLogger->log(
            $request,
            'donations.update_status',
            'donation',
            $donation->id,
            "Mengubah status donasi dari {$oldStatus} ke {$donation->status}",
            [
                'old_status' => $oldStatus,
                'new_status' => $donation->status,
                'amount' => $donation->amount,
                'distributed_amount' => $donation->distributed_amount,
            ]
        );

        return back()->with('success', 'Status donasi berhasil diperbarui.');
    }

    public function destroy(Request $request, Donation $donation, AdminAuditLogger $auditLogger): RedirectResponse
    {
        if (in_array($donation->status, ['paid', 'distributed'], true)) {
            throw ValidationException::withMessages([
                'donation' => 'Donasi yang sudah lunas atau disalurkan tidak dapat dihapus.',
            ]);
        }

        $id = $donation->id;
        $amount = $donation->amount;
        $donation->delete();

        $auditLogger->log(
            $request,
            'donations.delete',
            'donation',
            $id,
            "Menghapus catatan donasi sebesar {$amount}",
            ['amount' => $amount]
        );

        return back()->with('success', 'Catatan donasi berhasil dihapus.');
    }
}
