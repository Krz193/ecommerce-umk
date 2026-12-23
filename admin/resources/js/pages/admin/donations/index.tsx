import { Head, router } from '@inertiajs/react';
import { Store, User, ArrowRight, History, PlusCircle, ExternalLink, Image as ImageIcon } from 'lucide-react';
import { useEffect, useState, type ChangeEvent, type FormEvent } from 'react';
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
import type { DonationDisbursementRow, DonationStoreSummaryRow } from '@/types/admin';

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
    storeSummaries: DonationStoreSummaryRow[];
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

type CompressedFileMeta = {
    file: File;
    originalSizeKb: number;
    compressedSizeKb: number;
    previewUrl: string;
};

const MAX_IMAGE_DIMENSION = 1600;
const CLIENT_IMAGE_QUALITY = 0.8;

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

function formatDateOnly(value: string | null | undefined): string {
    if (!value) {
        return '-';
    }

    const date = value.includes('T') ? new Date(value) : new Date(`${value}T00:00:00`);
    if (Number.isNaN(date.getTime())) {
        return value;
    }

    return new Intl.DateTimeFormat('id-ID', { dateStyle: 'medium' }).format(date);
}

function formatKb(sizeBytes: number): number {
    return Math.max(1, Math.round(sizeBytes / 1024));
}

function loadImageElement(src: string): Promise<HTMLImageElement> {
    return new Promise((resolve, reject) => {
        const img = new Image();
        img.onload = () => resolve(img);
        img.onerror = () => reject(new Error('Gagal memuat gambar di browser.'));
        img.src = src;
    });
}

function canvasToBlob(canvas: HTMLCanvasElement, type: string, quality: number): Promise<Blob | null> {
    return new Promise((resolve) => {
        canvas.toBlob((blob) => resolve(blob), type, quality);
    });
}

async function compressImageInBrowser(file: File): Promise<CompressedFileMeta> {
    const originalSizeKb = formatKb(file.size);
    const sourceUrl = URL.createObjectURL(file);

    try {
        const img = await loadImageElement(sourceUrl);
        let width = img.naturalWidth || img.width;
        let height = img.naturalHeight || img.height;

        if (width > MAX_IMAGE_DIMENSION || height > MAX_IMAGE_DIMENSION) {
            const scale = Math.min(MAX_IMAGE_DIMENSION / width, MAX_IMAGE_DIMENSION / height);
            width = Math.max(1, Math.round(width * scale));
            height = Math.max(1, Math.round(height * scale));
        }

        const canvas = document.createElement('canvas');
        canvas.width = width;
        canvas.height = height;

        const ctx = canvas.getContext('2d');
        if (!ctx) {
            throw new Error('Canvas 2D context tidak tersedia.');
        }

        ctx.drawImage(img, 0, 0, width, height);

        let blob = await canvasToBlob(canvas, 'image/webp', CLIENT_IMAGE_QUALITY);
        let extension = 'webp';
        let mimeType = 'image/webp';

        if (!blob || blob.type !== 'image/webp') {
            blob = await canvasToBlob(canvas, 'image/jpeg', CLIENT_IMAGE_QUALITY);
            extension = 'jpg';
            mimeType = 'image/jpeg';
        }

        if (!blob) {
            throw new Error('Gagal mengompresi gambar di canvas.');
        }

        const baseName = file.name.replace(/\.[^.]+$/, '') || 'bukti-penyaluran';
        const compressedFile = new File([blob], `${baseName}.${extension}`, { type: mimeType });
        const previewUrl = URL.createObjectURL(compressedFile);

        URL.revokeObjectURL(sourceUrl);

        return {
            file: compressedFile,
            originalSizeKb,
            compressedSizeKb: formatKb(compressedFile.size),
            previewUrl,
        };
    } catch {
        return {
            file,
            originalSizeKb,
            compressedSizeKb: originalSizeKb,
            previewUrl: sourceUrl,
        };
    }
}

