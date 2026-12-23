import { serve } from "https://deno.land/std@0.224.0/http/server.ts";
import { createClient, SupabaseClient } from "https://esm.sh/@supabase/supabase-js@2";
import { timingSafeEqual } from "../_shared/biteship.ts";
import { getCorsHeaders } from "../_shared/cors.ts";

const EXTERNAL_FETCH_TIMEOUT_MS = 10_000;
const APIFY_FETCH_TIMEOUT_MS = 45_000;
const APIFY_RUN_TIMEOUT_SECONDS = 40;
const DEFAULT_BATCH_LIMIT = 20;
const MIN_BATCH_LIMIT = 1;
const MAX_BATCH_LIMIT = 50;
const BATCH_CONCURRENCY = 5;

const UUID_REGEX =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const YOUTUBE_VIDEO_ID_REGEX = /^[A-Za-z0-9_-]{11}$/;
const YOUTUBE_HOSTS = new Set([
  "youtube.com",
  "www.youtube.com",
  "m.youtube.com",
  "music.youtube.com",
  "www.youtube-nocookie.com",
  "youtu.be",
]);

type SyncStatus = "synced" | "pending" | "failed" | "unsupported";
type SocialPlatform =
  | "instagram"
  | "tiktok"
  | "youtube"
  | "facebook"
  | "whatsapp"
  | "marketplace";
type ApifyPlatform = "instagram" | "tiktok" | "facebook";

interface StoreContentRow {
  id: string;
  store_id: string;
  social_platform: string;
  external_url: string;
  reach_count: number;
  likes_count: number;
  comments_count: number;
  shares_count: number;
  sync_status: string | null;
}

interface EngagementMetricsPatch {
  reach_count?: number;
  likes_count?: number;
  comments_count?: number;
  shares_count?: number;
}

interface ConnectorResult {
  sync_status: SyncStatus;
  sync_error: string | null;
  metrics: EngagementMetricsPatch;
  update_last_synced_at: boolean;
}

interface SyncItemResult {
  content_id: string;
  platform: string;
  sync_status: SyncStatus;
  sync_error: string | null;
  metrics: EngagementMetricsPatch;
  updated: boolean;
}

interface ApifyPlatformConfig {
  actorEnvKey: string;
  buildInput: (url: string) => Record<string, unknown>;
}

const APIFY_PLATFORMS: Record<ApifyPlatform, ApifyPlatformConfig> = {
  instagram: {
    actorEnvKey: "APIFY_INSTAGRAM_ACTOR_ID",
    buildInput: (url) => ({ directUrls: [url], resultsLimit: 1 }),
  },
  tiktok: {
    actorEnvKey: "APIFY_TIKTOK_ACTOR_ID",
    buildInput: (url) => ({ postURLs: [url], resultsPerPage: 1 }),
  },
  facebook: {
    actorEnvKey: "APIFY_FACEBOOK_ACTOR_ID",
    buildInput: (url) => ({ startUrls: [{ url }], resultsLimit: 1 }),
  },
};

function jsonResponse(req: Request, data: unknown, status = 200): Response {
  return new Response(JSON.stringify(data), {
    status,
    headers: {
      ...getCorsHeaders(req),
      "Content-Type": "application/json",
    },
  });
}

function clampBatchLimit(raw: unknown): number {
  if (raw === undefined || raw === null) {
    return DEFAULT_BATCH_LIMIT;
  }
  const parsed = Number(raw);
  if (!Number.isFinite(parsed)) {
    return DEFAULT_BATCH_LIMIT;
  }
  return Math.min(MAX_BATCH_LIMIT, Math.max(MIN_BATCH_LIMIT, Math.floor(parsed)));
}

function isValidHttpUrl(rawUrl: string): URL | null {
  try {
    const parsed = new URL(rawUrl.trim());
    if (parsed.protocol !== "http:" && parsed.protocol !== "https:") {
      return null;
    }
    return parsed;
  } catch {
    return null;
  }
}

