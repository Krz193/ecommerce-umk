import { Head, router } from '@inertiajs/react';
import { Store, User, ArrowRight } from 'lucide-react';
import { useState } from 'react';
import { ConfirmActionDialog } from '@/components/admin/confirm-action-dialog';
import { Button } from '@/components/ui/button';
import { Card, CardContent, CardHeader, CardTitle } from '@/components/ui/card';
import {
    Dialog,
    DialogContent,
    DialogDescription,
    DialogFooter,
    DialogHeader,
    DialogTitle,
} from '@/components/ui/dialog';
import { formatCurrency, formatDate } from '@/lib/format';

type DonationStatus = 'pending' | 'paid' | 'distributed' | 'expired' | 'failed' | 'cancelled';

type Donation = {
    id: string;
    user_id: string | null;
    store_id: string;
    order_id: string | null;
    content_id?: string | null;
    donation_number?: string | null;
    payment_channel?: string | null;
    va_number?: string | null;
    amount: string;
    donor_name: string;
    donor_email: string | null;
    donor_phone: string | null;
    note: string | null;
    status: DonationStatus;
    expired_at?: string | null;
    paid_at?: string | null;
    distributed_at: string | null;
    distributed_amount: string | null;
    created_at: string;
    store: { id: string; name: string };
    user?: { id: string; full_name: string; phone: string | null };
};

type StoreOption = {
    id: string;
    name: string;
};

type DonationsIndexProps = {
    donations: {
        data: Donation[];
        links: any[];
        current_page: number;
        last_page: number;
        total: number;
    };
    stores: StoreOption[];
    metrics: {
        total_collected: number;
        total_distributed: number;
        total_pending: number;
        distributed_count: number;
        total_donors: number;
        total_stores_supported: number;
    };
    filters: {
        status?: string;
        store_id?: string;
    };
};

const PAYMENT_CHANNEL_LABELS: Record<string, string> = {
    qris: 'QRIS',
    bca: 'VA BCA',
    bca_va: 'VA BCA',
    bni: 'VA BNI',
    bni_va: 'VA BNI',
    bri: 'VA BRI',
    bri_va: 'VA BRI',
    mandiri: 'VA Mandiri',
    mandiri_va: 'VA Mandiri',
    permata: 'VA Permata',
    permata_va: 'VA Permata',
    cimb: 'VA CIMB',
    cimb_va: 'VA CIMB',
};

function formatPaymentChannel(channel: string | null | undefined): string {
    if (!channel) {
        return '';
    }

    const key = channel.trim().toLowerCase();

    return PAYMENT_CHANNEL_LABELS[key] || channel.replaceAll('_', ' ').toUpperCase();
}

