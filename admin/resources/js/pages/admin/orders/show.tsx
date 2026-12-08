import { Head, Link } from '@inertiajs/react';
import { ExternalLink, MapPin } from 'lucide-react';
import type { ReactNode } from 'react';
import { StatusBadge } from '@/components/admin/status-badge';
import { Badge } from '@/components/ui/badge';
import { Button } from '@/components/ui/button';
import { Card, CardContent, CardHeader, CardTitle } from '@/components/ui/card';
import { formatCurrency, formatDate } from '@/lib/format';

type TrackingHistoryEvent = {
    status?: string;
    checkpoint_name?: string | null;
    note?: string | null;
    role?: string | null;
    driver_name?: string | null;
    latitude?: number | string | null;
    longitude?: number | string | null;
    timestamp?: string | null;
};

type OrderDetail = {
    id: string;
    order_number: string;
    status: string;
    payment_status: string;
    subtotal: string;
    shipping_cost: string;
    application_fee: string;
    total_amount: string;
    shipping_name: string;
    shipping_phone: string;
    shipping_address: string;
    shipping_city: string;
    shipping_postal_code: string | null;
    shipping_notes: string | null;
    shipping_latitude: number | string | null;
    shipping_longitude: number | string | null;
    shipping_provider: string | null;
    tracking_number: string | null;
    courier_name: string | null;
    courier_code: string | null;
    courier_service_type: string | null;
    biteship_order_id: string | null;
    waybill_id: string | null;
    driver_id: string | null;
    driver_name: string | null;
    driver_phone: string | null;
    driver_vehicle_plate: string | null;
    driver_latitude: number | string | null;
    driver_longitude: number | string | null;
    driver_last_updated: string | null;
    tracking_status: string | null;
    tracking_url: string | null;
    tracking_history: TrackingHistoryEvent[] | string | null;
    placed_at: string | null;
    paid_at: string | null;
    completed_at: string | null;
    cancelled_at: string | null;
    created_at: string;
    store_name: string;
    store_phone: string | null;
    store_address: string | null;
    store_city: string | null;
    store_province: string | null;
    store_postal_code: string | null;
    store_notes: string | null;
    store_latitude: number | string | null;
    store_longitude: number | string | null;
    origin_contact_name: string | null;
    origin_phone: string | null;
    origin_address: string | null;
    origin_city: string | null;
    origin_postal_code: string | null;
    origin_notes: string | null;
    origin_latitude: number | string | null;
    origin_longitude: number | string | null;
    seller_owner_name: string | null;
    seller_owner_phone: string | null;
    buyer_name: string | null;
    buyer_phone: string | null;
    provider: string | null;
    provider_transaction_id: string | null;
    provider_status: string | null;
    payment_amount: string | null;
    payment_paid_at: string | null;
    payment_expired_at: string | null;
};

type OrderItem = {
    product_name: string;
    product_price: string;
    quantity: number;
    subtotal: string;
    product_thumbnail: string | null;
};

type OrderShowProps = {
    order: OrderDetail;
    items: OrderItem[];
};

function parseTrackingHistory(raw: OrderDetail['tracking_history']): TrackingHistoryEvent[] {
    if (Array.isArray(raw)) {
        return raw;
    }

    if (typeof raw === 'string' && raw.trim() !== '') {
        try {
            const parsed = JSON.parse(raw);

            return Array.isArray(parsed) ? parsed : [];
        } catch {
            return [];
        }
    }

    return [];
}

function parseCoord(val: number | string | null | undefined): number | null {
    if (val === null || val === undefined || val === '') {
        return null;
    }

    const num = typeof val === 'number' ? val : Number(val);

    return Number.isFinite(num) ? num : null;
}

function toGoogleMapsUrl(
    lat: number | string | null | undefined,
    lng: number | string | null | undefined,
): string | null {
    const parsedLat = parseCoord(lat);
    const parsedLng = parseCoord(lng);

    if (parsedLat === null || parsedLng === null) {
        return null;
    }

    return `https://www.google.com/maps?q=${parsedLat},${parsedLng}`;
}

const TRACKING_STATUS_LABELS: Record<string, string> = {
    pending: 'Menunggu',
    confirmed: 'Dikonfirmasi',
    allocated: 'Kurir Ditugaskan',
    picking_up: 'Menuju Penjemputan',
    picked: 'Paket Dijemput',
    dropping_off: 'Dalam Pengantaran',
    delivered: 'Terkirim',
    return_in_transit: 'Pengembalian Dalam Perjalanan',
    returned: 'Dikembalikan',
    cancelled: 'Dibatalkan',
    rejected: 'Ditolak',
    on_hold: 'Ditahan',
};

