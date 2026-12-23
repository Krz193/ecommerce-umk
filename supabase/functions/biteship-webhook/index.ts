import { serve } from "https://deno.land/std@0.224.0/http/server.ts";
import { createClient, SupabaseClient } from "https://esm.sh/@supabase/supabase-js@2";
import { verifyBiteshipSignature } from "../_shared/biteship.ts";

async function findOrderSafely(
  supabase: SupabaseClient,
  selectColumns: string,
  candidates: Array<{ column: string; value: string | null | undefined }>
) {
  for (const { column, value } of candidates) {
    const clean = typeof value === "string" ? value.trim() : "";
    if (!clean) continue;

    const { data, error } = await supabase
      .from("orders")
      .select(selectColumns)
      .eq(column, clean)
      .maybeSingle();

    if (error) {
      console.warn(`[WHK-002] Error looking up order by ${column}:`, error);
      continue;
    }
    if (data) {
      return data as Record<string, any>;
    }
  }
  return null;
}

/**
 * [FIN-001] Webhook Discrepancy Handler
 * Updates actual shipping cost in database and records discrepancy row.
 */
async function processDiscrepancy(supabase: SupabaseClient, payload: any) {
  const {
    order_id,
    original_price,
    final_price,
    price_discrepancy,
    original_weight,
    final_weight,
    discrepancy_reason,
  } = payload;

  console.log("[FIN-001] Processing discrepancy webhook for order:", order_id);

  const cleanOrderId = typeof order_id === "string" ? order_id.trim() : "";
  const isUuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(cleanOrderId);
  const referenceId = typeof payload.reference_id === "string"
    ? payload.reference_id.trim()
    : (typeof payload.metadata?.reference_id === "string" ? payload.metadata.reference_id.trim() : "");

  const order = await findOrderSafely(
    supabase,
    "id, store_id, shipping_cost, total_amount",
    [
      { column: "biteship_order_id", value: cleanOrderId },
      ...(isUuid
        ? [{ column: "id", value: cleanOrderId }]
        : [{ column: "order_number", value: cleanOrderId }]),
      { column: "order_number", value: referenceId },
    ]
  );

  if (!order) {
    console.warn("[FIN-001] Order not found for discrepancy update:", order_id);
    return;
  }

  const origCost = Number(original_price ?? order.shipping_cost);
  const actualCost = Number(final_price ?? (origCost + Number(price_discrepancy ?? 0)));
  const diff = Number(price_discrepancy ?? (actualCost - origCost));

  // 2. Call PostgreSQL RPC apply_shipping_discrepancy (ACID & idempotent)
  const { error: rpcError } = await supabase.rpc("apply_shipping_discrepancy", {
    p_order_id: order.id,
    p_actual_shipping_cost: actualCost,
    p_discrepancy_amount: diff,
    p_original_weight: original_weight ? Number(original_weight) : null,
    p_actual_weight: final_weight ? Number(final_weight) : null,
    p_notes: discrepancy_reason || "Biteship price/weight discrepancy adjustment",
  });

  if (rpcError) {
    console.error("[FIN-001] RPC discrepancy error:", rpcError);
    throw new Error(`Discrepancy RPC failed: ${rpcError.message}`);
  }

  console.log("[FIN-001] Discrepancy successfully recorded & seller balance adjusted for order:", order.id);
}

/**
 * Worker function processing queued webhook jobs asynchronously
 */