function toNonNegativeInt(value: unknown): number | undefined {
  if (value === undefined || value === null || value === "") {
    return undefined;
  }
  const num = typeof value === "number" ? value : Number(value);
  if (!Number.isFinite(num) || num < 0) {
    return undefined;
  }
  return Math.floor(num);
}

function pickFirstMetric(
  record: Record<string, unknown>,
  keys: readonly string[],
): number | undefined {
  for (const key of keys) {
    const parsed = toNonNegativeInt(record[key]);
    if (parsed !== undefined) {
      return parsed;
    }
  }
  return undefined;
}

function parseYouTubeVideoId(rawUrl: string): string | null {
  const parsed = isValidHttpUrl(rawUrl);
  if (!parsed) {
    return null;
  }

  const host = parsed.hostname.toLowerCase();
  if (!YOUTUBE_HOSTS.has(host)) {
    return null;
  }

  let candidate: string | null = null;
  const segments = parsed.pathname.split("/").filter(Boolean);

  if (host === "youtu.be") {
    candidate = segments[0] ?? null;
  } else if (parsed.pathname === "/watch") {
    candidate = parsed.searchParams.get("v");
  } else if (
    (segments[0] === "shorts" || segments[0] === "embed") &&
    segments[1]
  ) {
    candidate = segments[1];
  }

  if (!candidate) {
    return null;
  }

  const trimmed = candidate.trim();
  return YOUTUBE_VIDEO_ID_REGEX.test(trimmed) ? trimmed : null;
}

async function syncYouTube(externalUrl: string): Promise<ConnectorResult> {
  const apiKey = Deno.env.get("YOUTUBE_API_KEY")?.trim() ?? "";
  if (!apiKey) {
    return {
      sync_status: "pending",
      sync_error: "Sinkronisasi otomatis YouTube belum diaktifkan oleh admin.",
      metrics: {},
      update_last_synced_at: false,
    };
  }

  const videoId = parseYouTubeVideoId(externalUrl);
  if (!videoId) {
    return {
      sync_status: "failed",
      sync_error: "Link video YouTube tidak valid. Pastikan link lengkap dan benar.",
      metrics: {},
      update_last_synced_at: false,
    };
  }

  const endpoint = new URL("https://www.googleapis.com/youtube/v3/videos");
  endpoint.searchParams.set("part", "statistics");
  endpoint.searchParams.set("id", videoId);
  endpoint.searchParams.set("key", apiKey);

  try {
    const response = await fetch(endpoint.toString(), {
      method: "GET",
      signal: AbortSignal.timeout(EXTERNAL_FETCH_TIMEOUT_MS),
    });

    if (!response.ok) {
      console.error(
        `[sync-content-engagement] YouTube API HTTP ${response.status} for videoId=${videoId}`,
      );
      let friendlyError =
        "Layanan sinkronisasi YouTube sedang mengalami gangguan. Coba lagi nanti.";
      if (response.status === 403) {
        friendlyError =
          "Kuota sinkronisasi YouTube harian telah habis. Coba lagi besok.";
      } else if (response.status === 400 || response.status === 401) {
        friendlyError =
          "Konfigurasi sinkronisasi YouTube perlu diperiksa oleh admin.";
      } else if (response.status === 429) {
        friendlyError =
          "Terlalu banyak permintaan sinkronisasi. Coba lagi beberapa saat lagi.";
      }
      return {
        sync_status: "failed",
        sync_error: friendlyError,
        metrics: {},
        update_last_synced_at: false,
      };
    }

    const payload = await response.json();
    const items = Array.isArray(payload?.items) ? payload.items : [];
    const stats = items[0]?.statistics;

    if (!stats || typeof stats !== "object") {
      return {
        sync_status: "failed",
        sync_error:
          "Video YouTube bersifat privat, dihapus, atau tidak ditemukan.",
        metrics: {},
        update_last_synced_at: false,
      };
    }

    const metrics: EngagementMetricsPatch = {};
    const reach = toNonNegativeInt(stats.viewCount);
    const likes = toNonNegativeInt(stats.likeCount);
    const comments = toNonNegativeInt(stats.commentCount);

    if (reach !== undefined) metrics.reach_count = reach;
    if (likes !== undefined) metrics.likes_count = likes;
    if (comments !== undefined) metrics.comments_count = comments;

    if (Object.keys(metrics).length === 0) {
      return {
        sync_status: "failed",
        sync_error:
          "Video YouTube bersifat privat, dihapus, atau tidak ditemukan.",
        metrics: {},
        update_last_synced_at: false,
      };
    }

    return {
      sync_status: "synced",
      sync_error: null,
      metrics,
      update_last_synced_at: true,
    };
  } catch (err) {
    const isTimeout = err instanceof Error && err.name === "TimeoutError";
    console.error(
      `[sync-content-engagement] YouTube fetch error for videoId=${videoId}:`,
      err instanceof Error ? err.message : "Unknown error",
    );
    return {
      sync_status: "failed",
      sync_error: isTimeout
        ? "Sinkronisasi YouTube membutuhkan waktu terlalu lama. Silakan coba lagi."
        : "Tidak dapat terhubung ke layanan sinkronisasi YouTube. Coba lagi nanti.",
      metrics: {},
      update_last_synced_at: false,
    };
  }
}

