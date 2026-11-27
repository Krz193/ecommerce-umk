export interface ServiceAccountCredentials {
  project_id: string;
  client_email: string;
  private_key: string;
}

export interface NotificationRecord {
  id: string;
  user_id: string;
  title: string;
  body: string;
  category?: string | null;
  type?: string | null;
  target_route?: string | null;
}

export interface FcmMessagePayload {
  message: {
    token: string;
    notification: {
      title: string;
      body: string;
    };
    data: Record<string, string>;
    android: {
      priority: "HIGH";
      notification: {
        channel_id: string;
      };
    };
  };
}

export interface SendFcmResult {
  ok: boolean;
  status: number;
  invalidToken: boolean;
  errorMessage?: string;
}

const FCM_SCOPE = "https://www.googleapis.com/auth/firebase.messaging";
const OAUTH_TOKEN_URL = "https://oauth2.googleapis.com/token";
const UUID_RE =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const MAX_NOTIFICATION_IDS = 1000;
const MAX_BODY_LENGTH = 1000;
const RETRYABLE_STATUSES = new Set([429, 500, 503]);
const RETRY_DELAYS_MS = [500, 1000];

let cachedAccessToken: string | null = null;
let cachedAccessTokenExpiryMs = 0;
let cachedClientEmail: string | null = null;

export function resetAccessTokenCache(): void {
  cachedAccessToken = null;
  cachedAccessTokenExpiryMs = 0;
  cachedClientEmail = null;
}

export function parseServiceAccount(raw: string): ServiceAccountCredentials {
  if (!raw || !raw.trim()) {
    throw new Error("Missing FCM_SERVICE_ACCOUNT_JSON");
  }
  const parsed = JSON.parse(raw) as Record<string, unknown>;
  const projectId = typeof parsed.project_id === "string"
    ? parsed.project_id.trim()
    : "";
  const clientEmail = typeof parsed.client_email === "string"
    ? parsed.client_email.trim()
    : "";
  const privateKey = typeof parsed.private_key === "string"
    ? parsed.private_key.replace(/\\n/g, "\n").trim()
    : "";

  if (!projectId || !clientEmail || !privateKey) {
    throw new Error(
      "Service account JSON must contain project_id, client_email, and private_key",
    );
  }

  return {
    project_id: projectId,
    client_email: clientEmail,
    private_key: privateKey,
  };
}

function base64UrlEncode(input: Uint8Array): string {
  let binary = "";
  for (let i = 0; i < input.length; i++) {
    binary += String.fromCharCode(input[i]);
  }
  return btoa(binary)
    .replace(/\+/g, "-")
    .replace(/\//g, "_")
    .replace(/=+$/, "");
}

function base64UrlEncodeJson(value: unknown): string {
  return base64UrlEncode(new TextEncoder().encode(JSON.stringify(value)));
}

function pemToPkcs8Bytes(pem: string): ArrayBuffer {
  const cleaned = pem
    .replace(/-----BEGIN PRIVATE KEY-----/g, "")
    .replace(/-----END PRIVATE KEY-----/g, "")
    .replace(/\s+/g, "");
  const binary = atob(cleaned);
  const bytes = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i++) {
    bytes[i] = binary.charCodeAt(i);
  }
  return bytes.buffer;
}

