import { serve } from "https://deno.land/std@0.224.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { timingSafeEqual } from "../_shared/biteship.ts";
import { getCorsHeaders } from "../_shared/cors.ts";

function jsonResponse(req: Request, data: unknown, status = 200) {
  return new Response(JSON.stringify(data), {
    status,
    headers: {
      ...getCorsHeaders(
        req,
        "GET, POST, OPTIONS",
        "authorization, x-client-info, apikey, content-type, idempotency-key",
      ),
      "Content-Type": "application/json",
    },
  });
}

/**
 * [FIN-002] Sistem Notifikasi Saldo Kritis / Insufficient Balance
 * Triggers alerts to Slack, Telegram, or Email webhooks when balance is insufficient or below threshold.
 */
async function sendCriticalBalanceAlert(details: {
  orderId?: string;
  currentBalance?: number;
  threshold?: number;
  errorMessage?: string;
}) {
  const alertText = `🚨 [BITESHIP CRITICAL ALERT] Insufficient Balance Detected!
- Order ID: ${details.orderId || "N/A"}
- Error Message: ${details.errorMessage || "Account balance is insufficient to process courier pickup."}
- Current Balance: ${details.currentBalance !== undefined ? `Rp ${details.currentBalance.toLocaleString("id-ID")}` : "Insufficient"}
- Action Required: Please top up Biteship logistics account immediately!
- Time: ${new Date().toISOString()}`;

  console.error(alertText);

  // 1. Slack Webhook integration
  const slackUrl = Deno.env.get("SLACK_WEBHOOK_URL");
  if (slackUrl) {
    fetch(slackUrl, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ text: alertText }),
      signal: AbortSignal.timeout(5000),
    }).catch((err) => console.error("[FIN-002] Slack alert failed:", err));
  }

  // 2. Telegram Bot integration
  const tgToken = Deno.env.get("TELEGRAM_BOT_TOKEN");
  const tgChatId = Deno.env.get("TELEGRAM_CHAT_ID");
  if (tgToken && tgChatId) {
    fetch(`https://api.telegram.org/bot${tgToken}/sendMessage`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ chat_id: tgChatId, text: alertText }),
      signal: AbortSignal.timeout(5000),
    }).catch((err) => console.error("[FIN-002] Telegram alert failed:", err));
  }

  // 3. Email Webhook notification
  const emailUrl = Deno.env.get("ALERT_EMAIL_WEBHOOK_URL");
  if (emailUrl) {
    fetch(emailUrl, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({
        subject: "[CRITICAL] Biteship Insufficient Balance",
        body: alertText,
      }),
      signal: AbortSignal.timeout(5000),
    }).catch((err) => console.error("[FIN-002] Email alert failed:", err));
  }
}

serve(async (req) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", {
      headers: getCorsHeaders(
        req,
        "GET, POST, OPTIONS",
        "authorization, x-client-info, apikey, content-type, idempotency-key",
      ),
    });
  }

  try {
    const supabase = createClient(
      Deno.env.get("SUPABASE_URL")!,
      Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
    );

    const authHeader = req.headers.get("Authorization") ?? "";
    const userSupabase = createClient(
      Deno.env.get("SUPABASE_URL")!,
      Deno.env.get("SUPABASE_ANON_KEY")!,
      {
        global: {
          headers: { Authorization: authHeader },
        },
      },
    );

    // =========================================================================
    // Optional Mode: [FIN-002] Balance check cron job endpoint (CRON_SECRET or Admin JWT)
    // =========================================================================
    const url = new URL(req.url);
    if (url.searchParams.get("action") === "check_balance") {
      const cronSecret = Deno.env.get("CRON_SECRET");
      const providedCronSecret = req.headers.get("x-cron-secret");
      const hasValidCronSecret = Boolean(
        cronSecret && providedCronSecret && timingSafeEqual(providedCronSecret, cronSecret)
      );

      if (!hasValidCronSecret) {
        const { data: { user: adminCandidate }, error: adminAuthErr } = await userSupabase.auth.getUser();
        if (adminAuthErr || !adminCandidate) {
          return jsonResponse(req, { error: "Unauthorized" }, 401);
        }
        const { data: roleRow } = await supabase
          .from("users")
          .select("role")
          .eq("id", adminCandidate.id)
          .maybeSingle();
        if (roleRow?.role !== "admin") {
          return jsonResponse(req, { error: "Forbidden" }, 403);
        }
      }

      const apiKey = Deno.env.get("BITESHIP_API_KEY");
      if (!apiKey) {
        console.error("biteship-order: BITESHIP_API_KEY is not configured");
        return jsonResponse(req, { error: "Server configuration error" }, 500);
      }

      const balRes = await fetch("https://api.biteship.com/v1/couriers", {
        headers: { authorization: apiKey },
        signal: AbortSignal.timeout(8000),
      });
      const balData = await balRes.json().catch(() => ({}));
      const balance = balData.balance ?? balData.credit ?? null;
      const criticalThreshold = 50000; // Rp 50.000 minimum threshold

      if (balance !== null && balance < criticalThreshold) {
        await sendCriticalBalanceAlert({
          currentBalance: balance,
          threshold: criticalThreshold,
          errorMessage: `Biteship balance is below critical threshold (Rp ${balance.toLocaleString("id-ID")})`,
        });
      }

      return jsonResponse(req, { success: true, balance }, 200);
    }

    if (req.method !== "POST") {
      return jsonResponse(req, { error: "Method not allowed" }, 405);
    }

    const { data: { user }, error: authError } = await userSupabase.auth.getUser();
    if (authError || !user) {
      return jsonResponse(req, { error: "Unauthorized" }, 401);
    }

    return jsonResponse(
      req,
      {
        error: "Endpoint biteship-order untuk pemesanan kurir sudah dipensiunkan. Gunakan update-order-status.",
      },
      410,
    );
  } catch (error: unknown) {
    console.error("Biteship order execution error:", error);
    return jsonResponse(req, { error: "Internal server error" }, 500);
  }
});
