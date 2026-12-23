<?php

namespace App\Models;

use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\Relations\BelongsTo;

class DonationDisbursement extends Model
{
    protected $connection = 'marketplace';

    protected $table = 'donation_disbursements';

    public $incrementing = false;

    protected $keyType = 'string';

    protected $fillable = [
        'id',
        'store_id',
        'disbursed_at',
        'amount',
        'note',
        'proof_photo_url',
        'created_by_admin_email',
    ];

    protected $casts = [
        'disbursed_at' => 'date',
        'amount' => 'decimal:2',
    ];

    public function store(): BelongsTo
    {
        return $this->belongsTo(Store::class, 'store_id');
    }
}