function extractApifyMetrics(
  item: Record<string, unknown>,
): EngagementMetricsPatch {
  const metrics: EngagementMetricsPatch = {};

  const reach = pickFirstMetric(item, [
    "reach",
    "views",
    "playCount",
    "videoViewCount",
  ]);
  const likes = pickFirstMetric(item, ["likes", "likesCount", "diggCount"]);
  const comments = pickFirstMetric(item, [
    "comments",
    "commentsCount",
    "commentCount",
  ]);
  const shares = pickFirstMetric(item, [
    "shares",
    "shareCount",
    "sharesCount",
  ]);

  if (reach !== undefined) metrics.reach_count = reach;
  if (likes !== undefined) metrics.likes_count = likes;
  if (comments !== undefined) metrics.comments_count = comments;
  if (shares !== undefined) metrics.shares_count = shares;

  return metrics;
}

function formatPlatformLabel(platform: ApifyPlatform): string {
  switch (platform) {
    case "instagram":
      return "Instagram";
    case "tiktok":
      return "TikTok";
    case "facebook":
      return "Facebook";
  }
}

async function syncApifyPlatform(
  platform: ApifyPlatform,
  externalUrl: string,
): Promise<ConnectorResult> {
  const label = formatPlatformLabel(platform);
  const config = APIFY_PLATFORMS[platform];
  const token = Deno.env.get("APIFY_API_TOKEN")?.trim() ?? "";
  const actorId = Deno.env.get(config.actorEnvKey)?.trim() ?? "";

  if (!token || !actorId) {
    return {
      sync_status: "pending",
      sync_error: `Sinkronisasi otomatis ${label} belum diaktifkan oleh admin.`,
      metrics: {},
      update_last_synced_at: false,
    };
  }

  const parsedUrl = isValidHttpUrl(externalUrl);
  if (!parsedUrl) {
    return {
      sync_status: "failed",
      sync_error: `Link konten ${label} tidak valid. Pastikan link lengkap dan benar.`,
      metrics: {},
      update_last_synced_at: false,
    };
  }

  const endpoint =
    `https://api.apify.com/v2/acts/${encodeURIComponent(actorId)}/run-sync-get-dataset-items?token=${encodeURIComponent(token)}&timeout=${APIFY_RUN_TIMEOUT_SECONDS}`;

  try {
    const response = await fetch(endpoint, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify(config.buildInput(parsedUrl.toString())),
      signal: AbortSignal.timeout(APIFY_FETCH_TIMEOUT_MS),
    });

    if (!response.ok) {
      console.error(
        `[sync-content-engagement] Apify HTTP ${response.status} for platform=${platform}`,
      );
      let friendlyError =
        `Layanan sinkronisasi ${label} sedang mengalami gangguan. Coba lagi nanti.`;
      if (response.status === 402) {
        friendlyError =
          "Kuota sinkronisasi otomatis bulan ini telah habis. Silakan hubungi admin.";
      } else if (response.status === 429) {
        friendlyError =
          "Terlalu banyak permintaan sinkronisasi. Coba lagi beberapa saat lagi.";
      } else if (response.status === 401 || response.status === 403) {
        friendlyError =
          `Konfigurasi sinkronisasi ${label} perlu diperiksa oleh admin.`;
      }
      return {
        sync_status: "failed",
        sync_error: friendlyError,
        metrics: {},
        update_last_synced_at: false,
      };
    }

    const items = await response.json();
    const firstItem = Array.isArray(items) && items.length > 0 ? items[0] : null;
    const postUnavailableError =
      "Postingan bersifat privat, dihapus, atau tidak ditemukan. Pastikan link dapat diakses publik.";
    if (!firstItem || typeof firstItem !== "object") {
      return {
        sync_status: "failed",
        sync_error: postUnavailableError,
        metrics: {},
        update_last_synced_at: false,
      };
    }

    const itemRecord = firstItem as Record<string, unknown>;
    if ("error" in itemRecord || "errorDescription" in itemRecord) {
      return {
        sync_status: "failed",
        sync_error: postUnavailableError,
        metrics: {},
        update_last_synced_at: false,
      };
    }

    const metrics = extractApifyMetrics(itemRecord);
    if (Object.keys(metrics).length === 0) {
      return {
        sync_status: "failed",
        sync_error: postUnavailableError,
        metrics: {},
        update_last_synced_at: false,
      };
    }

    return {
      sync_status: "synced",
      sync_error: null,
      metrics,
      update_last_synced_at: true,
    };
  } catch (err) {
    const isTimeout = err instanceof Error && err.name === "TimeoutError";
    console.error(
      `[sync-content-engagement] Apify fetch error for platform=${platform}:`,
      err instanceof Error ? err.message : "Unknown error",
    );
    return {
      sync_status: "failed",
      sync_error: isTimeout
        ? `Sinkronisasi ${label} membutuhkan waktu terlalu lama. Silakan coba lagi.`
        : `Tidak dapat terhubung ke layanan sinkronisasi ${label}. Coba lagi nanti.`,
      metrics: {},
      update_last_synced_at: false,
    };
  }
}

