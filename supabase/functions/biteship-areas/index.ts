import { serve } from "https://deno.land/std@0.224.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { getCorsHeaders } from "../_shared/cors.ts";

interface BiteshipAreaItem {
  id: string;
  name: string;
  country_name?: string;
  country_code?: string;
  administrative_division_level_1_name?: string;
  administrative_division_level_1_type?: string;
  administrative_division_level_2_name?: string;
  administrative_division_level_2_type?: string;
  administrative_division_level_3_name?: string;
  administrative_division_level_3_type?: string;
  administrative_division_level_4_name?: string;
  administrative_division_level_4_type?: string;
  postal_code?: number | string;
}

interface NormalizedArea {
  id: string;
  name: string;
  province: string;
  city: string;
  district: string;
  subdistrict: string;
  postal_code: string;
}

serve(async (req) => {
  const corsHeaders = getCorsHeaders(req, "GET, POST, OPTIONS");
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }

  try {
    const userSupabase = createClient(
      Deno.env.get("SUPABASE_URL")!,
      Deno.env.get("SUPABASE_ANON_KEY")!,
      {
        global: {
          headers: {
            Authorization: req.headers.get("Authorization") ?? "",
          },
        },
      },
    );

    const { data: { user }, error: authError } = await userSupabase.auth.getUser();
    if (authError || !user) {
      return new Response(JSON.stringify({ error: "Unauthorized", areas: [] }), {
        status: 401,
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      });
    }

    const url = new URL(req.url);
    let input = url.searchParams.get("input")?.trim() || "";

    if (!input && req.method === "POST") {
      const body = await req.json().catch(() => ({}));
      input = String(body?.input || "").trim();
    }

    if (!input || input.length < 3) {
      return new Response(JSON.stringify({ success: true, areas: [] }), {
        status: 200,
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      });
    }

    const apiKey = Deno.env.get("BITESHIP_API_KEY");
    if (!apiKey) {
      console.error("biteship-areas: BITESHIP_API_KEY is not configured");
      return new Response(
        JSON.stringify({ error: "Server configuration error", areas: [] }),
        {
          status: 500,
          headers: { ...corsHeaders, "Content-Type": "application/json" },
        }
      );
    }

    const adminSupabase = createClient(
      Deno.env.get("SUPABASE_URL")!,
      Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
    );

    const biteshipUrl = `https://api.biteship.com/v1/maps/areas?countries=ID&input=${encodeURIComponent(
      input
    )}&type=single`;

    const startTime = Date.now();
    const timeoutMs = 5000;
    const controller = new AbortController();
    const timeoutId = setTimeout(() => controller.abort(), timeoutMs);

    let biteshipRes: Response;
    let biteshipData: Record<string, unknown> = {};

    try {
      biteshipRes = await fetch(biteshipUrl, {
        method: "GET",
        headers: {
          authorization: apiKey,
          "content-type": "application/json",
        },
        signal: controller.signal,
      });

      clearTimeout(timeoutId);
      biteshipData = (await biteshipRes.json().catch(() => ({}))) as Record<
        string,
        unknown
      >;
    } catch (fetchErr: unknown) {
      clearTimeout(timeoutId);
      console.error("Biteship areas fetch error:", fetchErr);
      const errObj = fetchErr as Error;
      const isTimeout =
        errObj.name === "AbortError" || errObj.message?.includes("abort");

      return new Response(
        JSON.stringify({
          error: isTimeout
            ? "Pencarian area Biteship melebihi batas waktu (timeout)."
            : "Gagal mencari area karena gangguan jaringan. Silakan coba lagi.",
          areas: [],
        }),
        {
          status: isTimeout ? 408 : 502,
          headers: { ...corsHeaders, "Content-Type": "application/json" },
        }
      );
    }

    // Log to biteship_api_logs
    try {
      await adminSupabase.from("biteship_api_logs").insert({
        url: biteshipUrl,
        method: "GET",
        request_body: { input },
        status_code: biteshipRes.status,
        response_body: biteshipData,
        duration_ms: Date.now() - startTime,
      });
    } catch (_logErr) {
      // ignore log failure
    }

    if (!biteshipRes.ok || !biteshipData.areas) {
      console.error("Biteship areas API error:", biteshipRes.status, biteshipData);
      return new Response(
        JSON.stringify({
          success: false,
          error: "Gagal mengambil daftar area pengiriman. Silakan coba lagi.",
          areas: [],
        }),
        {
          status: biteshipRes.status >= 400 ? biteshipRes.status : 502,
          headers: { ...corsHeaders, "Content-Type": "application/json" },
        }
      );
    }

    const rawAreas = (biteshipData.areas as BiteshipAreaItem[]) || [];
    const normalized: NormalizedArea[] = rawAreas.map((area) => ({
      id: area.id || "",
      name: area.name || "",
      province: area.administrative_division_level_1_name || "",
      city: area.administrative_division_level_2_name || "",
      district: area.administrative_division_level_3_name || "",
      subdistrict: area.administrative_division_level_4_name || "",
      postal_code: String(area.postal_code || ""),
    }));

    return new Response(
      JSON.stringify({
        success: true,
        areas: normalized,
      }),
      {
        status: 200,
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      }
    );
  } catch (err: unknown) {
    console.error("biteship-areas error:", err);
    return new Response(
      JSON.stringify({
        error: "Internal server error",
        areas: [],
      }),
      {
        status: 500,
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      }
    );
  }
});
