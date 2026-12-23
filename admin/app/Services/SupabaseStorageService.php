<?php

namespace App\Services;

use Illuminate\Http\UploadedFile;
use Illuminate\Support\Facades\Http;
use Illuminate\Support\Str;
use RuntimeException;
use Throwable;

class SupabaseStorageService
{
    private const MAX_DIMENSION = 1600;

    private const QUALITY = 78;

    public function compressAndUploadImage(UploadedFile $file, string $folder): string
    {
        $baseUrl = rtrim((string) config('services.supabase.url'), '/');
        $serviceRoleKey = (string) config('services.supabase.service_role_key');
        $bucket = trim((string) config('services.supabase.disbursement_bucket', 'donation-disbursements'), '/');

        if ($baseUrl === '' || $serviceRoleKey === '' || $bucket === '') {
            throw new RuntimeException('Konfigurasi Supabase Storage belum lengkap.');
        }

        $safeFolder = trim($folder, '/');
        [$bytes, $mimeType, $extension] = $this->compressImageWithFallback($file);

        $filename = Str::uuid()->toString().'.'.$extension;
        $path = $safeFolder !== '' ? "{$safeFolder}/{$filename}" : $filename;
        $uploadUrl = "{$baseUrl}/storage/v1/object/{$bucket}/{$path}";

        $response = Http::timeout(10)
            ->retry(2, 200)
            ->withHeaders([
                'Authorization' => "Bearer {$serviceRoleKey}",
                'apikey' => $serviceRoleKey,
                'x-upsert' => 'false',
            ])
            ->withBody($bytes, $mimeType)
            ->post($uploadUrl);

        if (! $response->successful()) {
            throw new RuntimeException("Gagal mengunggah file ke Supabase Storage (HTTP {$response->status()}).");
        }

        return "{$baseUrl}/storage/v1/object/public/{$bucket}/{$path}";
    }

    public function deleteByPublicUrl(string $publicUrl): void
    {
        $baseUrl = rtrim((string) config('services.supabase.url'), '/');
        $serviceRoleKey = (string) config('services.supabase.service_role_key');
        $bucket = trim((string) config('services.supabase.disbursement_bucket', 'donation-disbursements'), '/');

        if ($baseUrl === '' || $serviceRoleKey === '' || $bucket === '') {
            return;
        }

        $prefix = "{$baseUrl}/storage/v1/object/public/{$bucket}/";
        if (! str_starts_with($publicUrl, $prefix)) {
            return;
        }

        $path = ltrim(substr($publicUrl, strlen($prefix)), '/');
        if ($path === '') {
            return;
        }

        try {
            Http::timeout(5)
                ->withHeaders([
                    'Authorization' => "Bearer {$serviceRoleKey}",
                    'apikey' => $serviceRoleKey,
                ])
                ->delete("{$baseUrl}/storage/v1/object/{$bucket}/{$path}");
        } catch (Throwable) {
            // Best-effort cleanup; ignore failures.
        }
    }

    /**
     * @return array{0: string, 1: string, 2: string} [bytes, mimeType, extension]
     */
    private function compressImageWithFallback(UploadedFile $file): array
    {
        $originalBytes = file_get_contents($file->getRealPath());
        if ($originalBytes === false) {
            throw new RuntimeException('Gagal membaca file gambar yang diunggah.');
        }

        $originalMime = $file->getMimeType() ?: 'application/octet-stream';
        $originalExt = match ($originalMime) {
            'image/jpeg' => 'jpg',
            'image/png' => 'png',
            'image/webp' => 'webp',
            default => strtolower($file->getClientOriginalExtension() ?: 'bin'),
        };

        if (! extension_loaded('gd')) {
            return [$originalBytes, $originalMime, $originalExt];
        }

        $source = @match ($originalMime) {
            'image/jpeg' => function_exists('imagecreatefromjpeg') ? imagecreatefromjpeg($file->getRealPath()) : false,
            'image/png' => function_exists('imagecreatefrompng') ? imagecreatefrompng($file->getRealPath()) : false,
            'image/webp' => function_exists('imagecreatefromwebp') ? imagecreatefromwebp($file->getRealPath()) : false,
            default => false,
        };

        if (! $source) {
            return [$originalBytes, $originalMime, $originalExt];
        }

        $width = imagesx($source);
        $height = imagesy($source);
        $target = $source;

        if ($width > self::MAX_DIMENSION || $height > self::MAX_DIMENSION) {
            $scale = min(self::MAX_DIMENSION / $width, self::MAX_DIMENSION / $height);
            $newWidth = max(1, (int) round($width * $scale));
            $newHeight = max(1, (int) round($height * $scale));

            $resized = imagecreatetruecolor($newWidth, $newHeight);
            if ($resized !== false) {
                imagealphablending($resized, false);
                imagesavealpha($resized, true);
                imagecopyresampled($resized, $source, 0, 0, 0, 0, $newWidth, $newHeight, $width, $height);
                $target = $resized;
            }
        } elseif ($originalMime === 'image/png') {
            imagepalettetotruecolor($target);
            imagealphablending($target, true);
            imagesavealpha($target, true);
        }

        $encoded = false;
        $mimeType = 'image/webp';
        $extension = 'webp';

        ob_start();
        if (function_exists('imagewebp')) {
            $encoded = imagewebp($target, null, self::QUALITY);
        } else {
            $mimeType = 'image/jpeg';
            $extension = 'jpg';
            $encoded = function_exists('imagejpeg') ? imagejpeg($target, null, self::QUALITY) : false;
        }
        $output = ob_get_clean();

        if ($target !== $source) {
            imagedestroy($target);
        }
        imagedestroy($source);

        if (! $encoded || $output === false || $output === '') {
            return [$originalBytes, $originalMime, $originalExt];
        }

        return [$output, $mimeType, $extension];
    }
}
