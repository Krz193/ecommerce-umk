import { serve } from "https://deno.land/std@0.224.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { getCorsHeaders } from "../_shared/cors.ts";

const ACTIVE_ORDER_STATUSES = ["pending", "confirmed", "processing", "shipped"];

function jsonResponse(req: Request, data: unknown, status = 200) {
  return new Response(JSON.stringify(data), {
    status,
    headers: {
      ...getCorsHeaders(req),
      "Content-Type": "application/json",
    },
  });
}

serve(async (req) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: getCorsHeaders(req) });
  }

  try {
    if (req.method !== "POST") {
      return jsonResponse(req, { error: "Method not allowed" }, 405);
    }

    const supabaseUrl = Deno.env.get("SUPABASE_URL");
    const supabaseAnonKey = Deno.env.get("SUPABASE_ANON_KEY");
    const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");

    if (!supabaseUrl || !supabaseAnonKey || !serviceRoleKey) {
      return jsonResponse(req, { error: "Server configuration missing" }, 500);
    }

    const supabase = createClient(supabaseUrl, supabaseAnonKey, {
      global: {
        headers: {
          Authorization: req.headers.get("Authorization") ?? "",
        },
      },
    });

    const {
      data: { user },
      error: authError,
    } = await supabase.auth.getUser();

    if (authError || !user) {
      return jsonResponse(req, { error: "Unauthorized" }, 401);
    }

    let body: Record<string, unknown>;
    try {
      body = await req.json();
    } catch {
      return jsonResponse(req, { error: "Invalid JSON payload" }, 400);
    }

    if (!body || typeof body !== "object" || body.confirmation !== "HAPUS") {
      return jsonResponse(
        req,
        { error: "Konfirmasi penghapusan akun harus berupa 'HAPUS'" },
        400,
      );
    }

    const supabaseAdmin = createClient(supabaseUrl, serviceRoleKey);

    const { count: activeBuyerOrderCount, error: buyerOrdersError } = await supabaseAdmin
      .from("orders")
      .select("id", { count: "exact", head: true })
      .eq("user_id", user.id)
      .in("status", ACTIVE_ORDER_STATUSES);

    if (buyerOrdersError) {
      console.error("Error checking active buyer orders:", buyerOrdersError);
      return jsonResponse(req, { error: "Gagal memeriksa pesanan aktif" }, 500);
    }

    if ((activeBuyerOrderCount ?? 0) > 0) {
      return jsonResponse(
        req,
        {
          error: "Akun tidak dapat dihapus karena masih memiliki pesanan pembelian yang sedang aktif.",
        },
        409,
      );
    }

    const { data: ownedStores, error: ownedStoresError } = await supabaseAdmin
      .from("stores")
      .select("id")
      .eq("owner_id", user.id);

    if (ownedStoresError) {
      console.error("Error checking owned stores:", ownedStoresError);
      return jsonResponse(req, { error: "Gagal memeriksa data toko" }, 500);
    }

    const ownedStoreIds = (ownedStores ?? []).map((store) => store.id).filter(Boolean);

    if (ownedStoreIds.length > 0) {
      const { count: activeStoreOrderCount, error: storeOrdersError } = await supabaseAdmin
        .from("orders")
        .select("id", { count: "exact", head: true })
        .in("store_id", ownedStoreIds)
        .in("status", ACTIVE_ORDER_STATUSES);

      if (storeOrdersError) {
        console.error("Error checking active store orders:", storeOrdersError);
        return jsonResponse(req, { error: "Gagal memeriksa pesanan toko aktif" }, 500);
      }

      if ((activeStoreOrderCount ?? 0) > 0) {
        return jsonResponse(
          req,
          {
            error: "Akun tidak dapat dihapus karena toko Anda masih memiliki pesanan aktif yang belum selesai.",
          },
          409,
        );
      }
    }

    const nowIso = new Date().toISOString();

    const { error: anonymizeError } = await supabaseAdmin
      .from("users")
      .update({
        full_name: "Pengguna Dihapus",
        username: null,
        phone: null,
        avatar_url: null,
        is_phone_verified: false,
        updated_at: nowIso,
      })
      .eq("id", user.id);

    if (anonymizeError) {
      console.error("Error anonymizing user profile:", anonymizeError);
      return jsonResponse(req, { error: "Gagal memproses penghapusan profil pengguna" }, 500);
    }

    const { error: fcmDeleteError } = await supabaseAdmin
      .from("user_fcm_tokens")
      .delete()
      .eq("user_id", user.id);

    if (fcmDeleteError) {
      console.error("Error deleting user FCM tokens:", fcmDeleteError);
      return jsonResponse(req, { error: "Gagal membersihkan token notifikasi" }, 500);
    }

    const { data: userCarts, error: cartsFetchError } = await supabaseAdmin
      .from("carts")
      .select("id")
      .eq("user_id", user.id);

    if (cartsFetchError) {
      console.error("Error fetching user carts:", cartsFetchError);
      return jsonResponse(req, { error: "Gagal membersihkan keranjang belanja" }, 500);
    }

    const cartIds = (userCarts ?? []).map((cart) => cart.id).filter(Boolean);
    if (cartIds.length > 0) {
      const { error: cartItemsDeleteError } = await supabaseAdmin
        .from("cart_items")
        .delete()
        .in("cart_id", cartIds);

      if (cartItemsDeleteError) {
        console.error("Error deleting cart items:", cartItemsDeleteError);
        return jsonResponse(req, { error: "Gagal membersihkan item keranjang" }, 500);
      }

      const { error: cartsDeleteError } = await supabaseAdmin
        .from("carts")
        .delete()
        .eq("user_id", user.id);

      if (cartsDeleteError) {
        console.error("Error deleting carts:", cartsDeleteError);
        return jsonResponse(req, { error: "Gagal membersihkan keranjang" }, 500);
      }
    }

    if (ownedStoreIds.length > 0) {
      const { error: deactivateStoreError } = await supabaseAdmin
        .from("stores")
        .update({
          status: "inactive",
          updated_at: nowIso,
        })
        .in("id", ownedStoreIds);

      if (deactivateStoreError) {
        console.error("Error deactivating owned stores:", deactivateStoreError);
        return jsonResponse(req, { error: "Gagal menonaktifkan toko milik akun" }, 500);
      }
    }

    const { error: updateAuthError } = await supabaseAdmin.auth.admin.updateUserById(
      user.id,
      {
        email: `deleted_${user.id}@deleted.local`,
        email_confirm: true,
        user_metadata: { deleted: true },
      },
    );
    if (updateAuthError) {
      console.error("Error anonymizing auth user:", updateAuthError);
      return jsonResponse(req, { error: "Gagal menganonimkan akun autentikasi" }, 500);
    }

    const authHeader = req.headers.get("Authorization") ?? "";
    const jwt = authHeader.replace(/^Bearer\s+/i, "").trim();
    if (jwt) {
      const { error: signOutError } = await supabaseAdmin.auth.admin.signOut(jwt, "global");
      if (signOutError) {
        console.warn("Warning revoking user sessions during delete-account:", signOutError);
      }
    }

    const { error: deleteAuthError } = await supabaseAdmin.auth.admin.deleteUser(user.id, true);
    if (deleteAuthError) {
      console.error("Error soft-deleting auth user:", deleteAuthError);
      return jsonResponse(req, { error: "Gagal menghapus akun autentikasi" }, 500);
    }

    return jsonResponse(req, {
      success: true,
      message: "Akun berhasil dihapus",
    });
  } catch (error) {
    console.error("Unexpected delete-account error:", error);
    return jsonResponse(req, { error: "Internal server error" }, 500);
  }
});