async function processQueuedWebhookJob(supabase: SupabaseClient, jobId: string, payload: any) {
  try {
    const {
      event,
      status,
      order_id,
      courier_tracking_id,
      courier_waybill_id,
      courier_driver_name,
      courier_driver_phone,
      courier_link,
    } = payload;

    // Check if this is a price or weight discrepancy event [FIN-001]
    const isDiscrepancy =
      event === "order.price_discrepancy" ||
      event === "order.weight_discrepancy" ||
      status === "discrepancy" ||
      payload.price_discrepancy !== undefined;

    if (isDiscrepancy) {
      await processDiscrepancy(supabase, payload);
    }

    const referenceId = payload.reference_id || payload.metadata?.reference_id;
    const waybillId = courier_waybill_id || courier_tracking_id || payload.waybill_id || payload.tracking_id;
    const cleanOrderId = typeof order_id === "string" ? order_id.trim() : "";
    const isUuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(cleanOrderId);

    const order = await findOrderSafely(
      supabase,
      "id, status, payment_status, biteship_order_id, tracking_status, tracking_history",
      [
        { column: "biteship_order_id", value: cleanOrderId },
        ...(isUuid
          ? [{ column: "id", value: cleanOrderId }]
          : [{ column: "order_number", value: cleanOrderId }]),
        { column: "order_number", value: typeof referenceId === "string" ? referenceId : null },
        { column: "waybill_id", value: typeof waybillId === "string" ? waybillId : null },
        { column: "tracking_number", value: typeof waybillId === "string" ? waybillId : null },
      ]
    );

    if (order) {
      console.log(`[WHK-002] Successfully matched order ${order.id} for event: ${event || status}`);
      const resolvedDriverName = courier_driver_name || payload.courier?.driver_name || payload.courier?.name || null;
      const resolvedDriverPhone = courier_driver_phone || payload.courier?.driver_phone || payload.courier?.phone || null;
      const resolvedPlate = payload.courier_driver_plate_number || payload.courier?.driver_plate_number || null;
      const resolvedTrackingUrl = courier_link || payload.courier?.link || payload.link || null;
      const resolvedLat = payload.courier_coordinate?.latitude ?? payload.courier?.coordinate?.latitude ?? payload.latitude ?? null;
      const resolvedLng = payload.courier_coordinate?.longitude ?? payload.courier?.coordinate?.longitude ?? payload.longitude ?? null;
      const resolvedNote = payload.note || payload.courier_note || `Pembaruan status Biteship: ${status || event}`;
      const resolvedCheckpointName = payload.location || payload.courier?.location || null;

      const resolvedStatus = String(status || event || "").trim();
      const resolvedUpdatedAt =
        (typeof payload.updated_at === "string" && payload.updated_at.trim()) ||
        (typeof payload.courier?.updated_at === "string" && payload.courier.updated_at.trim()) ||
        (typeof payload.timestamp === "string" && payload.timestamp.trim()) ||
        null;

      const existingHistory = Array.isArray(order.tracking_history)
        ? order.tracking_history.filter(
            (entry: unknown): entry is Record<string, unknown> =>
              Boolean(entry && typeof entry === "object")
          )
        : [];

      const isDuplicateHistory = existingHistory.some((entry) => {
        const entryStatus = String(entry.status ?? "").trim();
        const entryNote = String(entry.note ?? "").trim();
        const entryUpdatedAt = String(entry.updated_at ?? "").trim();
        return (
          entryStatus === resolvedStatus &&
          entryNote === String(resolvedNote ?? "").trim() &&
          entryUpdatedAt === String(resolvedUpdatedAt ?? "").trim()
        );
      });

      const historyEntry = {
        status: resolvedStatus,
        checkpoint_name: resolvedCheckpointName,
        note: resolvedNote,
        driver_name: resolvedDriverName,
        tracking_url: resolvedTrackingUrl,
        latitude: typeof resolvedLat === "number" && Number.isFinite(resolvedLat) ? resolvedLat : null,
        longitude: typeof resolvedLng === "number" && Number.isFinite(resolvedLng) ? resolvedLng : null,
        updated_at: resolvedUpdatedAt,
        timestamp: resolvedUpdatedAt ?? new Date().toISOString(),
      };

      const { data: trackRes, error: trackErr } = await supabase.rpc(
        "apply_biteship_webhook_tracking",
        {
          p_order_id: order.id,
          p_tracking_status: resolvedStatus,
          p_biteship_order_id: cleanOrderId || null,
          p_waybill_id: typeof waybillId === "string" ? waybillId : null,
          p_driver_name: resolvedDriverName,
          p_driver_phone: resolvedDriverPhone,
          p_driver_plate: resolvedPlate,
          p_tracking_url: resolvedTrackingUrl,
          p_driver_lat: typeof resolvedLat === "number" && Number.isFinite(resolvedLat) ? resolvedLat : null,
          p_driver_lng: typeof resolvedLng === "number" && Number.isFinite(resolvedLng) ? resolvedLng : null,
          p_history_entries: isDuplicateHistory ? [] : [historyEntry],
          p_replace_history: false,
        }
      );

      if (trackErr || trackRes?.ok !== true) {
        console.error("[WHK-002] Failed to update order via RPC from webhook:", trackErr ?? trackRes);
        throw new Error(
          trackErr?.message ||
            String(trackRes?.error ?? "") ||
            "Failed to update order via RPC from webhook"
        );
      } else {
        console.log(`[WHK-002] Successfully updated order ${order.id} status to ${status || event} (recovered=${Boolean(trackRes?.recovered_for_rebook)})`);
      }
    } else {
      console.warn("[WHK-002] Webhook received but no matching order found for payload identifiers");
    }

    // Mark job completed in queue [WHK-002]
    await supabase.from("webhook_jobs").update({
      status: "completed",
      processed_at: new Date().toISOString(),
    }).eq("id", jobId);

  } catch (err: any) {
    console.error("[WHK-002] Worker error executing job:", err);
    await supabase.from("webhook_jobs").update({
      status: "failed",
      error_message: err.message || "Failed processing webhook job",
      attempts: 1,
    }).eq("id", jobId);
  }
}

