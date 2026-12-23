-- ==============================================================================
-- Migration: 20261210000200_wave2_medium_hardening.sql
-- Description (Wave 2 Medium Security Hardening):
--   1. [M-11] Harden validate_and_apply_voucher against p_user_id spoofing by
--      forcing v_effective_user_id := auth.uid() for non-service_role callers
--   2. [M-12] Restrict public SELECT on sale_event_items to active items of
--      active sale_events, while preserving SELECT for store owners/assistants
--      and admins
-- ==============================================================================

-- ------------------------------------------------------------------------------
-- 1. [M-11] VALIDATE_AND_APPLY_VOUCHER: ENFORCE AUTH.UID() FOR CLIENT CALLERS
-- ------------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.validate_and_apply_voucher(
    p_code TEXT,
    p_store_id UUID,
    p_subtotal NUMERIC,
    p_items JSONB DEFAULT '[]'::jsonb,
    p_user_id UUID DEFAULT auth.uid()
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_voucher RECORD;
    v_discount NUMERIC := 0;
    v_final_price NUMERIC := 0;
    v_clean_code TEXT := UPPER(TRIM(COALESCE(p_code, '')));
    v_effective_user_id UUID := COALESCE(p_user_id, auth.uid());
    v_item JSONB;
    v_item_prod_id UUID;
    v_item_price NUMERIC;
    v_item_qty INT;
    v_matched_count INT := 0;
    v_eligible_subtotal NUMERIC := 0;
    v_item_discount NUMERIC := 0;
    v_pct NUMERIC := 0;
BEGIN
    -- Prevent authenticated callers from spoofing another user's p_user_id to bypass 1x per-user limit
    IF auth.uid() IS NOT NULL
       AND COALESCE(
           NULLIF(current_setting('request.jwt.claim.role', true), ''),
           NULLIF(current_setting('role', true), ''),
           ''
       ) <> 'service_role'
    THEN
        v_effective_user_id := auth.uid();
    END IF;

    IF v_clean_code = '' THEN
        RETURN jsonb_build_object('valid', false, 'message', 'Kode voucher tidak boleh kosong');
    END IF;

    IF p_subtotal IS NULL OR p_subtotal <= 0 THEN
        RETURN jsonb_build_object('valid', false, 'message', 'Subtotal belanja tidak valid');
    END IF;

    SELECT * INTO v_voucher
    FROM public.store_vouchers
    WHERE store_id = p_store_id
      AND UPPER(code) = v_clean_code;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('valid', false, 'message', 'Kode voucher tidak ditemukan untuk toko ini');
    END IF;

    IF NOT v_voucher.is_active THEN
        RETURN jsonb_build_object('valid', false, 'message', 'Voucher ini sudah tidak aktif');
    END IF;

    IF v_voucher.start_date IS NOT NULL AND NOW() < v_voucher.start_date THEN
        RETURN jsonb_build_object('valid', false, 'message', 'Voucher ini belum memasuki periode berlaku');
    END IF;

    IF v_voucher.end_date IS NOT NULL AND NOW() > v_voucher.end_date THEN
        RETURN jsonb_build_object('valid', false, 'message', 'Masa berlaku voucher telah berakhir');
    END IF;

    IF v_voucher.usage_limit IS NOT NULL AND v_voucher.used_count >= v_voucher.usage_limit THEN
        RETURN jsonb_build_object('valid', false, 'message', 'Kuota pemakaian voucher telah habis');
    END IF;

    IF v_effective_user_id IS NOT NULL AND EXISTS (
        SELECT 1
        FROM public.orders o
        WHERE o.user_id = v_effective_user_id
          AND o.voucher_id = v_voucher.id
          AND (
              o.payment_status = 'paid'
              OR (o.payment_status = 'pending' AND o.status <> 'cancelled')
          )
    ) THEN
        RETURN jsonb_build_object(
            'valid', false,
            'message', 'Anda sudah pernah menggunakan kode voucher ini'
        );
    END IF;

    IF COALESCE(v_voucher.min_purchase, 0) < 0 THEN
        RETURN jsonb_build_object('valid', false, 'message', 'Konfigurasi minimal belanja voucher tidak valid');
    END IF;

    IF v_voucher.discount_type = 'percentage' AND (v_voucher.discount_value <= 0 OR v_voucher.discount_value > 100) THEN
        RETURN jsonb_build_object('valid', false, 'message', 'Konfigurasi persentase voucher tidak valid');
    END IF;

    IF v_voucher.min_purchase IS NOT NULL AND p_subtotal < v_voucher.min_purchase THEN
        RETURN jsonb_build_object(
            'valid', false,
            'message', 'Minimal belanja untuk voucher ini adalah Rp ' || TO_CHAR(v_voucher.min_purchase, 'FM999,999,999')
        );
    END IF;

    IF v_voucher.scope = 'product' THEN
        IF v_voucher.applicable_product_ids IS NULL
           OR COALESCE(array_length(v_voucher.applicable_product_ids, 1), 0) = 0
        THEN
            RETURN jsonb_build_object(
                'valid', false,
                'message', 'Voucher produk tidak memiliki daftar produk yang berlaku'
            );
        END IF;

        IF p_items IS NOT NULL AND jsonb_typeof(p_items) = 'array' AND jsonb_array_length(p_items) > 0 THEN
            FOR v_item IN SELECT * FROM jsonb_array_elements(p_items)
            LOOP
                v_item_prod_id := (v_item->>'product_id')::UUID;
                v_item_price := GREATEST(0, COALESCE((v_item->>'price')::NUMERIC, 0));
                v_item_qty := GREATEST(0, COALESCE((v_item->>'quantity')::INT, 0));

                IF v_item_qty > 0 AND v_item_prod_id = ANY(v_voucher.applicable_product_ids) THEN
                    v_matched_count := v_matched_count + 1;
                    v_eligible_subtotal := v_eligible_subtotal + (v_item_price * v_item_qty);

                    IF v_voucher.discount_type = 'nominal' THEN
                        v_item_discount := LEAST(v_item_price, v_voucher.discount_value) * v_item_qty;
                        v_discount := v_discount + v_item_discount;
                    ELSIF v_voucher.discount_type = 'percentage' THEN
                        v_pct := LEAST(100, GREATEST(0, v_voucher.discount_value));
                        v_item_discount := ((v_item_price * v_pct) / 100.0) * v_item_qty;
                        v_discount := v_discount + v_item_discount;
                    ELSIF v_voucher.discount_type = 'fixed_price' THEN
                        IF v_item_price > v_voucher.discount_value THEN
                            v_item_discount := (v_item_price - v_voucher.discount_value) * v_item_qty;
                            v_discount := v_discount + v_item_discount;
                        END IF;
                    END IF;
                END IF;
            END LOOP;

            IF v_voucher.discount_type = 'percentage'
               AND v_voucher.max_discount IS NOT NULL
               AND v_voucher.max_discount > 0
            THEN
                v_discount := LEAST(v_discount, v_voucher.max_discount);
            END IF;

            v_discount := LEAST(p_subtotal, v_eligible_subtotal, v_discount);
        END IF;

        IF v_matched_count = 0 THEN
            RETURN jsonb_build_object(
                'valid', false,
                'message', 'Voucher ini hanya berlaku untuk produk pilihan yang ditentukan penjual.'
            );
        END IF;
    ELSE
        IF v_voucher.discount_type = 'nominal' THEN
            v_discount := LEAST(p_subtotal, v_voucher.discount_value);
        ELSIF v_voucher.discount_type = 'percentage' THEN
            v_pct := LEAST(100, GREATEST(0, v_voucher.discount_value));
            v_discount := (p_subtotal * v_pct) / 100.0;
            IF v_voucher.max_discount IS NOT NULL AND v_voucher.max_discount > 0 THEN
                v_discount := LEAST(v_discount, v_voucher.max_discount);
            END IF;
            v_discount := LEAST(p_subtotal, v_discount);
        ELSIF v_voucher.discount_type = 'fixed_price' THEN
            IF p_subtotal > v_voucher.discount_value THEN
                v_discount := p_subtotal - v_voucher.discount_value;
            ELSE
                v_discount := 0;
            END IF;
        END IF;
    END IF;

    v_discount := ROUND(GREATEST(0, LEAST(p_subtotal, v_discount)));
    v_final_price := GREATEST(0, p_subtotal - v_discount);

    RETURN jsonb_build_object(
        'valid', true,
        'voucher_id', v_voucher.id,
        'code', v_voucher.code,
        'title', v_voucher.title,
        'scope', v_voucher.scope,
        'applicable_product_ids', v_voucher.applicable_product_ids,
        'matched_items_count', v_matched_count,
        'discount_type', v_voucher.discount_type,
        'discount_value', v_voucher.discount_value,
        'calculated_discount', v_discount,
        'final_subtotal', v_final_price,
        'message', 'Voucher berhasil diterapkan!'
    );
END;
$$;

REVOKE EXECUTE ON FUNCTION public.validate_and_apply_voucher(TEXT, UUID, NUMERIC, JSONB, UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.validate_and_apply_voucher(TEXT, UUID, NUMERIC, JSONB, UUID) TO authenticated, service_role;

-- ------------------------------------------------------------------------------
-- 2. [M-12] SALE_EVENT_ITEMS RLS: RESTRICT PUBLIC SELECT TO ACTIVE SALE EVENTS
-- ------------------------------------------------------------------------------

DROP POLICY IF EXISTS "Public can view sale event items" ON public.sale_event_items;
DROP POLICY IF EXISTS "Public can view active sale event items" ON public.sale_event_items;
CREATE POLICY "Public can view active sale event items"
ON public.sale_event_items
FOR SELECT
TO anon, authenticated
USING (
    is_active = true
    AND EXISTS (
        SELECT 1
        FROM public.sale_events se
        WHERE se.id = sale_event_items.sale_event_id
          AND se.is_active = true
    )
);

-- Keep authenticated-only evaluation for role helper functions (revoked from anon)
DROP POLICY IF EXISTS "Store staff and admins can view all sale event items" ON public.sale_event_items;
CREATE POLICY "Store staff and admins can view all sale event items"
ON public.sale_event_items
FOR SELECT
TO authenticated
USING (
    public.is_admin()
    OR public.is_store_owner(store_id)
    OR public.is_store_assistant_user(store_id, auth.uid())
);
