import {
  assertEquals,
  assertRejects,
  assertThrows,
} from "https://deno.land/std@0.224.0/assert/mod.ts";
import {
  buildFcmMessage,
  createServiceAccountJwt,
  getAccessToken,
  isInvalidTokenResponse,
  parseNotificationIds,
  parseServiceAccount,
  resetAccessTokenCache,
  sendFcm,
} from "./fcm.ts";

function toPemPkcs8(pkcs8: ArrayBuffer): string {
  const bytes = new Uint8Array(pkcs8);
  let binary = "";
  for (const b of bytes) binary += String.fromCharCode(b);
  const b64 = btoa(binary);
  const lines = b64.match(/.{1,64}/g)?.join("\n") ?? b64;
  return `-----BEGIN PRIVATE KEY-----\n${lines}\n-----END PRIVATE KEY-----`;
}

function base64UrlToUint8Array(b64u: string): Uint8Array {
  const padded = b64u.replace(/-/g, "+").replace(/_/g, "/") +
    "=".repeat((4 - (b64u.length % 4)) % 4);
  const binary = atob(padded);
  const bytes = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i++) {
    bytes[i] = binary.charCodeAt(i);
  }
  return bytes;
}

Deno.test("parseServiceAccount validates required fields and unescapes newlines", () => {
  const sa = parseServiceAccount(JSON.stringify({
    project_id: "umk-proj",
    client_email: "bot@umk-proj.iam.gserviceaccount.com",
    private_key: "-----BEGIN PRIVATE KEY-----\\nABC\\n-----END PRIVATE KEY-----",
  }));
  assertEquals(sa.project_id, "umk-proj");
  assertEquals(
    sa.private_key,
    "-----BEGIN PRIVATE KEY-----\nABC\n-----END PRIVATE KEY-----",
  );

  assertThrows(() => parseServiceAccount("{}"));
  assertThrows(() => parseServiceAccount(""));
});

Deno.test("createServiceAccountJwt produces verifiable RS256 JWT with expected claims", async () => {
  const keyPair = await crypto.subtle.generateKey(
    {
      name: "RSASSA-PKCS1-v1_5",
      modulusLength: 2048,
      publicExponent: new Uint8Array([1, 0, 1]),
      hash: "SHA-256",
    },
    true,
    ["sign", "verify"],
  );
  const pkcs8 = await crypto.subtle.exportKey("pkcs8", keyPair.privateKey);
  const sa = {
    project_id: "umk-proj",
    client_email: "fcm@umk-proj.iam.gserviceaccount.com",
    private_key: toPemPkcs8(pkcs8),
  };

  const now = 1_700_000_000;
  const jwt = await createServiceAccountJwt(sa, now);
  const parts = jwt.split(".");
  assertEquals(parts.length, 3);

  const header = JSON.parse(
    new TextDecoder().decode(base64UrlToUint8Array(parts[0])),
  );
  const claims = JSON.parse(
    new TextDecoder().decode(base64UrlToUint8Array(parts[1])),
  );

  assertEquals(header, { alg: "RS256", typ: "JWT" });
  assertEquals(claims.iss, sa.client_email);
  assertEquals(
    claims.scope,
    "https://www.googleapis.com/auth/firebase.messaging",
  );
  assertEquals(claims.aud, "https://oauth2.googleapis.com/token");
  assertEquals(claims.iat, now);
  assertEquals(claims.exp, now + 3600);

  const sigBytes = base64UrlToUint8Array(parts[2]);
  const signingInput = new TextEncoder().encode(`${parts[0]}.${parts[1]}`);
  const valid = await crypto.subtle.verify(
    "RSASSA-PKCS1-v1_5",
    keyPair.publicKey,
    sigBytes.slice().buffer,
    signingInput,
  );
  assertEquals(valid, true);
});

Deno.test("getAccessToken caches token until 5 minutes before expiry", async () => {
  resetAccessTokenCache();
  const keyPair = await crypto.subtle.generateKey(
    {
      name: "RSASSA-PKCS1-v1_5",
      modulusLength: 2048,
      publicExponent: new Uint8Array([1, 0, 1]),
      hash: "SHA-256",
    },
    true,
    ["sign", "verify"],
  );
  const pkcs8 = await crypto.subtle.exportKey("pkcs8", keyPair.privateKey);
  const sa = {
    project_id: "umk-proj",
    client_email: "cache@umk-proj.iam.gserviceaccount.com",
    private_key: toPemPkcs8(pkcs8),
  };

  let fetchCalls = 0;
  const mockFetch: typeof fetch = () => {
    fetchCalls++;
    return Promise.resolve(
      new Response(
        JSON.stringify({ access_token: `tok-${fetchCalls}`, expires_in: 3600 }),
        { status: 200 },
      ),
    );
  };

  const t0 = 1_700_000_000_000;
  assertEquals(await getAccessToken(sa, mockFetch, t0), "tok-1");
  assertEquals(await getAccessToken(sa, mockFetch, t0 + 30 * 60 * 1000), "tok-1");
  assertEquals(fetchCalls, 1);

  // Within 300s of expiry -> refreshes
  assertEquals(await getAccessToken(sa, mockFetch, t0 + 56 * 60 * 1000), "tok-2");
  assertEquals(fetchCalls, 2);
});