serve(async (req) => {
  const startTime = Date.now();
  if (req.method !== "POST") {
    return new Response(JSON.stringify({ error: "Method not allowed" }), {
      status: 405,
      headers: { "Content-Type": "application/json" },
    });
  }

  const supabase = createClient(
    Deno.env.get("SUPABASE_URL")!,
    Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
  );

  let rawBody = "";
  let payload: any = {};

  try {
    rawBody = await req.text();
    payload = JSON.parse(rawBody || "{}");
  } catch (_e) {
    return new Response(JSON.stringify({ error: "Invalid JSON body" }), {
      status: 400,
      headers: { "Content-Type": "application/json" },
    });
  }

  // Accept empty request body / ping upon Biteship webhook installation
  if (!rawBody || Object.keys(payload).length === 0) {
    return new Response(
      JSON.stringify({
        success: true,
        message: "Webhook endpoint reachable and ready for installation",
      }),
      {
        status: 200,
        headers: { "Content-Type": "application/json" },
      }
    );
  }

  // =========================================================================
  // [WHK-001] Validasi Webhook Signature (HMAC SHA256)
  // Extracts signature from header and verifies against project secret key
  // =========================================================================
  const signatureHeader =
    req.headers.get("x-biteship-signature") ||
    req.headers.get("x-signature") ||
    req.headers.get("signature");

  const secretKey = Deno.env.get("BITESHIP_WEBHOOK_SECRET");
  if (!secretKey) {
    console.error("[WHK-001] BITESHIP_WEBHOOK_SECRET is not configured");
    return new Response(
      JSON.stringify({ error: "Webhook secret not configured" }),
      {
        status: 500,
        headers: { "Content-Type": "application/json" },
      }
    );
  }

  const isValid = await verifyBiteshipSignature(rawBody, signatureHeader, secretKey);
  if (!isValid) {
    console.warn("[WHK-001] Rejected webhook: Invalid HMAC SHA256 signature");
    return new Response(
      JSON.stringify({ error: "Unauthorized: Invalid webhook signature" }),
      {
        status: 401,
        headers: { "Content-Type": "application/json" },
      }
    );
  }

  // =========================================================================
  // [WHK-002] Pemrosesan Webhook Asynchronous via Message Queue
  // Dispatches payload to queue table and returns HTTP 200 OK (< 500ms)
  // =========================================================================
  const eventType = payload.event || payload.status || "webhook_event";

  const { data: job, error: queueError } = await supabase
    .from("webhook_jobs")
    .insert({
      source: "biteship",
      event_type: eventType,
      payload: payload,
      status: "pending",
    })
    .select("id")
    .single();

  const durationMs = Date.now() - startTime;

  if (queueError || !job?.id) {
    console.error("[WHK-002] Failed to enqueue webhook job:", queueError);
    try {
      await supabase.from("biteship_api_logs").insert({
        url: req.url,
        method: req.method,
        request_body: payload,
        status_code: 500,
        response_body: { error: "Failed to enqueue webhook job" },
        duration_ms: durationMs,
        error_message: queueError?.message ?? "Failed to enqueue webhook job",
      });
    } catch {
      // ignore log error
    }

    return new Response(
      JSON.stringify({
        error: "Failed to enqueue webhook job",
      }),
      {
        status: 500,
        headers: { "Content-Type": "application/json" },
      }
    );
  }

  // [OBS-001] Pencatatan Raw Request & Response to centralized database log
  try {
    await supabase.from("biteship_api_logs").insert({
      url: req.url,
      method: req.method,
      request_body: payload,
      status_code: 200,
      response_body: { success: true, queued: true, job_id: job.id },
      duration_ms: durationMs,
    });
  } catch (e: unknown) {
    console.warn("Failed to log webhook API call:", e);
  }

  // Asynchronously execute worker in background (non-blocking)
  const backgroundTask = processQueuedWebhookJob(supabase, job.id, payload);
  // @ts-ignore
  if (typeof EdgeRuntime !== "undefined" && typeof EdgeRuntime.waitUntil === "function") {
    // @ts-ignore
    EdgeRuntime.waitUntil(backgroundTask);
  }

  // Instant response within < 500ms
  return new Response(
    JSON.stringify({
      success: true,
      message: "Webhook accepted and queued for asynchronous processing",
      job_id: job?.id ?? null,
      processing_time_ms: durationMs,
    }),
    {
      status: 200,
      headers: { "Content-Type": "application/json" },
    }
  );
});