async function runConnector(content: StoreContentRow): Promise<ConnectorResult> {
  const platform = (content.social_platform ?? "").trim().toLowerCase() as SocialPlatform;

  switch (platform) {
    case "youtube":
      return await syncYouTube(content.external_url);
    case "instagram":
    case "tiktok":
    case "facebook":
      return await syncApifyPlatform(platform, content.external_url);
    case "whatsapp":
    case "marketplace":
      return {
        sync_status: "unsupported",
        sync_error: "Platform ini tidak mendukung penarikan statistik otomatis.",
        metrics: {},
        update_last_synced_at: true,
      };
    default:
      return {
        sync_status: "unsupported",
        sync_error: "Platform ini tidak mendukung penarikan statistik otomatis.",
        metrics: {},
        update_last_synced_at: true,
      };
  }
}

async function syncSingleContent(
  supabaseAdmin: SupabaseClient,
  content: StoreContentRow,
): Promise<SyncItemResult> {
  const result = await runConnector(content);
  const nowIso = new Date().toISOString();

  const updatePayload: Record<string, unknown> = {
    sync_status: result.sync_status,
    sync_error: result.sync_error,
    updated_at: nowIso,
  };

  if (result.update_last_synced_at) {
    updatePayload.last_synced_at = nowIso;
  }

  // Only overwrite metric columns on a successful sync, never on failed/pending/unsupported.
  if (result.sync_status === "synced") {
    if (result.metrics.reach_count !== undefined) {
      updatePayload.reach_count = result.metrics.reach_count;
    }
    if (result.metrics.likes_count !== undefined) {
      updatePayload.likes_count = result.metrics.likes_count;
    }
    if (result.metrics.comments_count !== undefined) {
      updatePayload.comments_count = result.metrics.comments_count;
    }
    if (result.metrics.shares_count !== undefined) {
      updatePayload.shares_count = result.metrics.shares_count;
    }
  }

  const { error: updateError } = await supabaseAdmin
    .from("store_contents")
    .update(updatePayload)
    .eq("id", content.id);

  if (updateError) {
    console.error(
      `[sync-content-engagement] DB update failed for content_id=${content.id}:`,
      updateError.message,
    );
    return {
      content_id: content.id,
      platform: content.social_platform,
      sync_status: "failed",
      sync_error: "Gagal menyimpan hasil sinkronisasi",
      metrics: {},
      updated: false,
    };
  }

  return {
    content_id: content.id,
    platform: content.social_platform,
    sync_status: result.sync_status,
    sync_error: result.sync_error,
    metrics: result.sync_status === "synced" ? result.metrics : {},
    updated: true,
  };
}

