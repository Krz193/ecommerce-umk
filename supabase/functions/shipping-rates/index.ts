import { serve } from "https://deno.land/std@0.224.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { getCorsHeaders } from "../_shared/cors.ts";
import {
  isValidLatLng,
  resolveLocalStoreShippingOptions,
} from "../_shared/local_shipping.ts";

interface ShippingItem {
  name: string;
  description?: string;
  value: number;
  weight: number;
  quantity: number;
  length?: number;
  width?: number;
  height?: number;
}

interface CartItemProduct {
  id?: string;
  name?: string;
  price?: number;
  weight?: number;
  length?: number;
  width?: number;
  height?: number;
}

interface CartItemRow {
  id: string;
  quantity: number;
  product?: CartItemProduct | CartItemProduct[] | null;
}

function toFriendlyRatesError(data: Record<string, unknown> | null | undefined, _status?: number): string {
  const raw = String(data?.error || data?.message || "").toLowerCase();
  if (raw.includes("balance") || raw.includes("saldo")) {
    return "Saldo Biteship tidak mencukupi untuk memproses tarif kurir.";
  }
  if (raw.includes("postal_code") || raw.includes("postal code") || raw.includes("kode pos")) {
    return "Kode pos alamat pengiriman atau toko tidak valid.";
  }
  if (raw.includes("coordinate") || raw.includes("koordinat")) {
    return "Titik koordinat penjemputan atau tujuan tidak valid untuk kurir instan.";
  }
  if (raw.includes("weight") || raw.includes("berat")) {
    return "Total berat barang tidak memenuhi syarat pengiriman.";
  }
  return "Layanan kurir tidak tersedia untuk rute ini. Silakan periksa alamat pengiriman Anda.";
}

