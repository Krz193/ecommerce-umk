import { Head, router } from '@inertiajs/react';
import { Bell, Search, Send } from 'lucide-react';
import type { FormEvent} from 'react';
import { useState } from 'react';
import { ConfirmActionDialog } from '@/components/admin/confirm-action-dialog';
import { Pagination } from '@/components/admin/pagination';
import { Badge } from '@/components/ui/badge';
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
import { Input } from '@/components/ui/input';
import { Label } from '@/components/ui/label';
import { formatDate } from '@/lib/format';
import type { NotificationRow, Paginated } from '@/types';

type UserOption = {
    id: string;
    full_name: string | null;
    role: string;
    email: string | null;
};

type NotificationsIndexProps = {
    notifications: Paginated<NotificationRow>;
    stats: {
        total: number;
        unread: number;
        promo: number;
        transaction: number;
        system: number;
    };
    filters: {
        search: string;
        category: string;
        read_state: string;
    };
    users: UserOption[];
};

const CATEGORY_LABELS: Record<string, string> = {
    promo: 'Promo & Flash Sale',
    transaction: 'Transaksi & Pesanan',
    system: 'Info & Pengumuman',
};

const USER_GROUP_LABELS: Record<string, string> = {
    buyer: 'Pembeli',
    seller: 'Penjual UMK',
    assistant: 'Asisten UMK',
    ekspedisi: 'Mitra Ekspedisi',
    ojek: 'Driver Ojek',
};

const DESTINATION_OPTIONS = [
    { label: 'Buka Daftar Notifikasi (Default)', value: '' },
    { label: 'Beranda & Promo Flash Sale', value: '/home' },
    { label: 'Daftar Pesanan Pembeli', value: '/orders' },
    { label: 'Halaman Toko Penjual', value: '/seller/store' },
    { label: 'Halaman Asisten UMK', value: '/assistant/dashboard' },
    { label: 'Pusat Bantuan & Masukan', value: '/feedback' },
] as const;

function formatDestinationLabel(route: string | null): string | null {
    if (!route) {
        return null;
    }

    const preset = DESTINATION_OPTIONS.find((opt) => opt.value !== '' && opt.value === route);

    if (preset) {
        return preset.label;
    }

    if (route.startsWith('/orders')) {
        return 'Detail Pesanan';
    }

    if (route.startsWith('/products')) {
        return 'Detail Produk';
    }

    if (route.startsWith('/seller')) {
        return 'Halaman Toko Penjual';
    }

    if (route.startsWith('/assistant')) {
        return 'Halaman Asisten UMK';
    }

    if (route.startsWith('/notifications')) {
        return 'Daftar Notifikasi';
    }

    return 'Halaman Aplikasi';
}

function filterUsersByQuery(users: UserOption[], query: string): UserOption[] {
    const q = query.trim().toLowerCase();

    if (!q) {
        return users;
    }

    return users.filter(
        (u) =>
            (u.full_name ?? '').toLowerCase().includes(q) ||
            (u.email ?? '').toLowerCase().includes(q),
    );
}