export default function DonationsIndex({ donations, stores, metrics, filters }: DonationsIndexProps) {
    const [selectedDonation, setSelectedDonation] = useState<Donation | null>(null);
    const [newStatus, setNewStatus] = useState<'paid' | 'distributed' | 'cancelled'>('distributed');
    const [statusNote, setStatusNote] = useState('');
    const [distributedDate, setDistributedDate] = useState('');
    const [distributedAmount, setDistributedAmount] = useState('');

    const openStatusDialog = (donation: Donation) => {
        const nextStatus = donation.status === 'paid' ? 'distributed' : 'paid';
        setSelectedDonation(donation);
        setNewStatus(nextStatus);
        setDistributedDate((donation.distributed_at ?? new Date().toISOString()).slice(0, 10));
        setDistributedAmount(String(Math.round(Number(donation.distributed_amount ?? donation.amount))));
    };

    const handleFilterChange = (key: string, value: string) => {
        const newFilters = { ...filters, [key]: value };

        if (!value) {
            delete (newFilters as any)[key];
        }

        router.get('/donations', newFilters, { preserveState: true });
    };

    const handleUpdateStatus = () => {
        if (!selectedDonation) {
            return;
        }

        router.patch(
            `/donations/${selectedDonation.id}`,
            {
                status: newStatus,
                note: statusNote,
                ...(newStatus === 'distributed'
                    ? { distributed_at: distributedDate, distributed_amount: Number(distributedAmount) }
                    : {}),
            },
            {
                onSuccess: () => {
                    setSelectedDonation(null);
                    setStatusNote('');
                },
            }
        );
    };

    const handleDeleteDonation = (donation: Donation) => {
        router.delete(`/donations/${donation.id}`);
    };

    return (
        <>
            <Head title="Manajemen Donasi UMK" />
            <div className="flex flex-1 flex-col gap-5 p-5">
                <div>
                    <h1 className="text-2xl font-bold tracking-tight">Manajemen Donasi & Dukungan UMK</h1>
                    <p className="text-sm text-muted-foreground">
                        Monitoring donasi sukarela dari pembeli dan pengelolaan penyaluran dana ke mitra toko UMK.
                    </p>
                </div>

                {/* Metrics */}
                <div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-5">
                    <Card>
                        <CardContent className="p-4">
                            <p className="text-xs font-medium text-muted-foreground">Total Donasi Terkumpul</p>
                            <h3 className="mt-1 text-2xl font-bold text-emerald-600">{formatCurrency(metrics.total_collected)}</h3>
                            <p className="mt-1 text-xs text-muted-foreground">Belum + sudah disalurkan</p>
                        </CardContent>
                    </Card>
                    <Card>
                        <CardContent className="p-4">
                            <p className="text-xs font-medium text-muted-foreground">Sudah Disalurkan</p>
                            <h3 className="mt-1 text-2xl font-bold text-blue-600">{formatCurrency(metrics.total_distributed)}</h3>
                            <p className="mt-1 text-xs text-muted-foreground">{metrics.distributed_count} penyaluran ke toko UMK</p>
                        </CardContent>
                    </Card>
                    <Card>
                        <CardContent className="p-4">
                            <p className="text-xs font-medium text-muted-foreground">Belum Disalurkan</p>
                            <h3 className="mt-1 text-2xl font-bold text-amber-600">{formatCurrency(metrics.total_pending)}</h3>
                            <p className="mt-1 text-xs text-muted-foreground">Siap disalurkan ke toko</p>
                        </CardContent>
                    </Card>
                    <Card>
                        <CardContent className="p-4">
                            <p className="text-xs font-medium text-muted-foreground">Total Transaksi Donatur</p>
                            <h3 className="mt-1 text-2xl font-bold">{metrics.total_donors} Kali</h3>
                            <p className="mt-1 text-xs text-muted-foreground">Dukungan pembeli peduli</p>
                        </CardContent>
                    </Card>
                    <Card>
                        <CardContent className="p-4">
                            <p className="text-xs font-medium text-muted-foreground">Toko UMK Terbantu</p>
                            <h3 className="mt-1 text-2xl font-bold text-primary">{metrics.total_stores_supported} Mitra</h3>
                            <p className="mt-1 text-xs text-muted-foreground">Penerima manfaat donasi</p>
                        </CardContent>
                    </Card>
                </div>

                {/* Filters */}
                <div className="flex flex-wrap items-center gap-3">
                    <select
                        value={filters.status ?? ''}
                        onChange={(e) => handleFilterChange('status', e.target.value)}
                        className="rounded-lg border border-input bg-background px-3 py-2 text-sm"
                    >
                        <option value="">Semua Status Donasi</option>
                        <option value="paid">Terkumpul / Belum Disalurkan</option>
                        <option value="distributed">Sudah Disalurkan</option>
                        <option value="pending">Menunggu Pembayaran</option>
                        <option value="expired">Kadaluarsa</option>
                        <option value="failed">Gagal</option>
                        <option value="cancelled">Dibatalkan</option>
                    </select>

                    <select
                        value={filters.store_id ?? ''}
                        onChange={(e) => handleFilterChange('store_id', e.target.value)}
                        className="rounded-lg border border-input bg-background px-3 py-2 text-sm"
                    >
                        <option value="">Semua Toko Penerima</option>
                        {stores.map((s) => (
                            <option key={s.id} value={s.id}>
                                {s.name}
                            </option>
                        ))}
                    </select>
                </div>

                {/* Donations Table */}
                <Card>
                    <CardHeader>
                        <CardTitle>Riwayat Donasi Masuk</CardTitle>
                    </CardHeader>
                    <CardContent className="overflow-x-auto">
                        <table className="w-full min-w-[1150px] text-sm">
                            <thead className="border-b text-left text-muted-foreground">
                                <tr>
                                    <th className="px-3 pb-3 font-medium whitespace-nowrap">Toko UMK Penerima</th>
                                    <th className="px-3 pb-3 font-medium whitespace-nowrap">Donatur</th>
                                    <th className="px-3 pb-3 font-medium whitespace-nowrap">Catatan / Doa</th>
                                    <th className="px-3 pb-3 font-medium whitespace-nowrap">Waktu Donasi</th>
                                    <th className="px-3 pb-3 text-right font-medium whitespace-nowrap">Nominal Donasi</th>
                                    <th className="px-3 pb-3 font-medium whitespace-nowrap">Tanggal Disalurkan</th>
                                    <th className="px-3 pb-3 text-right font-medium whitespace-nowrap">Besaran Disalurkan</th>
                                    <th className="px-3 pb-3 text-center font-medium whitespace-nowrap">Status Penyaluran</th>
                                    <th className="px-3 pb-3 text-right font-medium whitespace-nowrap">Aksi</th>
                                </tr>
                            </thead>
                            <tbody>
                                {donations.data.map((donation) => (
                                    <tr key={donation.id} className="border-b transition hover:bg-muted/30 last:border-0">
                                        <td className="px-3 py-3.5 whitespace-nowrap">
                                            <div className="flex items-center gap-1.5 font-semibold text-primary">
                                                <Store className="h-3.5 w-3.5 shrink-0" />
                                                {donation.store?.name}
                                            </div>
                                        </td>
                                        <td className="px-3 py-3.5 whitespace-nowrap">
                                            <div className="flex items-center gap-1.5 font-medium">
                                                <User className="h-3.5 w-3.5 shrink-0 text-muted-foreground" />
                                                {donation.donor_name}
                                            </div>
                                            {donation.donor_phone && (
                                                <p className="text-xs text-muted-foreground">{donation.donor_phone}</p>
                                            )}
                                            {(donation.payment_channel || donation.donation_number) && (
                                                <div className="mt-1 flex flex-wrap items-center gap-1">
                                                    {donation.payment_channel && (
                                                        <span className="rounded bg-teal-50 px-1.5 py-0.5 text-[10px] font-semibold text-teal-700">
                                                            {formatPaymentChannel(donation.payment_channel)}
                                                        </span>
                                                    )}
                                                    {donation.donation_number && (
                                                        <span className="rounded bg-muted px-1.5 py-0.5 text-[10px] text-muted-foreground">
                                                            {donation.donation_number}
                                                        </span>
                                                    )}
                                                </div>
                                            )}
                                        </td>
                                        <td className="max-w-[200px] px-3 py-3.5 text-xs text-muted-foreground">
                                            {donation.note ? `"${donation.note}"` : '-'}
                                        </td>
                                        <td className="px-3 py-3.5 text-xs whitespace-nowrap text-muted-foreground">
                                            {formatDate(donation.created_at)}
                                        </td>
                                        <td className="px-3 py-3.5 text-right font-bold whitespace-nowrap text-emerald-600">
                                            {formatCurrency(donation.amount)}
                                        </td>
                                        <td className="px-3 py-3.5 text-xs whitespace-nowrap text-muted-foreground">
                                            {donation.status === 'distributed' ? formatDate(donation.distributed_at) : '-'}
                                        </td>
                                        <td className="px-3 py-3.5 text-right font-bold whitespace-nowrap text-blue-600">
                                            {donation.status === 'distributed'
                                                ? formatCurrency(donation.distributed_amount ?? donation.amount)
                                                : '-'}
                                        </td>
                                        <td className="px-3 py-3.5 text-center whitespace-nowrap">
                                            <span
                                                className={`inline-flex items-center gap-1 rounded-full px-2.5 py-0.5 text-xs font-semibold ${
                                                    donation.status === 'distributed'
                                                        ? 'bg-blue-50 text-blue-700'
                                                        : donation.status === 'paid'
                                                          ? 'bg-emerald-50 text-emerald-700'
                                                          : donation.status === 'pending'
                                                            ? 'bg-amber-50 text-amber-700'
                                                            : donation.status === 'expired' || donation.status === 'failed'
                                                              ? 'bg-red-50 text-red-700'
                                                              : 'bg-gray-100 text-gray-700'
                                                }`}
                                            >
                                                {donation.status === 'distributed'
                                                    ? 'Tersalurkan'
                                                    : donation.status === 'paid'
                                                      ? 'Terkumpul (Siap Salur)'
                                                      : donation.status === 'pending'
                                                        ? 'Menunggu Pembayaran'
                                                        : donation.status === 'expired'
                                                          ? 'Kadaluarsa'
                                                          : donation.status === 'failed'
                                                            ? 'Gagal'
                                                            : 'Dibatalkan'}
                                            </span>
                                        </td>
                                        <td className="px-3 py-3.5 text-right whitespace-nowrap">
                                            <div className="flex items-center justify-end gap-1.5">
                                                <Button
                                                    size="sm"
                                                    variant="outline"
                                                    disabled={!['paid', 'distributed'].includes(donation.status)}
                                                    title={
                                                        ['paid', 'distributed'].includes(donation.status)
                                                            ? 'Ubah status penyaluran donasi'
                                                            : 'Hanya donasi yang sudah lunas yang dapat disalurkan'
                                                    }
                                                    onClick={() => openStatusDialog(donation)}
                                                    className="h-8 gap-1 text-xs"
                                                >
                                                    <ArrowRight className="h-3 w-3" /> Ubah Status
                                                </Button>
                                                <ConfirmActionDialog
                                                    title="Hapus Catatan Donasi"
                                                    description={`Hapus catatan donasi sebesar ${formatCurrency(donation.amount)} dari ${donation.donor_name}?`}
                                                    actionLabel="Hapus"
                                                    triggerLabel="Hapus"
                                                    variant="destructive"
                                                    onConfirm={() => handleDeleteDonation(donation)}
                                                />
                                            </div>
                                        </td>
                                    </tr>
                                ))}
                                {donations.data.length === 0 && (
                                    <tr>
                                        <td colSpan={9} className="py-8 text-center text-muted-foreground">
                                            Belum ada data donasi tercatat.
                                        </td>
                                    </tr>
                                )}
                            </tbody>
                        </table>
                    </CardContent>
                </Card>

                {/* Dialog: Update Status Penyaluran */}
                {selectedDonation && (
                    <Dialog open={Boolean(selectedDonation)} onOpenChange={() => setSelectedDonation(null)}>
                        <DialogContent className="sm:max-w-[450px]">
                            <DialogHeader>
                                <DialogTitle>Ubah Status Penyaluran Donasi</DialogTitle>
                                <DialogDescription>
                                    Toko Penerima: <strong>{selectedDonation.store?.name}</strong> | Nominal:{' '}
                                    <strong className="text-emerald-600">{formatCurrency(selectedDonation.amount)}</strong>
                                </DialogDescription>
                            </DialogHeader>

                            <div className="space-y-3 py-2">
                                <div>
                                    <label className="text-xs font-medium text-muted-foreground">Status Baru</label>
                                    <select
                                        value={newStatus}
                                        onChange={(e) => setNewStatus(e.target.value as any)}
                                        className="mt-1 w-full rounded-md border border-input bg-background px-3 py-2 text-sm"
                                    >
                                        <option value="paid">Terkumpul (Belum Disalurkan)</option>
                                        <option value="distributed">Sudah Disalurkan ke Toko UMK</option>
                                        <option value="cancelled">Dibatalkan / Dikembalikan</option>
                                    </select>
                                </div>
                                {newStatus === 'distributed' && (
                                    <div className="grid grid-cols-2 gap-3">
                                        <div>
                                            <label className="text-xs font-medium text-muted-foreground">Tanggal Disalurkan</label>
                                            <input
                                                type="date"
                                                value={distributedDate}
                                                onChange={(e) => setDistributedDate(e.target.value)}
                                                className="mt-1 w-full rounded-md border border-input bg-background px-3 py-2 text-sm"
                                            />
                                        </div>
                                        <div>
                                            <label className="text-xs font-medium text-muted-foreground">Besaran Disalurkan (Rp)</label>
                                            <input
                                                type="number"
                                                min={1}
                                                max={Math.round(Number(selectedDonation.amount))}
                                                value={distributedAmount}
                                                onChange={(e) => setDistributedAmount(e.target.value)}
                                                className="mt-1 w-full rounded-md border border-input bg-background px-3 py-2 text-sm"
                                            />
                                        </div>
                                    </div>
                                )}
                                <div>
                                    <label className="text-xs font-medium text-muted-foreground">Catatan Penyaluran (Opsional)</label>
                                    <input
                                        type="text"
                                        value={statusNote}
                                        onChange={(e) => setStatusNote(e.target.value)}
                                        placeholder="Contoh: Ditransfer via Rekening BCA Toko"
                                        className="mt-1 w-full rounded-md border border-input bg-background px-3 py-2 text-sm"
                                    />
                                </div>
                            </div>

                            <DialogFooter>
                                <Button type="button" variant="outline" onClick={() => setSelectedDonation(null)}>
                                    Batal
                                </Button>
                                <Button onClick={handleUpdateStatus}>
                                    Simpan Status
                                </Button>
                            </DialogFooter>
                        </DialogContent>
                    </Dialog>
                )}
            </div>
        </>
    );
}