export async function createServiceAccountJwt(
  sa: ServiceAccountCredentials,
  nowSec: number = Math.floor(Date.now() / 1000),
): Promise<string> {
  const header = base64UrlEncodeJson({ alg: "RS256", typ: "JWT" });
  const claims = base64UrlEncodeJson({
    iss: sa.client_email,
    scope: FCM_SCOPE,
    aud: OAUTH_TOKEN_URL,
    iat: nowSec,
    exp: nowSec + 3600,
  });

  const signingInput = `${header}.${claims}`;
  const key = await crypto.subtle.importKey(
    "pkcs8",
    pemToPkcs8Bytes(sa.private_key),
    { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const signature = await crypto.subtle.sign(
    "RSASSA-PKCS1-v1_5",
    key,
    new TextEncoder().encode(signingInput),
  );

  return `${signingInput}.${base64UrlEncode(new Uint8Array(signature))}`;
}

export async function getAccessToken(
  sa: ServiceAccountCredentials,
  fetchFn: typeof fetch = fetch,
  nowMs: number = Date.now(),
): Promise<string> {
  if (
    cachedAccessToken &&
    cachedClientEmail === sa.client_email &&
    nowMs < cachedAccessTokenExpiryMs - 300_000
  ) {
    return cachedAccessToken;
  }

  const assertion = await createServiceAccountJwt(sa, Math.floor(nowMs / 1000));
  const body = new URLSearchParams({
    grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer",
    assertion,
  });

  const resp = await fetchFn(OAUTH_TOKEN_URL, {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: body.toString(),
    signal: AbortSignal.timeout(10_000),
  });

  if (!resp.ok) {
    throw new Error(`OAuth token request failed with status ${resp.status}`);
  }

  const json = await resp.json() as {
    access_token?: string;
    expires_in?: number;
  };
  if (!json.access_token) {
    throw new Error("OAuth response missing access_token");
  }

  const expiresInSec = typeof json.expires_in === "number"
    ? json.expires_in
    : 3600;
  cachedAccessToken = json.access_token;
  cachedAccessTokenExpiryMs = nowMs + expiresInSec * 1000;
  cachedClientEmail = sa.client_email;
  return cachedAccessToken;
}

export function parseNotificationIds(body: unknown): string[] {
  if (!body || typeof body !== "object") {
    throw new Error("Request body must be a JSON object");
  }
  const rawIds = (body as Record<string, unknown>).notification_ids;
  if (!Array.isArray(rawIds) || rawIds.length === 0) {
    throw new Error("notification_ids must be a non-empty array");
  }
  if (rawIds.length > MAX_NOTIFICATION_IDS) {
    throw new Error(`notification_ids exceeds max of ${MAX_NOTIFICATION_IDS}`);
  }

  const seen = new Set<string>();
  for (const item of rawIds) {
    if (typeof item !== "string" || !UUID_RE.test(item.trim())) {
      throw new Error("notification_ids contains an invalid UUID");
    }
    seen.add(item.trim().toLowerCase());
  }
  return Array.from(seen);
}

export function buildFcmMessage(
  notification: NotificationRecord,
  token: string,
): FcmMessagePayload {
  const rawBody = String(notification.body ?? "");
  const body = rawBody.length > MAX_BODY_LENGTH
    ? rawBody.slice(0, MAX_BODY_LENGTH)
    : rawBody;

  return {
    message: {
      token,
      notification: {
        title: String(notification.title ?? ""),
        body,
      },
      data: {
        notification_id: String(notification.id),
        target_route: notification.target_route
          ? String(notification.target_route)
          : "",
        category: notification.category
          ? String(notification.category)
          : "system",
        type: notification.type ? String(notification.type) : "general",
      },
      android: {
        priority: "HIGH",
        notification: {
          channel_id: "high_importance",
        },
      },
    },
  };
}

export function isInvalidTokenResponse(status: number, body: unknown): boolean {
  if (status === 404) {
    return true;
  }
  if (!body || typeof body !== "object") {
    return false;
  }
  const err = (body as Record<string, unknown>).error;
  if (!err || typeof err !== "object") {
    return false;
  }
  const errObj = err as Record<string, unknown>;
  const details = errObj.details;
  if (Array.isArray(details)) {
    for (const detail of details) {
      if (
        detail &&
        typeof detail === "object" &&
        (detail as Record<string, unknown>).errorCode === "UNREGISTERED"
      ) {
        return true;
      }
    }
  }
  if (status === 400 && errObj.status === "INVALID_ARGUMENT") {
    const msg = typeof errObj.message === "string" ? errObj.message : "";
    if (/registration token/i.test(msg)) {
      return true;
    }
  }
  return false;
}

export async function sendFcm(
  accessToken: string,
  projectId: string,
  payload: FcmMessagePayload,
  fetchFn: typeof fetch = fetch,
  sleepFn: (ms: number) => Promise<void> = (ms) =>
    new Promise((r) => setTimeout(r, ms)),
): Promise<SendFcmResult> {
  const url =
    `https://fcm.googleapis.com/v1/projects/${projectId}/messages:send`;

  for (let attempt = 0; attempt <= RETRY_DELAYS_MS.length; attempt++) {
    let resp: Response;
    try {
      resp = await fetchFn(url, {
        method: "POST",
        headers: {
          Authorization: `Bearer ${accessToken}`,
          "Content-Type": "application/json",
        },
        body: JSON.stringify(payload),
        signal: AbortSignal.timeout(10_000),
      });
    } catch (err) {
      if (attempt < RETRY_DELAYS_MS.length) {
        await sleepFn(RETRY_DELAYS_MS[attempt]);
        continue;
      }
      return {
        ok: false,
        status: 0,
        invalidToken: false,
        errorMessage: err instanceof Error ? err.message : "Network error",
      };
    }

    if (resp.ok) {
      await resp.body?.cancel();
      return { ok: true, status: resp.status, invalidToken: false };
    }

    let parsedBody: unknown = null;
    try {
      parsedBody = await resp.json();
    } catch {
      parsedBody = null;
    }

    if (
      RETRYABLE_STATUSES.has(resp.status) &&
      attempt < RETRY_DELAYS_MS.length
    ) {
      await sleepFn(RETRY_DELAYS_MS[attempt]);
      continue;
    }

    const invalidToken = isInvalidTokenResponse(resp.status, parsedBody);
    const errMsg = parsedBody &&
        typeof parsedBody === "object" &&
        (parsedBody as Record<string, unknown>).error &&
        typeof (parsedBody as Record<string, unknown>).error === "object"
      ? String(
        ((parsedBody as Record<string, unknown>).error as Record<
          string,
          unknown
        >).message ?? `HTTP ${resp.status}`,
      )
      : `HTTP ${resp.status}`;

    return {
      ok: false,
      status: resp.status,
      invalidToken,
      errorMessage: errMsg,
    };
  }

  return { ok: false, status: 0, invalidToken: false, errorMessage: "Failed" };
}