export default function NotificationsIndex({
    notifications,
    stats,
    filters,
    users,
}: NotificationsIndexProps) {
    const [search, setSearch] = useState(filters.search || '');
    const [categoryFilter, setCategoryFilter] = useState(filters.category || '');
    const [readState, setReadState] = useState(filters.read_state || '');

    const [isOpen, setIsOpen] = useState(false);
    const [targetMode, setTargetMode] = useState<'all' | 'role' | 'user'>('all');
    const [targetRole, setTargetRole] = useState('buyer');
    const [targetUserId, setTargetUserId] = useState(users[0]?.id || '');
    const [userQuery, setUserQuery] = useState('');
    const [category, setCategory] = useState<'promo' | 'system' | 'transaction'>('promo');
    const [title, setTitle] = useState('');
    const [body, setBody] = useState('');
    const [targetRoute, setTargetRoute] = useState('/home');
    const [isSubmitting, setIsSubmitting] = useState(false);

    const filteredUsers = filterUsersByQuery(users, userQuery);

    function handleUserQueryChange(nextQuery: string) {
        setUserQuery(nextQuery);
        const matches = filterUsersByQuery(users, nextQuery);

        if (matches.length > 0 && !matches.some((u) => u.id === targetUserId)) {
            setTargetUserId(matches[0].id);
        }
    }

    function submitFilter(event: FormEvent<HTMLFormElement>) {
        event.preventDefault();
        router.get(
            '/notifications',
            { search, category: categoryFilter, read_state: readState },
            { preserveState: true, replace: true },
        );
    }

    function openBroadcastModal() {
        setUserQuery('');
        setTargetMode('all');
        setTargetRole('buyer');
        setTargetUserId(users[0]?.id || '');
        setCategory('promo');
        setTitle('');
        setBody('');
        setTargetRoute('/home');
        setIsOpen(true);
    }

    function handleBroadcast(event: FormEvent<HTMLFormElement>) {
        event.preventDefault();
        setIsSubmitting(true);

        router.post(
            '/notifications',
            {
                target_mode: targetMode,
                target_role: targetMode === 'role' ? targetRole : null,
                target_user_id: targetMode === 'user' ? targetUserId : null,
                category,
                title,
                body,
                target_route: targetRoute || null,
            },
            {
                preserveScroll: true,
                onSuccess: () => {
                    setIsOpen(false);
                    setIsSubmitting(false);
                },
                onError: () => setIsSubmitting(false),
            },
        );
    }

    function handleDelete(row: NotificationRow) {
        router.delete(`/notifications/${row.id}`, { preserveScroll: true });
    }

    return (
        <>
            <Head title="Notifikasi" />
            <div className="flex flex-1 flex-col gap-4 p-4">
                <div className="flex flex-col justify-between gap-3 md:flex-row md:items-center">
                    <div>
                        <h1 className="flex items-center gap-2 text-2xl font-semibold">
                            <Bell className="h-6 w-6 text-primary" />
                            Notifikasi
                        </h1>
                        <p className="text-sm text-muted-foreground">
                            Kirim pengumuman ke pengguna aplikasi dan pantau riwayat notifikasi yang sudah terkirim.
                        </p>
                    </div>
                    <Button onClick={openBroadcastModal}>
                        <Send className="mr-2 h-4 w-4" />
                        Kirim Notifikasi
                    </Button>
                </div>

                <div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-5">
                    <Card>
                        <CardHeader className="pb-2">
                            <CardTitle className="text-sm font-medium text-muted-foreground">Total Notifikasi</CardTitle>
                        </CardHeader>
                        <CardContent className="text-2xl font-bold">{stats.total}</CardContent>
                    </Card>
                    <Card>
                        <CardHeader className="pb-2">
                            <CardTitle className="text-sm font-medium text-muted-foreground">Belum Dibaca</CardTitle>
                        </CardHeader>
                        <CardContent className="text-2xl font-bold text-amber-600">{stats.unread}</CardContent>
                    </Card>
                    <Card>
                        <CardHeader className="pb-2">
                            <CardTitle className="text-sm font-medium text-muted-foreground">Transaksi</CardTitle>
                        </CardHeader>
                        <CardContent className="text-2xl font-bold">{stats.transaction}</CardContent>
                    </Card>
                    <Card>
                        <CardHeader className="pb-2">
                            <CardTitle className="text-sm font-medium text-muted-foreground">Promo</CardTitle>
                        </CardHeader>
                        <CardContent className="text-2xl font-bold">{stats.promo}</CardContent>
                    </Card>
                    <Card>
                        <CardHeader className="pb-2">
                            <CardTitle className="text-sm font-medium text-muted-foreground">Info &amp; Pengumuman</CardTitle>
                        </CardHeader>
                        <CardContent className="text-2xl font-bold">{stats.system}</CardContent>
                    </Card>
                </div>

                <Card>
                    <CardContent className="pt-6">
                        <form onSubmit={submitFilter} className="flex flex-col gap-3 md:flex-row">
                            <div className="relative flex-1">
                                <Search className="absolute top-2.5 left-3 h-4 w-4 text-muted-foreground" />
                                <Input
                                    value={search}
                                    onChange={(e) => setSearch(e.target.value)}
                                    placeholder="Cari judul, isi pesan, nama, atau email penerima..."
                                    className="pl-9"
                                />
                            </div>
                            <select
                                value={categoryFilter}
                                onChange={(e) => setCategoryFilter(e.target.value)}
                                className="h-9 rounded-md border border-input bg-background px-3 text-sm"
                            >
                                <option value="">Semua Kategori</option>
                                <option value="transaction">Transaksi &amp; Pesanan</option>
                                <option value="promo">Promo &amp; Flash Sale</option>
                                <option value="system">Info &amp; Pengumuman</option>
                            </select>
                            <select
                                value={readState}
                                onChange={(e) => setReadState(e.target.value)}
                                className="h-9 rounded-md border border-input bg-background px-3 text-sm"
                            >
                                <option value="">Semua Status Baca</option>
                                <option value="unread">Belum Dibaca</option>
                                <option value="read">Sudah Dibaca</option>
                            </select>
                            <Button type="submit" variant="secondary">Filter</Button>
                        </form>
                    </CardContent>
                </Card>

                <Card>
                    <CardContent className="overflow-x-auto pt-6">
                        <table className="w-full text-left text-sm">
                            <thead>
                                <tr className="border-b text-muted-foreground">
                                    <th className="pb-3 pr-4">Penerima</th>
                                    <th className="pb-3 pr-4">Kategori</th>
                                    <th className="pb-3 pr-4">Pesan</th>
                                    <th className="pb-3 pr-4">Status</th>
                                    <th className="pb-3 pr-4">Waktu</th>
                                    <th className="pb-3 text-right">Aksi</th>
                                </tr>
                            </thead>
                            <tbody className="divide-y">
                                {notifications.data.map((row) => {
                                    const destinationLabel = formatDestinationLabel(row.target_route);

                                    return (
                                        <tr key={row.id} className="align-top">
                                            <td className="py-3 pr-4">
                                                <div className="font-medium">{row.user_name || 'Pengguna'}</div>
                                                <div className="text-xs text-muted-foreground">
                                                    {row.user_email || '-'}
                                                    {row.user_role ? ` · ${USER_GROUP_LABELS[row.user_role] || 'Pengguna'}` : ''}
                                                </div>
                                            </td>
                                            <td className="py-3 pr-4">
                                                <Badge variant="secondary">
                                                    {CATEGORY_LABELS[row.category] || row.category}
                                                </Badge>
                                            </td>
                                            <td className="py-3 pr-4">
                                                <div className="font-semibold">{row.title}</div>
                                                <div className="max-w-md text-xs text-muted-foreground">{row.body}</div>
                                                {destinationLabel && (
                                                    <div className="mt-1 text-[11px] text-primary">
                                                        Tujuan: {destinationLabel}
                                                    </div>
                                                )}
                                            </td>
                                            <td className="py-3 pr-4">
                                                <Badge variant={row.is_read ? 'outline' : 'default'}>
                                                    {row.is_read ? 'Dibaca' : 'Belum Dibaca'}
                                                </Badge>
                                            </td>
                                            <td className="py-3 pr-4 text-xs text-muted-foreground">
                                                {formatDate(row.created_at)}
                                            </td>
                                            <td className="py-3 text-right">
                                                <ConfirmActionDialog
                                                    title="Hapus Notifikasi"
                                                    description={`Hapus notifikasi "${row.title}" untuk ${row.user_name || 'pengguna ini'}?`}
                                                    actionLabel="Hapus"
                                                    triggerLabel="Hapus"
                                                    variant="destructive"
                                                    onConfirm={() => handleDelete(row)}
                                                />
                                            </td>
                                        </tr>
                                    );
                                })}
                                {notifications.data.length === 0 && (
                                    <tr>
                                        <td colSpan={6} className="py-8 text-center text-muted-foreground">
                                            Belum ada riwayat notifikasi.
                                        </td>
                                    </tr>
                                )}
                            </tbody>
                        </table>

                        <div className="mt-4">
                            <Pagination links={notifications.links} />
                        </div>
                    </CardContent>
                </Card>

                <Dialog open={isOpen} onOpenChange={setIsOpen}>
                    <DialogContent className="max-w-lg">
                        <DialogHeader>
                            <DialogTitle>Kirim Notifikasi</DialogTitle>
                            <DialogDescription>
                                Pesan akan langsung dikirim sebagai notifikasi ke ponsel penerima.
                            </DialogDescription>
                        </DialogHeader>
                        <form onSubmit={handleBroadcast} className="space-y-4">
                            <div className="grid gap-3 sm:grid-cols-2">
                                <div className="space-y-1.5">
                                    <Label htmlFor="notif-target-mode">Target Penerima *</Label>
                                    <select
                                        id="notif-target-mode"
                                        value={targetMode}
                                        onChange={(e) => setTargetMode(e.target.value as 'all' | 'role' | 'user')}
                                        className="h-9 w-full rounded-md border border-input bg-background px-3 text-sm"
                                    >
                                        <option value="all">Semua Pengguna</option>
                                        <option value="role">Kelompok Pengguna</option>
                                        <option value="user">Pengguna Tertentu</option>
                                    </select>
                                </div>
                                <div className="space-y-1.5">
                                    <Label htmlFor="notif-category">Kategori *</Label>
                                    <select
                                        id="notif-category"
                                        value={category}
                                        onChange={(e) => setCategory(e.target.value as 'promo' | 'system' | 'transaction')}
                                        className="h-9 w-full rounded-md border border-input bg-background px-3 text-sm"
                                    >
                                        <option value="promo">Promo &amp; Flash Sale</option>
                                        <option value="system">Info &amp; Pengumuman</option>
                                        <option value="transaction">Transaksi &amp; Pesanan</option>
                                    </select>
                                </div>
                            </div>

                            {targetMode === 'role' && (
                                <div className="space-y-1.5">
                                    <Label htmlFor="notif-target-role">Pilih Kelompok Pengguna *</Label>
                                    <select
                                        id="notif-target-role"
                                        value={targetRole}
                                        onChange={(e) => setTargetRole(e.target.value)}
                                        className="h-9 w-full rounded-md border border-input bg-background px-3 text-sm"
                                    >
                                        <option value="buyer">Pembeli</option>
                                        <option value="seller">Penjual UMK</option>
                                        <option value="assistant">Asisten UMK</option>
                                        <option value="ekspedisi">Mitra Ekspedisi</option>
                                        <option value="ojek">Driver Ojek</option>
                                    </select>
                                </div>
                            )}

                            {targetMode === 'user' && (
                                <div className="space-y-1.5">
                                    <Label htmlFor="notif-target-user">Pilih Pengguna *</Label>
                                    <Input
                                        id="notif-target-user-search"
                                        value={userQuery}
                                        onChange={(e) => handleUserQueryChange(e.target.value)}
                                        placeholder="Cari nama atau email penerima..."
                                    />
                                    <select
                                        id="notif-target-user"
                                        value={filteredUsers.length > 0 ? targetUserId : ''}
                                        onChange={(e) => setTargetUserId(e.target.value)}
                                        className="h-9 w-full rounded-md border border-input bg-background px-3 text-sm"
                                        required
                                    >
                                        {filteredUsers.length === 0 ? (
                                            <option value="" disabled>
                                                Pengguna tidak ditemukan
                                            </option>
                                        ) : (
                                            filteredUsers.map((u) => (
                                                <option key={u.id} value={u.id}>
                                                    {u.full_name || 'Pengguna'} — {u.email || 'Tanpa email'}
                                                </option>
                                            ))
                                        )}
                                    </select>
                                </div>
                            )}

                            <div className="space-y-1.5">
                                <Label htmlFor="notif-title">Judul Notifikasi *</Label>
                                <Input
                                    id="notif-title"
                                    value={title}
                                    onChange={(e) => setTitle(e.target.value)}
                                    placeholder="Contoh: Promo Spesial Akhir Bulan!"
                                    required
                                />
                            </div>

                            <div className="space-y-1.5">
                                <Label htmlFor="notif-body">Isi Pesan *</Label>
                                <textarea
                                    id="notif-body"
                                    value={body}
                                    onChange={(e) => setBody(e.target.value)}
                                    rows={3}
                                    className="w-full rounded-md border border-input bg-background px-3 py-2 text-sm"
                                    placeholder="Tulis pesan notifikasi untuk pengguna..."
                                    required
                                />
                            </div>

                            <div className="space-y-1.5">
                                <Label htmlFor="notif-route">Halaman Tujuan Saat Diketuk (Opsional)</Label>
                                <select
                                    id="notif-route"
                                    value={targetRoute}
                                    onChange={(e) => setTargetRoute(e.target.value)}
                                    className="h-9 w-full rounded-md border border-input bg-background px-3 text-sm"
                                >
                                    {DESTINATION_OPTIONS.map((option) => (
                                        <option key={option.label} value={option.value}>
                                            {option.label}
                                        </option>
                                    ))}
                                </select>
                            </div>

                            <DialogFooter>
                                <Button type="button" variant="outline" onClick={() => setIsOpen(false)}>
                                    Batal
                                </Button>
                                <Button
                                    type="submit"
                                    disabled={isSubmitting || (targetMode === 'user' && filteredUsers.length === 0)}
                                >
                                    {isSubmitting ? 'Mengirim...' : 'Kirim Sekarang'}
                                </Button>
                            </DialogFooter>
                        </form>
                    </DialogContent>
                </Dialog>
            </div>
        </>
    );
}