export default function DonationsIndex({
    donations,
    stores,
    storeSummaries = [],
    metrics,
    filters,
}: DonationsIndexProps) {
    const [activeTab, setActiveTab] = useState<'stores' | 'history'>('stores');
    const [selectedDonation, setSelectedDonation] = useState<Donation | null>(null);
    const [newStatus, setNewStatus] = useState<'paid' | 'distributed' | 'cancelled'>('distributed');
    const [statusNote, setStatusNote] = useState('');
    const [distributedDate, setDistributedDate] = useState('');
    const [distributedAmount, setDistributedAmount] = useState('');

    const [historyStore, setHistoryStore] = useState<DonationStoreSummaryRow | null>(null);
    const [previewPhoto, setPreviewPhoto] = useState<DonationDisbursementRow | null>(null);

    const [disburseStore, setDisburseStore] = useState<DonationStoreSummaryRow | null>(null);
    const [disburseDate, setDisburseDate] = useState(() => new Date().toISOString().slice(0, 10));
    const [disburseAmount, setDisburseAmount] = useState('');
    const [disburseNote, setDisburseNote] = useState('');
    const [proofMeta, setProofMeta] = useState<CompressedFileMeta | null>(null);
    const [isCompressing, setIsCompressing] = useState(false);
    const [isSubmittingDisbursement, setIsSubmittingDisbursement] = useState(false);
    const [disburseErrors, setDisburseErrors] = useState<Record<string, string>>({});

    useEffect(() => {
        return () => {
            if (proofMeta?.previewUrl) {
                URL.revokeObjectURL(proofMeta.previewUrl);
            }
        };
    }, [proofMeta]);

    const openStatusDialog = (donation: Donation) => {
        const nextStatus = donation.status === 'paid' ? 'distributed' : 'paid';
        setSelectedDonation(donation);
        setNewStatus(nextStatus);
        setDistributedDate((donation.distributed_at ?? new Date().toISOString()).slice(0, 10));
        setDistributedAmount(String(Math.round(Number(donation.distributed_amount ?? donation.amount))));
    };

    const openDisbursementDialog = (store: DonationStoreSummaryRow) => {
        if (proofMeta?.previewUrl) {
            URL.revokeObjectURL(proofMeta.previewUrl);
        }

        setDisburseStore(store);
        setDisburseDate(new Date().toISOString().slice(0, 10));
        setDisburseAmount('');
        setDisburseNote('');
        setProofMeta(null);
        setDisburseErrors({});
    };

    const closeDisbursementDialog = () => {
        if (isSubmittingDisbursement) {
            return;
        }

        if (proofMeta?.previewUrl) {
            URL.revokeObjectURL(proofMeta.previewUrl);
        }

        setDisburseStore(null);
        setProofMeta(null);
        setDisburseErrors({});
    };

    const handleProofFileChange = async (event: ChangeEvent<HTMLInputElement>) => {
        const selectedFile = event.target.files?.[0];
        if (!selectedFile) {
            if (proofMeta?.previewUrl) {
                URL.revokeObjectURL(proofMeta.previewUrl);
            }
            setProofMeta(null);
            return;
        }

        setIsCompressing(true);
        setDisburseErrors((prev) => {
            const next = { ...prev };
            delete next.proof_photo;
            return next;
        });

        const nextMeta = await compressImageInBrowser(selectedFile);
        setProofMeta((prev) => {
            if (prev?.previewUrl) {
                URL.revokeObjectURL(prev.previewUrl);
            }
            return nextMeta;
        });
        setIsCompressing(false);
    };

    const handleSubmitDisbursement = (event: FormEvent<HTMLFormElement>) => {
        event.preventDefault();
        if (!disburseStore || isSubmittingDisbursement || isCompressing) {
            return;
        }

        if (!proofMeta?.file) {
            setDisburseErrors({ proof_photo: 'Foto bukti penyaluran wajib diunggah.' });
            return;
        }

        const formData = new FormData();
        formData.append('disbursed_at', disburseDate);
        formData.append('amount', disburseAmount);
        formData.append('note', disburseNote);
        formData.append('proof_photo', proofMeta.file);

        setIsSubmittingDisbursement(true);
        setDisburseErrors({});

        router.post(`/donations/stores/${disburseStore.store_id}/disbursements`, formData, {
            forceFormData: true,
            preserveScroll: true,
            onSuccess: () => {
                if (proofMeta?.previewUrl) {
                    URL.revokeObjectURL(proofMeta.previewUrl);
                }
                setDisburseStore(null);
                setProofMeta(null);
                setDisburseAmount('');
                setDisburseNote('');
            },
            onError: (errors) => {
                setDisburseErrors(errors);
            },
            onFinish: () => {
                setIsSubmittingDisbursement(false);
            },
        });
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

    const mergedDisburseErrors = disburseErrors;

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

                {/* Tabs & Filters */}
                <div className="flex flex-wrap items-center justify-between gap-3">
                    <div className="inline-flex rounded-lg border border-border bg-muted/40 p-1">
                        <button
                            type="button"
                            onClick={() => setActiveTab('stores')}
                            className={`rounded-md px-3 py-1.5 text-sm font-medium transition ${
                                activeTab === 'stores'
                                    ? 'bg-background text-foreground shadow-sm'
                                    : 'text-muted-foreground hover:text-foreground'
                            }`}
                        >
                            Daftar Donasi per Toko
                        </button>
                        <button
                            type="button"
                            onClick={() => setActiveTab('history')}
                            className={`rounded-md px-3 py-1.5 text-sm font-medium transition ${
                                activeTab === 'history'
                                    ? 'bg-background text-foreground shadow-sm'
                                    : 'text-muted-foreground hover:text-foreground'
                            }`}
                        >
                            Riwayat Donasi Masuk
                        </button>
                    </div>

                    <div className="flex flex-wrap items-center gap-3">
                        {activeTab === 'history' && (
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
                        )}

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
                </div>

                {/* Tab 1: Daftar Donasi per Toko */}
                {activeTab === 'stores' && (
                    <Card>
                        <CardHeader>
                            <CardTitle>Daftar Donasi per Toko</CardTitle>
                        </CardHeader>
                        <CardContent className="overflow-x-auto">
                            <table className="w-full min-w-[850px] text-sm">
                                <thead className="border-b text-left text-muted-foreground">
                                    <tr>
                                        <th className="px-3 pb-3 font-medium whitespace-nowrap">Toko UMK</th>
                                        <th className="px-3 pb-3 text-right font-medium whitespace-nowrap">Total Masuk</th>
                                        <th className="px-3 pb-3 text-right font-medium whitespace-nowrap">Total Keluar</th>
                                        <th className="px-3 pb-3 text-right font-medium whitespace-nowrap">Sisa Dana</th>
                                        <th className="px-3 pb-3 text-center font-medium whitespace-nowrap">Donatur</th>
                                        <th className="px-3 pb-3 text-right font-medium whitespace-nowrap">Aksi</th>
                                    </tr>
                                </thead>
                                <tbody>
                                    {storeSummaries.map((summary) => (
                                        <tr key={summary.store_id} className="border-b transition hover:bg-muted/30 last:border-0">
                                            <td className="px-3 py-3.5 whitespace-nowrap">
                                                <div className="flex items-center gap-1.5 font-semibold text-primary">
                                                    <Store className="h-3.5 w-3.5 shrink-0" />
                                                    {summary.store_name}
                                                </div>
                                                <p className="text-xs text-muted-foreground capitalize">
                                                    Status: {summary.store_status}
                                                </p>
                                            </td>
                                            <td className="px-3 py-3.5 text-right font-semibold whitespace-nowrap text-emerald-600">
                                                {formatCurrency(summary.total_in)}
                                            </td>
                                            <td className="px-3 py-3.5 text-right font-semibold whitespace-nowrap text-blue-600">
                                                {formatCurrency(summary.total_out)}
                                            </td>
                                            <td className="px-3 py-3.5 text-right font-bold whitespace-nowrap text-amber-600">
                                                {formatCurrency(summary.remaining_balance)}
                                            </td>
                                            <td className="px-3 py-3.5 text-center whitespace-nowrap">
                                                {summary.donor_count}
                                            </td>
                                            <td className="px-3 py-3.5 text-right whitespace-nowrap">
                                                <div className="flex items-center justify-end gap-1.5">
                                                    <Button
                                                        size="sm"
                                                        variant="outline"
                                                        onClick={() => setHistoryStore(summary)}
                                                        className="h-8 gap-1 text-xs"
                                                    >
                                                        <History className="h-3.5 w-3.5" />
                                                        Riwayat ({summary.disbursements.length})
                                                    </Button>
                                                    <Button
                                                        size="sm"
                                                        disabled={summary.remaining_balance <= 0}
                                                        title={
                                                            summary.remaining_balance <= 0
                                                                ? 'Tidak ada sisa dana yang dapat disalurkan'
                                                                : 'Input penyaluran dana donasi'
                                                        }
                                                        onClick={() => openDisbursementDialog(summary)}
                                                        className="h-8 gap-1 text-xs"
                                                    >
                                                        <PlusCircle className="h-3.5 w-3.5" />
                                                        Input Penyaluran
                                                    </Button>
                                                </div>
                                            </td>
                                        </tr>
                                    ))}
                                    {storeSummaries.length === 0 && (
                                        <tr>
                                            <td colSpan={6} className="py-8 text-center text-muted-foreground">
                                                Belum ada data donasi per toko tercatat.
                                            </td>
                                        </tr>
                                    )}
                                </tbody>
                            </table>
                        </CardContent>
                    </Card>
                )}

                {/* Tab 2: Donations Table (Existing) */}
                {activeTab === 'history' && (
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
                )}

                {/* Dialog: Riwayat Penyaluran Toko */}
                {historyStore && (
                    <Dialog open={Boolean(historyStore)} onOpenChange={() => setHistoryStore(null)}>
                        <DialogContent className="sm:max-w-[680px]">
                            <DialogHeader>
                                <DialogTitle>Riwayat Penyaluran — {historyStore.store_name}</DialogTitle>
                                <DialogDescription>
                                    Total Masuk: <strong className="text-emerald-600">{formatCurrency(historyStore.total_in)}</strong> |{' '}
                                    Total Keluar: <strong className="text-blue-600">{formatCurrency(historyStore.total_out)}</strong> |{' '}
                                    Sisa Dana: <strong className="text-amber-600">{formatCurrency(historyStore.remaining_balance)}</strong>
                                </DialogDescription>
                            </DialogHeader>

                            <div className="max-h-[420px] space-y-3 overflow-y-auto py-2">
                                {historyStore.disbursements.map((item) => (
                                    <div key={item.id} className="rounded-lg border border-border p-3">
                                        <div className="flex flex-wrap items-start justify-between gap-2">
                                            <div>
                                                <p className="text-sm font-bold text-blue-600">{formatCurrency(item.amount)}</p>
                                                <p className="text-xs text-muted-foreground">
                                                    Tanggal Penyaluran: {formatDateOnly(item.disbursed_at)}
                                                </p>
                                                {item.created_by_admin_email && (
                                                    <p className="text-[11px] text-muted-foreground">
                                                        Dicatat oleh: {item.created_by_admin_email}
                                                    </p>
                                                )}
                                            </div>
                                            <div className="flex items-center gap-2">
                                                <Button
                                                    type="button"
                                                    size="sm"
                                                    variant="outline"
                                                    onClick={() => setPreviewPhoto(item)}
                                                    className="h-8 gap-1 text-xs"
                                                >
                                                    <ImageIcon className="h-3.5 w-3.5" />
                                                    Lihat Bukti
                                                </Button>
                                                <a
                                                    href={item.proof_photo_url}
                                                    target="_blank"
                                                    rel="noopener noreferrer"
                                                    className="inline-flex h-8 items-center gap-1 rounded-md border border-input px-2.5 text-xs font-medium hover:bg-accent"
                                                >
                                                    <ExternalLink className="h-3.5 w-3.5" />
                                                    Buka
                                                </a>
                                            </div>
                                        </div>
                                        <p className="mt-2 text-xs text-foreground">{item.note}</p>
                                    </div>
                                ))}

                                {historyStore.disbursements.length === 0 && (
                                    <p className="py-8 text-center text-sm text-muted-foreground">
                                        Belum ada riwayat penyaluran untuk toko ini.
                                    </p>
                                )}
                            </div>

                            <DialogFooter>
                                <Button type="button" variant="outline" onClick={() => setHistoryStore(null)}>
                                    Tutup
                                </Button>
                            </DialogFooter>
                        </DialogContent>
                    </Dialog>
                )}

                {/* Dialog: Preview Foto Bukti */}
                {previewPhoto && (
                    <Dialog open={Boolean(previewPhoto)} onOpenChange={() => setPreviewPhoto(null)}>
                        <DialogContent className="sm:max-w-[640px]">
                            <DialogHeader>
                                <DialogTitle>Foto Bukti Penyaluran</DialogTitle>
                                <DialogDescription>
                                    {formatDateOnly(previewPhoto.disbursed_at)} — {formatCurrency(previewPhoto.amount)}
                                </DialogDescription>
                            </DialogHeader>
                            <div className="overflow-hidden rounded-lg border border-border bg-muted/20">
                                <img
                                    src={previewPhoto.proof_photo_url}
                                    alt="Bukti penyaluran donasi"
                                    className="max-h-[70vh] w-full object-contain"
                                />
                            </div>
                            <DialogFooter>
                                <a
                                    href={previewPhoto.proof_photo_url}
                                    target="_blank"
                                    rel="noopener noreferrer"
                                    className="inline-flex h-9 items-center gap-1.5 rounded-md border border-input px-3 text-sm font-medium hover:bg-accent"
                                >
                                    <ExternalLink className="h-4 w-4" />
                                    Buka di Tab Baru
                                </a>
                                <Button type="button" variant="outline" onClick={() => setPreviewPhoto(null)}>
                                    Tutup
                                </Button>
                            </DialogFooter>
                        </DialogContent>
                    </Dialog>
                )}

                {/* Dialog: Input Penyaluran Dana */}
                {disburseStore && (
                    <Dialog open={Boolean(disburseStore)} onOpenChange={(open) => !open && closeDisbursementDialog()}>
                        <DialogContent className="sm:max-w-[500px]">
                            <DialogHeader>
                                <DialogTitle>Input Penyaluran Dana Donasi</DialogTitle>
                                <DialogDescription>
                                    Toko: <strong>{disburseStore.store_name}</strong> | Sisa Dana Tersedia:{' '}
                                    <strong className="text-amber-600">{formatCurrency(disburseStore.remaining_balance)}</strong>
                                </DialogDescription>
                            </DialogHeader>

                            <form onSubmit={handleSubmitDisbursement} className="space-y-3 py-1">
                                <div className="grid grid-cols-1 gap-3 sm:grid-cols-2">
                                    <div>
                                        <label className="text-xs font-medium text-muted-foreground">Tanggal Penyaluran</label>
                                        <input
                                            type="date"
                                            required
                                            value={disburseDate}
                                            onChange={(e) => setDisburseDate(e.target.value)}
                                            className="mt-1 w-full rounded-md border border-input bg-background px-3 py-2 text-sm"
                                        />
                                        {mergedDisburseErrors.disbursed_at && (
                                            <p className="mt-1 text-xs text-red-600">{mergedDisburseErrors.disbursed_at}</p>
                                        )}
                                    </div>
                                    <div>
                                        <label className="text-xs font-medium text-muted-foreground">Besaran Penyaluran (Rp)</label>
                                        <input
                                            type="number"
                                            required
                                            min={1}
                                            step="any"
                                            max={disburseStore.remaining_balance}
                                            value={disburseAmount}
                                            onChange={(e) => setDisburseAmount(e.target.value)}
                                            placeholder={String(Math.floor(disburseStore.remaining_balance))}
                                            className="mt-1 w-full rounded-md border border-input bg-background px-3 py-2 text-sm"
                                        />
                                        {mergedDisburseErrors.amount && (
                                            <p className="mt-1 text-xs text-red-600">{mergedDisburseErrors.amount}</p>
                                        )}
                                    </div>
                                </div>

                                <div>
                                    <label className="text-xs font-medium text-muted-foreground">Keterangan</label>
                                    <textarea
                                        required
                                        rows={3}
                                        maxLength={1000}
                                        value={disburseNote}
                                        onChange={(e) => setDisburseNote(e.target.value)}
                                        placeholder="Contoh: Transfer ke rekening pemilik toko untuk bantuan modal bahan baku."
                                        className="mt-1 w-full rounded-md border border-input bg-background px-3 py-2 text-sm"
                                    />
                                    {mergedDisburseErrors.note && (
                                        <p className="mt-1 text-xs text-red-600">{mergedDisburseErrors.note}</p>
                                    )}
                                </div>

                                <div>
                                    <label className="text-xs font-medium text-muted-foreground">Foto Bukti Penyaluran</label>
                                    <input
                                        type="file"
                                        required
                                        accept="image/jpeg,image/png,image/webp"
                                        onChange={handleProofFileChange}
                                        className="mt-1 block w-full rounded-md border border-input bg-background px-3 py-2 text-xs file:mr-3 file:rounded file:border-0 file:bg-muted file:px-2.5 file:py-1 file:text-xs file:font-medium"
                                    />
                                    {isCompressing && (
                                        <p className="mt-1 text-xs text-muted-foreground">Mengompresi gambar...</p>
                                    )}
                                    {proofMeta && !isCompressing && (
                                        <div className="mt-2 flex items-center gap-3 rounded-md border border-border bg-muted/20 p-2">
                                            <img
                                                src={proofMeta.previewUrl}
                                                alt="Preview bukti penyaluran"
                                                className="h-14 w-14 rounded object-cover"
                                            />
                                            <div className="text-xs">
                                                <p className="font-medium text-foreground">{proofMeta.file.name}</p>
                                                <p className="text-muted-foreground">
                                                    Asli: <strong>{proofMeta.originalSizeKb} KB</strong> → Terkompresi:{' '}
                                                    <strong className="text-emerald-600">{proofMeta.compressedSizeKb} KB</strong>
                                                </p>
                                            </div>
                                        </div>
                                    )}
                                    {mergedDisburseErrors.proof_photo && (
                                        <p className="mt-1 text-xs text-red-600">{mergedDisburseErrors.proof_photo}</p>
                                    )}
                                </div>

                                <DialogFooter className="pt-2">
                                    <Button
                                        type="button"
                                        variant="outline"
                                        disabled={isSubmittingDisbursement}
                                        onClick={closeDisbursementDialog}
                                    >
                                        Batal
                                    </Button>
                                    <Button type="submit" disabled={isSubmittingDisbursement || isCompressing}>
                                        {isSubmittingDisbursement ? 'Menyimpan...' : 'Simpan Penyaluran'}
                                    </Button>
                                </DialogFooter>
                            </form>
                        </DialogContent>
                    </Dialog>
                )}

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