async function runWithConcurrency<T, R>(
  items: T[],
  limit: number,
  worker: (item: T) => Promise<R>,
): Promise<R[]> {
  const results = new Array<R>(items.length);
  let nextIndex = 0;

  const runners = Array.from(
    { length: Math.min(limit, items.length) },
    async () => {
      while (nextIndex < items.length) {
        const current = nextIndex++;
        results[current] = await worker(items[current]);
      }
    },
  );

  await Promise.all(runners);
  return results;
}

async function canAccessStoreContent(
  supabaseAdmin: SupabaseClient,
  userId: string,
  storeId: string,
): Promise<boolean> {
  const [{ data: ownedStore, error: ownerErr }, { data: assistantRow, error: assistantErr }] =
    await Promise.all([
      supabaseAdmin
        .from("stores")
        .select("id")
        .eq("id", storeId)
        .eq("owner_id", userId)
        .maybeSingle(),
      supabaseAdmin
        .from("store_assistants")
        .select("id")
        .eq("store_id", storeId)
        .eq("user_id", userId)
        .maybeSingle(),
    ]);

  if (ownerErr) {
    console.error("[sync-content-engagement] Owner check error:", ownerErr.message);
  }
  if (assistantErr) {
    console.error("[sync-content-engagement] Assistant check error:", assistantErr.message);
  }

  return Boolean(ownedStore || assistantRow);
}