serve(async (req) => {
  const corsHeaders = getCorsHeaders(req);
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }

  try {
    if (req.method !== "POST") {
      return new Response(JSON.stringify({ error: "Method not allowed" }), {
        status: 405,
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      });
    }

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
      return new Response(JSON.stringify({ error: "Unauthorized" }), {
        status: 401,
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      });
    }

    const supabase = createClient(
      Deno.env.get("SUPABASE_URL")!,
      Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
    );

    const body = await req.json();
    const { cart_id, address_id, store_id } = body;

    if (!address_id) {
      return new Response(JSON.stringify({ error: "address_id is required" }), {
        status: 400,
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      });
    }

    // 1. Fetch Destination Address & enforce ownership
    const { data: address, error: addressError } = await supabase
      .from("addresses")
      .select("id, user_id, recipient_name, recipient_phone, city, province, postal_code, biteship_area_id, latitude, longitude, full_address")
      .eq("id", address_id)
      .single();

    if (addressError || !address) {
      return new Response(JSON.stringify({ error: "Address not found" }), {
        status: 404,
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      });
    }

    if (address.user_id !== user.id) {
      return new Response(JSON.stringify({ error: "Forbidden address access" }), {
        status: 403,
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      });
    }

    // 2. Determine Store & Items
    let targetStoreId = store_id;
    let itemsToShip: ShippingItem[] = [];

    if (cart_id) {
      const { data: cart } = await supabase
        .from("carts")
        .select("id, user_id, store_id")
        .eq("id", cart_id)
        .single();

      if (cart) {
        if (cart.user_id !== user.id) {
          return new Response(JSON.stringify({ error: "Forbidden cart access" }), {
            status: 403,
            headers: { ...corsHeaders, "Content-Type": "application/json" },
          });
        }

        targetStoreId = cart.store_id;
        const { data: cartItems } = await supabase
          .from("cart_items")
          .select("id, quantity, product:products(id, name, price, weight)")
          .eq("cart_id", cart_id);

        if (cartItems && cartItems.length > 0) {
          itemsToShip = (cartItems as unknown as CartItemRow[]).map((ci) => {
            const prod = Array.isArray(ci.product) ? ci.product[0] : ci.product;
            return {
              name: prod?.name ?? "Produk UMK",
              description: prod?.name ?? "Produk UMK",
              value: Number(prod?.price ?? 10000),
              length: Number(prod?.length ?? 10),
              width: Number(prod?.width ?? 10),
              height: Number(prod?.height ?? 10),
              weight: Math.max(100, Number(prod?.weight ?? 250)),
              quantity: ci.quantity,
            };
          });
        }
      }
    }

    if (itemsToShip.length === 0) {
      itemsToShip = [
        {
          name: "Paket Belanja UMK",
          description: "Paket Belanja UMK",
          value: 50000,
          length: 10,
          width: 10,
          height: 10,
          weight: 500,
          quantity: 1,
        },
      ];
    }

    // 3. Fetch Store Origin & Optional Local Shipping Config
    let originPostalCode = "";
    let originLat: number | null = null;
    let originLng: number | null = null;
    let storeConfig: Record<string, unknown> | null = null;

    let originAreaId = "";

    if (targetStoreId) {
      const { data: store } = await supabase
        .from("stores")
        .select("id, name, address, postal_code, biteship_area_id, latitude, longitude, local_ojek_enabled, local_ojek_rates, local_ekspedisi_enabled, local_ekspedisi_rates")
        .eq("id", targetStoreId)
        .maybeSingle();

      if (store) {
        storeConfig = store;
        if (store.postal_code) originPostalCode = String(store.postal_code);
        if (store.biteship_area_id) originAreaId = String(store.biteship_area_id);
        if (store.latitude != null) originLat = Number(store.latitude);
        if (store.longitude != null) originLng = Number(store.longitude);
      }
    }

    // Evaluate optional store-defined local delivery tiers (ojek_lokal / ekspedisi_lokal)
    const localOptions = resolveLocalStoreShippingOptions(
      storeConfig,
      address.latitude,
      address.longitude,
    );

    const apiKey = Deno.env.get("BITESHIP_API_KEY");
    const useLive = Deno.env.get("BITESHIP_USE_LIVE") === "true";

    // 4. Query Live Biteship API for external couriers
    const originPostalNum = Number(originPostalCode);
    const destPostalNum = Number(address.postal_code);
    const destAreaId = typeof address.biteship_area_id === "string" ? address.biteship_area_id.trim() : "";
    const hasOriginLoc = (Number.isFinite(originPostalNum) && originPostalNum > 0) || originAreaId.trim().length > 0;
    const hasDestLoc = (Number.isFinite(destPostalNum) && destPostalNum > 0) || destAreaId.length > 0;

    if (useLive && apiKey && hasOriginLoc && hasDestLoc) {
      const hasCoords = isValidLatLng(originLat, originLng) && isValidLatLng(address.latitude, address.longitude);
      const biteshipPayload: Record<string, unknown> = {
        couriers: hasCoords ? "gojek,grab,jne,sicepat,jnt,anteraja" : "jne,sicepat,jnt,anteraja",
        items: itemsToShip,
        ...(Number.isFinite(originPostalNum) && originPostalNum > 0 ? { origin_postal_code: originPostalNum } : {}),
        ...(Number.isFinite(destPostalNum) && destPostalNum > 0 ? { destination_postal_code: destPostalNum } : {}),
        ...(originAreaId.trim().length > 0 ? { origin_area_id: originAreaId.trim() } : {}),
        ...(destAreaId.length > 0 ? { destination_area_id: destAreaId } : {}),
      };

      if (hasCoords) {
        biteshipPayload.origin_latitude = originLat;
        biteshipPayload.origin_longitude = originLng;
        biteshipPayload.destination_latitude = Number(address.latitude);
        biteshipPayload.destination_longitude = Number(address.longitude);
      }

      const startTime = Date.now();
      const timeoutMs = 4000;
      const controller = new AbortController();
      const timeoutId = setTimeout(() => controller.abort(), timeoutMs);

      try {
        const biteshipRes = await fetch("https://api.biteship.com/v1/rates/couriers", {
          method: "POST",
          headers: {
            "authorization": apiKey,
            "content-type": "application/json",
          },
          body: JSON.stringify(biteshipPayload),
          signal: controller.signal,
        });

        clearTimeout(timeoutId);
        const durationMs = Date.now() - startTime;
        const liveData = (await biteshipRes.json().catch(() => ({}))) as Record<string, unknown>;

        try {
          await supabase.from("biteship_api_logs").insert({
            url: "https://api.biteship.com/v1/rates/couriers",
            method: "POST",
            request_body: biteshipPayload,
            status_code: biteshipRes.status,
            response_body: liveData,
            duration_ms: durationMs,
          });
        } catch (logErr) {
          console.warn("Log insert error:", logErr);
        }

        const externalPricing = (biteshipRes.ok && liveData.success && Array.isArray(liveData.pricing))
          ? liveData.pricing
          : [];

        const combinedPricing = [...localOptions, ...externalPricing];
        if (combinedPricing.length > 0) {
          return new Response(
            JSON.stringify({
              ...liveData,
              success: true,
              pricing: combinedPricing,
            }),
            {
              status: 200,
              headers: { ...corsHeaders, "Content-Type": "application/json" },
            },
          );
        }

        console.error("Biteship rates error:", biteshipRes.status, liveData);
        const friendlyMsg = toFriendlyRatesError(liveData, biteshipRes.status);
        return new Response(
          JSON.stringify({ error: friendlyMsg }),
          {
            status: biteshipRes.status >= 400 ? biteshipRes.status : 400,
            headers: { ...corsHeaders, "Content-Type": "application/json" },
          },
        );
      } catch (err: unknown) {
        clearTimeout(timeoutId);
        const durationMs = Date.now() - startTime;
        const errObj = err as Error;
        const isTimeout = errObj.name === "AbortError" || errObj.message?.includes("abort");

        try {
          await supabase.from("biteship_api_logs").insert({
            url: "https://api.biteship.com/v1/rates/couriers",
            method: "POST",
            request_body: biteshipPayload,
            status_code: isTimeout ? 408 : 500,
            response_body: null,
            duration_ms: durationMs,
            error_message: isTimeout
              ? `TimeoutException: Request exceeded ${timeoutMs}ms limit`
              : errObj.message || "Biteship rates request failed",
          });
        } catch (logErr) {
          console.warn("Log insert error:", logErr);
        }

        if (localOptions.length > 0) {
          return new Response(
            JSON.stringify({ success: true, pricing: localOptions }),
            {
              status: 200,
              headers: { ...corsHeaders, "Content-Type": "application/json" },
            },
          );
        }

        console.error("Biteship rates fetch error:", err);

        const userMsg = isTimeout
          ? "Koneksi ke server kurir Biteship melebihi batas waktu (timeout). Silakan coba beberapa saat lagi."
          : "Gagal memuat tarif pengiriman karena gangguan jaringan. Silakan coba lagi.";

        return new Response(
          JSON.stringify({ error: userMsg }),
          {
            status: isTimeout ? 408 : 502,
            headers: { ...corsHeaders, "Content-Type": "application/json" },
          },
        );
      }
    }

    if (localOptions.length > 0) {
      return new Response(
        JSON.stringify({ success: true, pricing: localOptions }),
        {
          status: 200,
          headers: { ...corsHeaders, "Content-Type": "application/json" },
        },
      );
    }

    if (useLive && apiKey && (!hasOriginLoc || !hasDestLoc)) {
      return new Response(
        JSON.stringify({
          error: !hasOriginLoc
            ? "Lokasi pengiriman toko (kode pos / area) belum lengkap."
            : "Alamat tujuan belum memiliki kode pos atau area pengiriman yang valid.",
        }),
        {
          status: 400,
          headers: { ...corsHeaders, "Content-Type": "application/json" },
        },
      );
    }

    return new Response(
      JSON.stringify({
        error: "Layanan pengiriman belum tersedia untuk toko atau rute alamat ini.",
      }),
      {
        status: 400,
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      },
    );
  } catch (error) {
    console.error("Rates function error:", error);
    return new Response(
      JSON.stringify({ error: "Internal server error" }),
      {
        status: 500,
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      },
    );
  }
});