function formatTrackingStatus(status: string | null | undefined): string {
    if (!status) {
        return '-';
    }

    const normalized = status.trim().toLowerCase();

    if (TRACKING_STATUS_LABELS[normalized]) {
        return TRACKING_STATUS_LABELS[normalized];
    }

    const words = normalized.replaceAll('_', ' ');

    return words.charAt(0).toUpperCase() + words.slice(1);
}

const ACTOR_LABELS: Record<string, string> = {
    ojek: 'Driver Ojek',
    ekspedisi: 'Mitra Ekspedisi',
    driver: 'Kurir',
    seller: 'Penjual',
    assistant: 'Asisten UMK',
    buyer: 'Pembeli',
    admin: 'Admin',
};

function formatActorLabel(role: string | null | undefined): string | null {
    if (!role) {
        return null;
    }

    return ACTOR_LABELS[role.trim().toLowerCase()] || null;
}

function formatPaymentProvider(provider: string | null | undefined): string {
    if (!provider) {
        return '-';
    }

    return provider.replaceAll('_', ' ').toUpperCase();
}

export default function OrderShow({ order, items }: OrderShowProps) {
    const originName = order.origin_contact_name || order.store_name || '-';
    const originPhone = order.origin_phone || order.store_phone || order.seller_owner_phone || '-';
    const originAddress = order.origin_address || order.store_address || '-';
    const originCity = order.origin_city || order.store_city || '';
    const originPostal = order.origin_postal_code || order.store_postal_code || '';
    const originNotes = order.origin_notes || order.store_notes || '-';
    const originLat = order.origin_latitude ?? order.store_latitude;
    const originLng = order.origin_longitude ?? order.store_longitude;

    const originMapsUrl = toGoogleMapsUrl(originLat, originLng);
    const destinationMapsUrl = toGoogleMapsUrl(order.shipping_latitude, order.shipping_longitude);
    const driverMapsUrl = toGoogleMapsUrl(order.driver_latitude, order.driver_longitude);

    const courierCodeLower = (order.courier_code || '').toLowerCase();
    const isInstant =
        order.courier_service_type === 'instant' ||
        order.courier_service_type === 'same_day' ||
        courierCodeLower.includes('gojek') ||
        courierCodeLower.includes('grab') ||
        courierCodeLower.includes('ojek');
    const isBiteship =
        Boolean(order.biteship_order_id) ||
        (!order.driver_id &&
            ['gojek', 'grab', 'jne', 'sicepat', 'jnt', 'anteraja', 'paxel', 'ninja', 'lion', 'pos', 'tiki'].includes(
                courierCodeLower,
            ));

    const trackingHistory = parseTrackingHistory(order.tracking_history);

    return (
        <>
            <Head title={order.order_number} />
            <div className="flex flex-1 flex-col gap-4 p-4">
                <div className="flex flex-col justify-between gap-3 md:flex-row md:items-start">
                    <div>
                        <div className="mb-2 flex gap-2">
                            <StatusBadge status={order.payment_status} />
                            <StatusBadge status={order.status} />
                        </div>
                        <h1 className="text-2xl font-semibold">{order.order_number}</h1>
                        <p className="text-sm text-muted-foreground">{order.store_name} · {formatDate(order.created_at)}</p>
                    </div>
                    <div className="flex gap-2">
                        <Button asChild>
                            <Link href={`/refund-cases/create?order_id=${order.id}`}>Ajukan Kasus Pengembalian</Link>
                        </Button>
                        <Button asChild variant="outline">
                            <Link href="/orders">Kembali ke Daftar Pesanan</Link>
                        </Button>
                    </div>
                </div>

                <div className="grid gap-4 md:grid-cols-2 xl:grid-cols-4">
                    <Card>
                        <CardHeader><CardTitle>Pengirim / Toko</CardTitle></CardHeader>
                        <CardContent className="space-y-3 text-sm">
                            <Info label="Nama Toko / Pengirim" value={originName} />
                            <Info label="Pemilik Toko" value={order.seller_owner_name || '-'} />
                            <Info label="No. Telepon Pengirim" value={originPhone} />
                            <Info
                                label="Alamat Penjemputan"
                                value={[originAddress, originCity, originPostal].filter(Boolean).join(', ') || '-'}
                            />
                            <Info label="Patokan / Catatan" value={originNotes} />
                            <Info
                                label="Titik Lokasi"
                                value={
                                    originMapsUrl ? (
                                        <a
                                            href={originMapsUrl}
                                            target="_blank"
                                            rel="noreferrer"
                                            className="inline-flex items-center gap-1 font-medium text-primary hover:underline"
                                        >
                                            <MapPin className="h-3.5 w-3.5" />
                                            Buka di Google Maps
                                        </a>
                                    ) : (
                                        '-'
                                    )
                                }
                            />
                        </CardContent>
                    </Card>
                    <Card>
                        <CardHeader><CardTitle>Penerima / Pembeli</CardTitle></CardHeader>
                        <CardContent className="space-y-3 text-sm">
                            <Info label="Nama Pembeli" value={order.buyer_name || '-'} />
                            <Info label="No. Telepon Pembeli" value={order.buyer_phone || '-'} />
                            <Info label="Nama Penerima" value={order.shipping_name} />
                            <Info label="No. Telepon Penerima" value={order.shipping_phone} />
                            <Info
                                label="Alamat Tujuan"
                                value={`${order.shipping_address}, ${order.shipping_city} ${order.shipping_postal_code || ''}`}
                            />
                            <Info label="Patokan / Catatan" value={order.shipping_notes || '-'} />
                            <Info
                                label="Titik Lokasi"
                                value={
                                    destinationMapsUrl ? (
                                        <a
                                            href={destinationMapsUrl}
                                            target="_blank"
                                            rel="noreferrer"
                                            className="inline-flex items-center gap-1 font-medium text-primary hover:underline"
                                        >
                                            <MapPin className="h-3.5 w-3.5" />
                                            Buka di Google Maps
                                        </a>
                                    ) : (
                                        '-'
                                    )
                                }
                            />
                        </CardContent>
                    </Card>
                    <Card>
                        <CardHeader><CardTitle>Pembayaran</CardTitle></CardHeader>
                        <CardContent className="space-y-3 text-sm">
                            <Info label="Metode / Layanan" value={formatPaymentProvider(order.provider)} />
                            <Info label="ID Transaksi" value={order.provider_transaction_id || '-'} />
                            <Info label="Status Pembayaran" value={formatTrackingStatus(order.provider_status)} />
                            <Info label="Nominal Dibayar" value={formatCurrency(order.payment_amount)} />
                            <Info label="Waktu Dibayar" value={formatDate(order.payment_paid_at)} />
                            <Info label="Batas Pembayaran" value={formatDate(order.payment_expired_at)} />
                        </CardContent>
                    </Card>
                    <Card>
                        <CardHeader>
                            <CardTitle className="flex flex-wrap items-center justify-between gap-2">
                                <span>Pengiriman &amp; Kurir</span>
                                <div className="flex gap-1">
                                    <Badge variant="outline">{isInstant ? 'Instan' : 'Ekspedisi'}</Badge>
                                    <Badge variant="secondary">{isBiteship ? 'Biteship' : 'Mitra Lokal'}</Badge>
                                </div>
                            </CardTitle>
                        </CardHeader>
                        <CardContent className="space-y-3 text-sm">
                            <Info label="Kurir / Ekspedisi" value={order.courier_name || order.shipping_provider || '-'} />
                            <Info label="Ongkos Kirim" value={formatCurrency(order.shipping_cost)} />
                            <Info label="No. Resi" value={order.waybill_id || order.tracking_number || '-'} />
                            {order.biteship_order_id && <Info label="ID Pengiriman Biteship" value={order.biteship_order_id} />}
                            {order.driver_name && <Info label="Nama Kurir" value={order.driver_name} />}
                            {order.driver_phone && <Info label="No. Telepon Kurir" value={order.driver_phone} />}
                            {order.driver_vehicle_plate && <Info label="Kendaraan / Plat" value={order.driver_vehicle_plate} />}
                            {driverMapsUrl && (
                                <Info
                                    label="Lokasi Kurir Terkini"
                                    value={
                                        <a
                                            href={driverMapsUrl}
                                            target="_blank"
                                            rel="noreferrer"
                                            className="inline-flex items-center gap-1 font-medium text-primary hover:underline"
                                        >
                                            <MapPin className="h-3.5 w-3.5" />
                                            Buka di Google Maps
                                        </a>
                                    }
                                />
                            )}
                            {order.driver_last_updated && (
                                <Info label="Pembaruan Lokasi" value={formatDate(order.driver_last_updated)} />
                            )}
                            {order.tracking_status && (
                                <Info label="Status Pengiriman" value={formatTrackingStatus(order.tracking_status)} />
                            )}
                            {order.tracking_url && (
                                <Info
                                    label="Pelacakan Langsung"
                                    value={
                                        <a
                                            href={order.tracking_url}
                                            target="_blank"
                                            rel="noreferrer"
                                            className="inline-flex items-center gap-1 font-medium text-primary hover:underline"
                                        >
                                            <ExternalLink className="h-3.5 w-3.5" />
                                            Buka Halaman Pelacakan
                                        </a>
                                    }
                                />
                            )}
                            <Info label="Waktu Pesan" value={formatDate(order.placed_at)} />
                            <Info label="Waktu Dibayar" value={formatDate(order.paid_at)} />
                            <Info label="Waktu Selesai" value={formatDate(order.completed_at)} />
                            <Info label="Waktu Dibatalkan" value={formatDate(order.cancelled_at)} />
                        </CardContent>
                    </Card>
                </div>

                {trackingHistory.length > 0 && (
                    <Card>
                        <CardHeader><CardTitle>Riwayat Perjalanan Paket</CardTitle></CardHeader>
                        <CardContent className="space-y-4">
                            {trackingHistory.map((ev, index) => {
                                const pointMapsUrl = toGoogleMapsUrl(ev.latitude, ev.longitude);
                                const actorLabel = formatActorLabel(ev.role);

                                return (
                                    <div
                                        key={`${ev.timestamp || 'ts'}-${ev.status || 'st'}-${index}`}
                                        className="flex flex-col gap-1 border-l-2 border-primary/40 pl-4 text-sm"
                                    >
                                        <div className="flex flex-wrap items-center gap-2">
                                            <span className="font-semibold">
                                                #{index + 1} · {ev.checkpoint_name || formatTrackingStatus(ev.status)}
                                            </span>
                                            {ev.status && <Badge variant="outline">{formatTrackingStatus(ev.status)}</Badge>}
                                            {ev.timestamp && (
                                                <span className="text-xs text-muted-foreground">{formatDate(ev.timestamp)}</span>
                                            )}
                                        </div>
                                        {ev.note && <p className="text-muted-foreground">{ev.note}</p>}
                                        <div className="flex flex-wrap items-center gap-3 text-xs text-muted-foreground">
                                            {ev.driver_name && <span>Petugas: {ev.driver_name}</span>}
                                            {actorLabel && <span>{actorLabel}</span>}
                                            {pointMapsUrl && (
                                                <a
                                                    href={pointMapsUrl}
                                                    target="_blank"
                                                    rel="noreferrer"
                                                    className="inline-flex items-center gap-1 font-medium text-primary hover:underline"
                                                >
                                                    <MapPin className="h-3 w-3" />
                                                    Buka di Google Maps
                                                </a>
                                            )}
                                        </div>
                                    </div>
                                );
                            })}
                        </CardContent>
                    </Card>
                )}

                <Card>
                    <CardHeader><CardTitle>Daftar Produk</CardTitle></CardHeader>
                    <CardContent className="overflow-x-auto">
                        <table className="w-full min-w-[720px] text-sm">
                            <thead className="border-b text-left text-muted-foreground">
                                <tr>
                                    <th className="pb-3 font-medium">Produk</th>
                                    <th className="pb-3 font-medium">Harga</th>
                                    <th className="pb-3 font-medium">Jumlah</th>
                                    <th className="pb-3 text-right font-medium">Subtotal</th>
                                </tr>
                            </thead>
                            <tbody>
                                {items.map((item) => (
                                    <tr key={`${item.product_name}-${item.quantity}`} className="border-b last:border-0">
                                        <td className="py-3">
                                            <div className="flex items-center gap-3">
                                                {item.product_thumbnail && <img src={item.product_thumbnail} alt={item.product_name} className="size-10 rounded object-cover" />}
                                                <span>{item.product_name}</span>
                                            </div>
                                        </td>
                                        <td className="py-3">{formatCurrency(item.product_price)}</td>
                                        <td className="py-3">{item.quantity}</td>
                                        <td className="py-3 text-right">{formatCurrency(item.subtotal)}</td>
                                    </tr>
                                ))}
                            </tbody>
                        </table>
                    </CardContent>
                </Card>

                <Card>
                    <CardHeader><CardTitle>Ringkasan Biaya</CardTitle></CardHeader>
                    <CardContent className="space-y-2 text-sm">
                        <Total label="Subtotal" value={order.subtotal} />
                        <Total label="Ongkos Kirim" value={order.shipping_cost} />
                        <Total label="Biaya Layanan" value={order.application_fee} />
                        <div className="border-t pt-2">
                            <Total label="Total Pembayaran" value={order.total_amount} strong />
                        </div>
                    </CardContent>
                </Card>
            </div>
        </>
    );
}

function Info({ label, value }: { label: string; value: ReactNode }) {
    return (
        <div>
            <div className="text-xs text-muted-foreground">{label}</div>
            <div>{value}</div>
        </div>
    );
}

function Total({ label, value, strong = false }: { label: string; value: string; strong?: boolean }) {
    return (
        <div className={`flex justify-between ${strong ? 'text-base font-semibold' : ''}`}>
            <span>{label}</span>
            <span>{formatCurrency(value)}</span>
        </div>
    );
}

OrderShow.layout = {
    breadcrumbs: [
        {
            title: 'Pesanan',
            href: '/orders',
        },
    ],
};
