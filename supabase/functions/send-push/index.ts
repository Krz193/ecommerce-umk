import { serve } from "https://deno.land/std@0.224.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { timingSafeEqual } from "../_shared/biteship.ts";
import {
  buildFcmMessage,
  getAccessToken,
  NotificationRecord,
  parseNotificationIds,
  parseServiceAccount,
  sendFcm,
} from "../_shared/fcm.ts";

const CONCURRENCY = 20;

function jsonResponse(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json" },
  });
}

async function runWithConcurrency<T>(
  items: T[],
  limit: number,
  worker: (item: T) => Promise<void>,
): Promise<void> {
  let index = 0;
  const runners = Array.from(
    { length: Math.min(limit, items.length) },
    async () => {
      while (index < items.length) {
        const current = items[index++];
        await worker(current);
      }
    },
  );
  await Promise.all(runners);
}

serve(async (req) => {
  if (req.method !== "POST") {
    return jsonResponse({ error: "Method not allowed" }, 405);
  }

  const expectedSecret = Deno.env.get("PUSH_WEBHOOK_SECRET") ?? "";
  const providedSecret = req.headers.get("x-push-secret") ?? "";
  if (
    !expectedSecret ||
    !providedSecret ||
    !timingSafeEqual(providedSecret, expectedSecret)
  ) {
    return jsonResponse({ error: "Unauthorized" }, 401);
  }

  let notificationIds: string[];
  try {
    const body = await req.json();
    notificationIds = parseNotificationIds(body);
  } catch (err) {
    return jsonResponse(
      { error: err instanceof Error ? err.message : "Invalid request body" },
      400,
    );
  }

  try {
    const sa = parseServiceAccount(
      Deno.env.get("FCM_SERVICE_ACCOUNT_JSON") ?? "",
    );

    const supabase = createClient(
      Deno.env.get("SUPABASE_URL")!,
      Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
    );

    const { data: notifications, error: notifError } = await supabase
      .from("notifications")
      .select("id, user_id, title, body, category, type, target_route")
      .in("id", notificationIds);

    if (notifError) {
      console.error("Failed to load notifications:", notifError.message);
      return jsonResponse({ error: "Failed to load notifications" }, 500);
    }

    const notifRows = (notifications ?? []) as NotificationRecord[];
    if (notifRows.length === 0) {
      return jsonResponse({ sent: 0, failed: 0, removed: 0 });
    }

    const userIds = Array.from(new Set(notifRows.map((n) => n.user_id)));
    const { data: tokenRows, error: tokenError } = await supabase
      .from("user_fcm_tokens")
      .select("token, user_id")
      .in("user_id", userIds);

    if (tokenError) {
      console.error("Failed to load FCM tokens:", tokenError.message);
      return jsonResponse({ error: "Failed to load FCM tokens" }, 500);
    }

    const tokensByUser = new Map<string, string[]>();
    for (const row of tokenRows ?? []) {
      const uid = String(row.user_id);
      const token = String(row.token);
      const list = tokensByUser.get(uid) ?? [];
      list.push(token);
      tokensByUser.set(uid, list);
    }

    const jobs: Array<{ notification: NotificationRecord; token: string }> = [];
    for (const notification of notifRows) {
      const userTokens = tokensByUser.get(notification.user_id) ?? [];
      for (const token of userTokens) {
        jobs.push({ notification, token });
      }
    }

    if (jobs.length === 0) {
      return jsonResponse({ sent: 0, failed: 0, removed: 0 });
    }

    const accessToken = await getAccessToken(sa);
    let sent = 0;
    let failed = 0;
    const invalidTokens = new Set<string>();

    await runWithConcurrency(jobs, CONCURRENCY, async ({ notification, token }) => {
      const payload = buildFcmMessage(notification, token);
      const result = await sendFcm(accessToken, sa.project_id, payload);
      if (result.ok) {
        sent++;
      } else {
        failed++;
        if (result.invalidToken) {
          invalidTokens.add(token);
        } else {
          console.error(
            `FCM send failed for notification ${notification.id}: status=${result.status} ${result.errorMessage ?? ""}`,
          );
        }
      }
    });

    let removed = 0;
    if (invalidTokens.size > 0) {
      const toDelete = Array.from(invalidTokens);
      for (let i = 0; i < toDelete.length; i += 200) {
        const chunk = toDelete.slice(i, i + 200);
        const { error: deleteError } = await supabase
          .from("user_fcm_tokens")
          .delete()
          .in("token", chunk);
        if (deleteError) {
          console.error("Failed to delete invalid tokens:", deleteError.message);
        } else {
          removed += chunk.length;
        }
      }
    }

    return jsonResponse({ sent, failed, removed });
  } catch (err) {
    console.error(
      "send-push error:",
      err instanceof Error ? err.message : "Unknown error",
    );
    return jsonResponse({ error: "Internal server error" }, 500);
  }
});