serve(async (req) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: getCorsHeaders(req) });
  }

  if (req.method !== "POST") {
    return jsonResponse(req, { error: "Method not allowed" }, 405);
  }

  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const supabaseAnonKey = Deno.env.get("SUPABASE_ANON_KEY");
  const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");

  if (!supabaseUrl || !supabaseAnonKey || !serviceRoleKey) {
    console.error("[sync-content-engagement] Missing Supabase environment configuration");
    return jsonResponse(req, { error: "Server configuration missing" }, 500);
  }

  // Dual auth: valid x-cron-secret OR valid user JWT.
  const expectedCronSecret = Deno.env.get("CRON_SECRET")?.trim() ?? "";
  const providedCronSecret = req.headers.get("x-cron-secret")?.trim() ?? "";
  const isCron = Boolean(
    expectedCronSecret &&
      providedCronSecret &&
      timingSafeEqual(providedCronSecret, expectedCronSecret),
  );

  const supabaseAdmin = createClient(supabaseUrl, serviceRoleKey);
  let userId: string | null = null;
  let isAdmin = false;

  if (!isCron) {
    const authHeader = req.headers.get("Authorization") ?? "";
    if (!authHeader) {
      return jsonResponse(req, { error: "Unauthorized" }, 401);
    }

    const supabaseUser = createClient(supabaseUrl, supabaseAnonKey, {
      global: { headers: { Authorization: authHeader } },
    });

    const {
      data: { user },
      error: authError,
    } = await supabaseUser.auth.getUser();

    if (authError || !user) {
      return jsonResponse(req, { error: "Unauthorized" }, 401);
    }

    userId = user.id;

    const { data: userRow, error: roleError } = await supabaseAdmin
      .from("users")
      .select("role")
      .eq("id", user.id)
      .maybeSingle();

    if (roleError) {
      console.error("[sync-content-engagement] Role lookup error:", roleError.message);
      return jsonResponse(req, { error: "Gagal memverifikasi hak akses" }, 500);
    }

    isAdmin = userRow?.role === "admin";
  }

  let body: Record<string, unknown>;
  try {
    body = await req.json();
  } catch {
    return jsonResponse(req, { error: "Payload JSON tidak valid" }, 400);
  }

  if (!body || typeof body !== "object") {
    return jsonResponse(req, { error: "Payload JSON tidak valid" }, 400);
  }

  try {
    // Batch mode: strictly cron or admin only.
    if (body.batch === true) {
      if (!isCron && !isAdmin) {
        return jsonResponse(req, { error: "Forbidden" }, 403);
      }

      const limit = clampBatchLimit(body.limit);
      const { data: rows, error: listError } = await supabaseAdmin
        .from("store_contents")
        .select(
          "id, store_id, social_platform, external_url, reach_count, likes_count, comments_count, shares_count, sync_status",
        )
        .or("sync_status.is.null,sync_status.neq.unsupported")
        .order("last_synced_at", { ascending: true, nullsFirst: true })
        .limit(limit);

      if (listError) {
        console.error("[sync-content-engagement] Batch query error:", listError.message);
        return jsonResponse(req, { error: "Gagal memuat daftar konten" }, 500);
      }

      const items = (rows ?? []) as StoreContentRow[];
      const results = await runWithConcurrency(
        items,
        BATCH_CONCURRENCY,
        (item) => syncSingleContent(supabaseAdmin, item),
      );

      const summary = {
        synced: 0,
        pending: 0,
        failed: 0,
        unsupported: 0,
      };
      for (const r of results) {
        summary[r.sync_status]++;
      }

      return jsonResponse(req, {
        success: true,
        mode: "batch",
        requested_limit: limit,
        processed: results.length,
        summary,
        results,
      });
    }

    // Single-item mode: cron, admin, store owner, or assigned store assistant.
    const contentId = typeof body.content_id === "string"
      ? body.content_id.trim()
      : "";

    if (!contentId || !UUID_REGEX.test(contentId)) {
      return jsonResponse(
        req,
        { error: "content_id wajib berupa UUID yang valid" },
        400,
      );
    }

    const { data: content, error: fetchError } = await supabaseAdmin
      .from("store_contents")
      .select(
        "id, store_id, social_platform, external_url, reach_count, likes_count, comments_count, shares_count, sync_status",
      )
      .eq("id", contentId)
      .maybeSingle();

    if (fetchError) {
      console.error("[sync-content-engagement] Content fetch error:", fetchError.message);
      return jsonResponse(req, { error: "Gagal memuat data konten" }, 500);
    }

    if (!content) {
      return jsonResponse(req, { error: "Konten tidak ditemukan" }, 404);
    }

    if (!isCron && !isAdmin) {
      const allowed = await canAccessStoreContent(
        supabaseAdmin,
        userId!,
        content.store_id,
      );
      if (!allowed) {
        return jsonResponse(req, { error: "Forbidden" }, 403);
      }
    }

    const result = await syncSingleContent(supabaseAdmin, content as StoreContentRow);
    if (!result.updated) {
      return jsonResponse(
        req,
        {
          success: false,
          mode: "single",
          error: result.sync_error ?? "Gagal menyimpan hasil sinkronisasi",
        },
        500,
      );
    }

    return jsonResponse(req, {
      success: true,
      mode: "single",
      result,
    });
  } catch (err) {
    console.error(
      "[sync-content-engagement] Unexpected error:",
      err instanceof Error ? err.message : "Unknown error",
    );
    return jsonResponse(req, { error: "Internal server error" }, 500);
  }
});
