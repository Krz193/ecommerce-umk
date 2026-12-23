<!DOCTYPE html>
<html lang="id">
<head>
    <meta charset="utf-8">
    <meta name="viewport" content="width=device-width, initial-scale=1">
    <title>{{ $store ? 'Dukung ' . $store->name . ' - Donasi UMK' : 'Donasi UMK' }}</title>
    <style>
        :root {
            color-scheme: light;
            --bg: #f8fafc;
            --card: #ffffff;
            --text: #0f172a;
            --muted: #64748b;
            --border: #e2e8f0;
            --primary: #0f766e;
            --primary-hover: #0d9488;
            --primary-soft: #f0fdfa;
        }
        * {
            box-sizing: border-box;
        }
        body {
            margin: 0;
            min-height: 100vh;
            font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif;
            background: linear-gradient(180deg, #f0fdfa 0%, var(--bg) 55%);
            color: var(--text);
            display: flex;
            align-items: center;
            justify-content: center;
            padding: 20px;
        }
        .card {
            width: 100%;
            max-width: 440px;
            background: var(--card);
            border: 1px solid var(--border);
            border-radius: 20px;
            padding: 28px 24px;
            box-shadow: 0 12px 32px rgba(15, 23, 42, 0.08);
            text-align: center;
        }
        .badge {
            display: inline-block;
            background: var(--primary-soft);
            color: var(--primary);
            font-size: 12px;
            font-weight: 600;
            padding: 5px 12px;
            border-radius: 999px;
            margin-bottom: 18px;
        }
        .logo-wrap {
            width: 84px;
            height: 84px;
            margin: 0 auto 14px;
            border-radius: 20px;
            overflow: hidden;
            background: var(--primary-soft);
            border: 1px solid var(--border);
            display: flex;
            align-items: center;
            justify-content: center;
        }
        .logo-wrap img {
            width: 100%;
            height: 100%;
            object-fit: cover;
            display: block;
        }
        .logo-fallback {
            font-size: 32px;
            font-weight: 700;
            color: var(--primary);
        }
        h1 {
            margin: 0;
            font-size: 22px;
            line-height: 1.3;
        }
        .location {
            margin: 6px 0 0;
            font-size: 13px;
            color: var(--muted);
        }
        .description {
            margin: 14px 0 0;
            font-size: 14px;
            line-height: 1.55;
            color: #334155;
        }
        .content-box {
            margin-top: 16px;
            padding: 12px 14px;
            border-radius: 12px;
            background: #f8fafc;
            border: 1px solid var(--border);
            text-align: left;
        }
        .content-label {
            font-size: 11px;
            font-weight: 600;
            color: var(--muted);
            text-transform: uppercase;
            letter-spacing: 0.04em;
        }
        .content-title {
            margin: 4px 0 0;
            font-size: 14px;
            font-weight: 600;
            color: var(--text);
        }
        .cta {
            margin-top: 22px;
            display: inline-flex;
            width: 100%;
            align-items: center;
            justify-content: center;
            padding: 14px 18px;
            border-radius: 12px;
            background: var(--primary);
            color: #ffffff;
            font-size: 15px;
            font-weight: 600;
            text-decoration: none;
            transition: background 0.15s ease;
        }
        .cta:hover {
            background: var(--primary-hover);
        }
        .secondary {
            margin-top: 10px;
            display: inline-block;
            font-size: 12px;
            color: var(--primary);
            text-decoration: none;
        }
        .secondary:hover {
            text-decoration: underline;
        }
        .hint {
            margin: 18px 0 0;
            font-size: 12px;
            line-height: 1.5;
            color: var(--muted);
        }
        .fallback-banner {
            margin-top: 16px;
            padding: 12px 14px;
            border-radius: 12px;
            background: #fffbeb;
            border: 1px solid #fcd34d;
            color: #92400e;
            font-size: 12px;
            line-height: 1.5;
            text-align: left;
        }
    </style>
</head>
<body>
    <main class="card">
        <span class="badge">Donasi Sukarela UMK</span>

        @if ($store)
            <div class="logo-wrap">
                @if (! empty($store->logo_url))
                    <img src="{{ $store->logo_url }}" alt="{{ $store->name }}">
                @else
                    <span class="logo-fallback">{{ strtoupper(substr($store->name, 0, 1)) }}</span>
                @endif
            </div>

            <h1>{{ $store->name }}</h1>

            @php
                $locationParts = array_filter([$store->city ?? null, $store->province ?? null]);
            @endphp
            @if (count($locationParts) > 0)
                <p class="location">{{ implode(', ', $locationParts) }}</p>
            @endif

            @if (! empty($store->description))
                <p class="description">{{ $store->description }}</p>
            @endif
        @else
            <div class="logo-wrap">
                <span class="logo-fallback">U</span>
            </div>
            <h1>Dukung Pelaku UMK</h1>
            <p class="description">
                Lanjutkan donasi Anda langsung melalui aplikasi UMK dengan pembayaran yang aman dan transparan.
            </p>
        @endif

        @if ($content)
            <div class="content-box">
                <div class="content-label">Terkait Konten</div>
                <p class="content-title">{{ $content->title }}</p>
            </div>
        @endif

        @if (! empty($isFallback))
            <div class="fallback-banner">
                Aplikasi UMK belum terpasang di perangkat ini. Pasang aplikasi UMK terlebih dahulu, lalu tekan tombol di bawah.
            </div>
        @endif

        <a id="open-app-btn" class="cta" href="{{ $appSchemeUrl }}">
            Buka di Aplikasi UMK
        </a>

        <a class="secondary" href="{{ $androidIntentUrl }}">
            Alternatif untuk Android
        </a>

        <p class="hint">
            Pastikan aplikasi UMK sudah terpasang di perangkat Anda untuk menyelesaikan donasi.
        </p>
    </main>

    <script>
        (function () {
            var btn = document.getElementById('open-app-btn');
            var intentUrl = @json($androidIntentUrl);
            var isFallback = @json((bool) ($isFallback ?? false));
            var isAndroid = /Android/i.test(navigator.userAgent || '');
            if (isAndroid) {
                if (btn) {
                    btn.setAttribute('href', intentUrl);
                }
                if (!isFallback) {
                    setTimeout(function () {
                        window.location.replace(intentUrl);
                    }, 150);
                }
            }
        })();
    </script>
</body>
</html>