Deno.test("parseNotificationIds validates, deduplicates, and enforces max limit", () => {
  const u1 = "11111111-1111-4111-8111-111111111111";
  const u2 = "22222222-2222-4222-8222-222222222222";
  assertEquals(
    parseNotificationIds({ notification_ids: [u1.toUpperCase(), u1, u2] }),
    [u1, u2],
  );

  assertThrows(() => parseNotificationIds(null));
  assertThrows(() => parseNotificationIds({ notification_ids: [] }));
  assertThrows(() => parseNotificationIds({ notification_ids: "not-array" }));
  assertThrows(() => parseNotificationIds({ notification_ids: ["not-a-uuid"] }));

  const tooMany = Array.from({ length: 1001 }, () => u1);
  assertThrows(() => parseNotificationIds({ notification_ids: tooMany }));
});

Deno.test("buildFcmMessage builds string data values, high_importance channel, and truncates long body", () => {
  const longBody = "a".repeat(1200);
  const payload = buildFcmMessage(
    {
      id: "11111111-1111-4111-8111-111111111111",
      user_id: "22222222-2222-4222-8222-222222222222",
      title: "Pesanan Dikirim",
      body: longBody,
      category: null,
      type: null,
      target_route: null,
    },
    "fcm-token-123",
  );

  assertEquals(payload.message.token, "fcm-token-123");
  assertEquals(payload.message.notification.title, "Pesanan Dikirim");
  assertEquals(payload.message.notification.body.length, 1000);
  assertEquals(payload.message.data, {
    notification_id: "11111111-1111-4111-8111-111111111111",
    target_route: "",
    category: "system",
    type: "general",
  });
  assertEquals(payload.message.android.priority, "HIGH");
  assertEquals(
    payload.message.android.notification.channel_id,
    "high_importance",
  );
});

Deno.test("isInvalidTokenResponse detects 404, UNREGISTERED, and invalid registration token", () => {
  assertEquals(isInvalidTokenResponse(404, null), true);
  assertEquals(
    isInvalidTokenResponse(404, {
      error: { details: [{ errorCode: "UNREGISTERED" }] },
    }),
    true,
  );
  assertEquals(
    isInvalidTokenResponse(400, {
      error: {
        status: "INVALID_ARGUMENT",
        details: [{ errorCode: "UNREGISTERED" }],
      },
    }),
    true,
  );
  assertEquals(
    isInvalidTokenResponse(400, {
      error: {
        status: "INVALID_ARGUMENT",
        message: "The registration token is not a valid FCM registration token",
      },
    }),
    true,
  );
  assertEquals(
    isInvalidTokenResponse(400, {
      error: {
        status: "INVALID_ARGUMENT",
        message: "Invalid notification payload",
      },
    }),
    false,
  );
  assertEquals(isInvalidTokenResponse(500, { error: { status: "INTERNAL" } }), false);
});

Deno.test("sendFcm retries on 503 and returns ok on subsequent 200", async () => {
  let calls = 0;
  const mockFetch: typeof fetch = () => {
    calls++;
    if (calls < 3) {
      return Promise.resolve(
        new Response(JSON.stringify({ error: { message: "Unavailable" } }), {
          status: 503,
        }),
      );
    }
    return Promise.resolve(new Response(JSON.stringify({ name: "msg/1" }), { status: 200 }));
  };

  const payload = buildFcmMessage(
    {
      id: "11111111-1111-4111-8111-111111111111",
      user_id: "22222222-2222-4222-8222-222222222222",
      title: "Hi",
      body: "Body",
    },
    "tok",
  );
  const res = await sendFcm("access", "proj", payload, mockFetch, () => Promise.resolve());
  assertEquals(res.ok, true);
  assertEquals(calls, 3);
});

Deno.test("getAccessToken throws on non-200 OAuth response", async () => {
  resetAccessTokenCache();
  const keyPair = await crypto.subtle.generateKey(
    {
      name: "RSASSA-PKCS1-v1_5",
      modulusLength: 2048,
      publicExponent: new Uint8Array([1, 0, 1]),
      hash: "SHA-256",
    },
    true,
    ["sign", "verify"],
  );
  const pkcs8 = await crypto.subtle.exportKey("pkcs8", keyPair.privateKey);
  const sa = {
    project_id: "umk-proj",
    client_email: "fail@umk-proj.iam.gserviceaccount.com",
    private_key: toPemPkcs8(pkcs8),
  };

  await assertRejects(
    () =>
      getAccessToken(
        sa,
        () => Promise.resolve(new Response("bad", { status: 401 })),
      ),
  );
});
