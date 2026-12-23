-- ==============================================================================
-- Migration: 20261209000100_production_financial_and_logistics_hardening.sql
-- Description (Phase 1 Production Financial, Payment & Logistics Hardening):
--   1. Lock all financial/payment columns on public.donations across all statuses
--   2. Remove store_vouchers_read_policy exposure & enforce 1x per-user voucher limit
--   3. Add atomic regular stock reservation/rollback, 1-pending-order-per-user
--      unique index, cancel_pending_order_atomic, and 15-min grace expiry sweep
--   4. Update process_order_payment_webhook & fn_notify_order_lifecycle for
--      pre-reserved stock and strict Midtrans capture fraud_status = 'accept'
--   5. Add atomic Biteship booking lock, webhook tracking RPC with
--      courier_not_found/cancelled recovery, and non-balance-mutating discrepancy
-- ==============================================================================

-- ------------------------------------------------------------------------------
-- 1. DONATIONS: LOCK FINANCIAL & PAYMENT COLUMNS ACROSS ALL STATUSES
-- ------------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.enforce_buyer_donation_mutation_guard()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_is_admin BOOLEAN := FALSE;
BEGIN
    -- Service role / backend SQL jobs have auth.uid() IS NULL
    IF auth.uid() IS NULL THEN
        RETURN NEW;
    END IF;

    SELECT EXISTS (
        SELECT 1 FROM public.users u
        WHERE u.id = auth.uid() AND u.role = 'admin'
    ) INTO v_is_admin;

    IF v_is_admin THEN
        RETURN NEW;
    END IF;

    IF OLD.status = 'distributed' THEN
        RAISE EXCEPTION 'Donasi yang sudah disalurkan tidak dapat diubah';
    END IF;

    IF NEW.user_id IS DISTINCT FROM OLD.user_id
       OR NEW.amount IS DISTINCT FROM OLD.amount
       OR NEW.store_id IS DISTINCT FROM OLD.store_id
       OR NEW.content_id IS DISTINCT FROM OLD.content_id
       OR NEW.status IS DISTINCT FROM OLD.status
       OR NEW.donation_number IS DISTINCT FROM OLD.donation_number
       OR NEW.payment_type IS DISTINCT FROM OLD.payment_type
       OR NEW.payment_channel IS DISTINCT FROM OLD.payment_channel
       OR NEW.va_number IS DISTINCT FROM OLD.va_number
       OR NEW.biller_code IS DISTINCT FROM OLD.biller_code
       OR NEW.qr_url IS DISTINCT FROM OLD.qr_url
       OR NEW.deeplink_url IS DISTINCT FROM OLD.deeplink_url
       OR NEW.provider_transaction_id IS DISTINCT FROM OLD.provider_transaction_id
       OR NEW.payment_raw_response IS DISTINCT FROM OLD.payment_raw_response
       OR NEW.expired_at IS DISTINCT FROM OLD.expired_at
       OR NEW.paid_at IS DISTINCT FROM OLD.paid_at
       OR NEW.distributed_at IS DISTINCT FROM OLD.distributed_at
       OR NEW.distributed_amount IS DISTINCT FROM OLD.distributed_amount
    THEN
        RAISE EXCEPTION 'Atribut finansial dan status pembayaran donasi hanya dapat diperbarui oleh sistem pembayaran';
    END IF;

    RETURN NEW;
END;
$$;

-- ------------------------------------------------------------------------------
-- 2. STORE VOUCHERS: CLOSE PUBLIC CODE LISTING & ENFORCE 1X PER-USER LIMIT
-- ------------------------------------------------------------------------------

DROP POLICY IF EXISTS store_vouchers_read_policy ON public.store_vouchers;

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

CREATE OR REPLACE FUNCTION public.reserve_voucher_quota(
    p_voucher_id UUID,
    p_order_id UUID
)
RETURNS BOOLEAN
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_order RECORD;
    v_updated_voucher UUID;
BEGIN
    SELECT id, user_id
    INTO v_order
    FROM public.orders
    WHERE id = p_order_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RETURN false;
    END IF;

    IF EXISTS (
        SELECT 1
        FROM public.orders o
        WHERE o.user_id = v_order.user_id
          AND o.id <> p_order_id
          AND o.voucher_id = p_voucher_id
          AND (
              o.payment_status = 'paid'
              OR (o.payment_status = 'pending' AND o.status <> 'cancelled')
          )
    ) THEN
        RETURN false;
    END IF;

    UPDATE public.store_vouchers
    SET used_count = used_count + 1,
        updated_at = NOW()
    WHERE id = p_voucher_id
      AND is_active = true
      AND (start_date IS NULL OR NOW() >= start_date)
      AND (end_date IS NULL OR NOW() <= end_date)
      AND (usage_limit IS NULL OR used_count < usage_limit)
    RETURNING id INTO v_updated_voucher;

    IF v_updated_voucher IS NULL THEN
        RETURN false;
    END IF;

    UPDATE public.orders
    SET voucher_quota_reserved = true
    WHERE id = p_order_id;

    RETURN true;
END;
$$;

-- ------------------------------------------------------------------------------
-- 3. ORDERS: STOCK RESERVATION, ATTEMPT TRACKING & 1 PENDING ORDER PER USER
-- ------------------------------------------------------------------------------

ALTER TABLE public.orders
ADD COLUMN IF NOT EXISTS stock_reserved BOOLEAN NOT NULL DEFAULT false,
ADD COLUMN IF NOT EXISTS biteship_booking_attempt INT NOT NULL DEFAULT 0;

CREATE UNIQUE INDEX IF NOT EXISTS idx_orders_one_pending_per_user
ON public.orders(user_id)
WHERE status = 'pending' AND payment_status = 'pending';

CREATE OR REPLACE FUNCTION public.reserve_order_stock(p_order_id UUID)
RETURNS BOOLEAN
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_order RECORD;
    v_item RECORD;
    v_item_count INT := 0;
    v_updated_product_id UUID;
BEGIN
    SELECT id, stock_reserved
    INTO v_order
    FROM public.orders
    WHERE id = p_order_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RETURN false;
    END IF;

    IF v_order.stock_reserved THEN
        RETURN true;
    END IF;

    BEGIN
        FOR v_item IN
            SELECT product_id, SUM(quantity)::INT AS total_qty
            FROM public.order_items
            WHERE order_id = p_order_id
              AND product_id IS NOT NULL
            GROUP BY product_id
            ORDER BY product_id ASC
        LOOP
            v_item_count := v_item_count + 1;

            UPDATE public.products
            SET stock = stock - v_item.total_qty,
                updated_at = NOW()
            WHERE id = v_item.product_id
              AND stock >= v_item.total_qty
            RETURNING id INTO v_updated_product_id;

            IF v_updated_product_id IS NULL THEN
                RAISE EXCEPTION 'Insufficient stock for product %', v_item.product_id;
            END IF;
        END LOOP;
    EXCEPTION WHEN OTHERS THEN
        RETURN false;
    END;

    IF v_item_count = 0 THEN
        RETURN false;
    END IF;

    UPDATE public.orders
    SET stock_reserved = true,
        updated_at = NOW()
    WHERE id = p_order_id;

    RETURN true;
END;
$$;

CREATE OR REPLACE FUNCTION public.rollback_order_stock(p_order_id UUID)
RETURNS BOOLEAN
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_order RECORD;
    v_item RECORD;
BEGIN
    SELECT id, stock_reserved
    INTO v_order
    FROM public.orders
    WHERE id = p_order_id
    FOR UPDATE;

    IF NOT FOUND OR NOT v_order.stock_reserved THEN
        RETURN false;
    END IF;

    FOR v_item IN
        SELECT product_id, SUM(quantity)::INT AS total_qty
        FROM public.order_items
        WHERE order_id = p_order_id
          AND product_id IS NOT NULL
        GROUP BY product_id
        ORDER BY product_id ASC
    LOOP
        UPDATE public.products
        SET stock = stock + v_item.total_qty,
            updated_at = NOW()
        WHERE id = v_item.product_id;
    END LOOP;

    UPDATE public.orders
    SET stock_reserved = false,
        updated_at = NOW()
    WHERE id = p_order_id;

    RETURN true;
END;
$$;

REVOKE EXECUTE ON FUNCTION public.reserve_order_stock(UUID) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.reserve_order_stock(UUID) TO service_role;

REVOKE EXECUTE ON FUNCTION public.rollback_order_stock(UUID) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.rollback_order_stock(UUID) TO service_role;

-- ------------------------------------------------------------------------------
-- 4. ATOMIC PENDING ORDER CANCEL & 15-MIN GRACE EXPIRY SWEEP (SERVICE_ROLE ONLY)
-- ------------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.cancel_pending_order_atomic(
    p_order_id UUID,
    p_user_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_order public.orders;
    v_payment public.payments;
BEGIN
    SELECT * INTO v_order
    FROM public.orders
    WHERE id = p_order_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'code', 'not_found', 'error', 'Pesanan tidak ditemukan');
    END IF;

    IF v_order.user_id <> p_user_id THEN
        RETURN jsonb_build_object('ok', false, 'code', 'forbidden', 'error', 'Akses ditolak');
    END IF;

    IF v_order.status <> 'pending' OR v_order.payment_status <> 'pending' THEN
        RETURN jsonb_build_object(
            'ok', false,
            'code', 'not_pending',
            'error', 'Hanya pesanan yang belum dibayar yang dapat dibatalkan'
        );
    END IF;

    SELECT * INTO v_payment
    FROM public.payments
    WHERE order_id = v_order.id
    ORDER BY created_at DESC
    LIMIT 1
    FOR UPDATE;

    IF FOUND AND v_payment.status <> 'pending' THEN
        RETURN jsonb_build_object(
            'ok', false,
            'code', 'payment_not_pending',
            'error', 'Status pembayaran sudah berubah dan tidak dapat dibatalkan'
        );
    END IF;

    PERFORM public.rollback_order_stock(v_order.id);
    PERFORM public.rollback_order_flash_sale_quota(v_order.id);
    PERFORM public.rollback_voucher_quota(v_order.id);

    IF v_payment.id IS NOT NULL THEN
        UPDATE public.payments
        SET status = 'failed'
        WHERE id = v_payment.id;
    END IF;

    UPDATE public.orders
    SET status = 'cancelled',
        payment_status = 'failed',
        cancelled_at = COALESCE(cancelled_at, NOW()),
        updated_at = NOW()
    WHERE id = v_order.id
    RETURNING * INTO v_order;

    RETURN jsonb_build_object(
        'ok', true,
        'order', to_jsonb(v_order)
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.sweep_expired_pending_orders()
RETURNS INT
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_row RECORD;
    v_count INT := 0;
BEGIN
    FOR v_row IN
        SELECT o.id AS order_id, p.id AS payment_id
        FROM public.orders o
        JOIN public.payments p ON p.order_id = o.id
        WHERE o.status = 'pending'
          AND o.payment_status = 'pending'
          AND p.status = 'pending'
          AND p.expired_at IS NOT NULL
          AND p.expired_at < NOW() - INTERVAL '15 minutes'
        ORDER BY p.expired_at ASC
        LIMIT 50
        FOR UPDATE OF o SKIP LOCKED
    LOOP
        PERFORM public.rollback_order_stock(v_row.order_id);
        PERFORM public.rollback_order_flash_sale_quota(v_row.order_id);
        PERFORM public.rollback_voucher_quota(v_row.order_id);

        UPDATE public.payments
        SET status = 'expired'
        WHERE id = v_row.payment_id
          AND status = 'pending';

        UPDATE public.orders
        SET status = 'cancelled',
            payment_status = 'expired',
            cancelled_at = COALESCE(cancelled_at, NOW()),
            updated_at = NOW()
        WHERE id = v_row.order_id
          AND status = 'pending'
          AND payment_status = 'pending';

        v_count := v_count + 1;
    END LOOP;

    RETURN v_count;
END;
$$;

REVOKE EXECUTE ON FUNCTION public.cancel_pending_order_atomic(UUID, UUID) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.cancel_pending_order_atomic(UUID, UUID) TO service_role;

REVOKE EXECUTE ON FUNCTION public.sweep_expired_pending_orders() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.sweep_expired_pending_orders() TO service_role;

-- ------------------------------------------------------------------------------
-- 5. UPDATE PAYMENT WEBHOOK & LIFECYCLE TRIGGER FOR PRE-RESERVED STOCK & FRAUD
-- ------------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.process_order_payment_webhook(
    p_order_number TEXT,
    p_transaction_status TEXT,
    p_fraud_status TEXT DEFAULT NULL,
    p_gross_amount NUMERIC DEFAULT NULL,
    p_raw_response JSONB DEFAULT '{}'::jsonb
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_order public.orders;
    v_payment public.payments;
    v_item RECORD;
    v_item_count INT := 0;
    v_updated_product_id UUID;
    v_is_paid_event BOOLEAN;
    v_is_expire BOOLEAN;
    v_is_fail BOOLEAN;
    v_next_status TEXT;
BEGIN
    SELECT * INTO v_order
    FROM public.orders
    WHERE order_number = p_order_number
    FOR UPDATE;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'code', 'not_found', 'error', 'Order not found');
    END IF;

    SELECT * INTO v_payment
    FROM public.payments
    WHERE order_id = v_order.id
    ORDER BY created_at DESC
    LIMIT 1
    FOR UPDATE;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'code', 'not_found', 'error', 'Payment not found');
    END IF;

    IF p_gross_amount IS NULL OR ROUND(p_gross_amount) <> ROUND(v_payment.amount) THEN
        RETURN jsonb_build_object(
            'ok', false,
            'code', 'amount_mismatch',
            'error', 'Gross amount mismatch'
        );
    END IF;

    -- Idempotent / forward-only guard
    IF v_payment.status = 'paid'
       OR v_order.payment_status = 'paid'
       OR v_order.status IN ('shipped', 'completed')
    THEN
        RETURN jsonb_build_object(
            'ok', true,
            'ignored', true,
            'message', 'Payment already settled or finalized',
            'payment', to_jsonb(v_payment),
            'order', to_jsonb(v_order)
        );
    END IF;

    v_is_paid_event := (p_transaction_status = 'settlement')
        OR (p_transaction_status = 'capture' AND p_fraud_status = 'accept');
    v_is_expire := (p_transaction_status = 'expire');
    v_is_fail := (p_transaction_status IN ('cancel', 'deny'));

    IF v_is_paid_event THEN
        IF v_order.status = 'cancelled' OR v_payment.status IN ('expired', 'failed') THEN
            RETURN jsonb_build_object(
                'ok', false,
                'code', 'order_already_closed',
                'error', 'Cannot settle an already cancelled or expired order'
            );
        END IF;

        -- Backward-compatible deduction for legacy unreserved orders only
        IF NOT COALESCE(v_order.stock_reserved, false) THEN
            FOR v_item IN
                SELECT id, product_id, quantity
                FROM public.order_items
                WHERE order_id = v_order.id
                ORDER BY product_id ASC
            LOOP
                v_item_count := v_item_count + 1;

                UPDATE public.products
                SET stock = stock - v_item.quantity,
                    updated_at = NOW()
                WHERE id = v_item.product_id
                  AND stock >= v_item.quantity
                RETURNING id INTO v_updated_product_id;

                IF v_updated_product_id IS NULL THEN
                    RAISE EXCEPTION 'Insufficient stock for product %', v_item.product_id;
                END IF;
            END LOOP;

            IF v_item_count = 0 THEN
                RETURN jsonb_build_object(
                    'ok', false,
                    'code', 'order_items_not_found',
                    'error', 'Order items not found'
                );
            END IF;
        END IF;

        DELETE FROM public.cart_items
        WHERE cart_id IN (
            SELECT id
            FROM public.carts
            WHERE user_id = v_order.user_id
              AND store_id = v_order.store_id
        );

        UPDATE public.payments
        SET status = 'paid',
            paid_at = COALESCE(paid_at, NOW()),
            raw_response = COALESCE(p_raw_response, raw_response)
        WHERE id = v_payment.id
        RETURNING * INTO v_payment;

        UPDATE public.orders
        SET status = 'processing',
            payment_status = 'paid',
            paid_at = COALESCE(paid_at, NOW()),
            updated_at = NOW()
        WHERE id = v_order.id
        RETURNING * INTO v_order;

    ELSIF v_is_expire OR v_is_fail THEN
        v_next_status := CASE WHEN v_is_expire THEN 'expired' ELSE 'failed' END;

        PERFORM public.rollback_order_stock(v_order.id);
        PERFORM public.rollback_order_flash_sale_quota(v_order.id);
        PERFORM public.rollback_voucher_quota(v_order.id);

        UPDATE public.payments
        SET status = v_next_status,
            raw_response = COALESCE(p_raw_response, raw_response)
        WHERE id = v_payment.id
        RETURNING * INTO v_payment;

        UPDATE public.orders
        SET status = 'cancelled',
            payment_status = v_next_status,
            cancelled_at = COALESCE(cancelled_at, NOW()),
            updated_at = NOW()
        WHERE id = v_order.id
        RETURNING * INTO v_order;
    ELSE
        UPDATE public.payments
        SET raw_response = COALESCE(p_raw_response, raw_response)
        WHERE id = v_payment.id
        RETURNING * INTO v_payment;
    END IF;

    RETURN jsonb_build_object(
        'ok', true,
        'ignored', false,
        'payment', to_jsonb(v_payment),
        'order', to_jsonb(v_order)
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_notify_order_lifecycle()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_order_route TEXT;
    v_seller_route TEXT;
    v_meta JSONB;
    v_tracking_msg TEXT;
BEGIN
    v_order_route := '/orders/' || NEW.id;
    v_seller_route := '/seller/orders/' || NEW.id;
    v_meta := jsonb_build_object('order_id', NEW.id, 'order_number', NEW.order_number);

    IF TG_OP = 'INSERT' THEN
        PERFORM public.create_notification(
            NEW.user_id,
            'transaction',
            'order_created',
            'Pesanan Menunggu Pembayaran',
            'Pesanan ' || NEW.order_number || ' berhasil dibuat. Segera selesaikan pembayaran sebelum kedaluwarsa.',
            v_order_route,
            v_meta
        );

        PERFORM public.notify_store_stakeholders(
            NEW.store_id,
            'transaction',
            'seller_new_order',
            'Pesanan Baru Masuk',
            'Pesanan baru ' || NEW.order_number || ' telah dibuat dan sedang menunggu pembayaran pembeli.',
            v_seller_route,
            v_meta
        );
        RETURN NEW;
    END IF;

    IF NEW.payment_status IS DISTINCT FROM OLD.payment_status THEN
        IF NEW.payment_status = 'paid' THEN
            PERFORM public.create_notification(
                NEW.user_id,
                'transaction',
                'payment_paid',
                'Pembayaran Berhasil',
                'Pembayaran pesanan ' || NEW.order_number || ' telah diterima. Penjual akan segera memproses pesanan Anda.',
                v_order_route,
                v_meta
            );

            PERFORM public.notify_store_stakeholders(
                NEW.store_id,
                'transaction',
                'seller_order_paid',
                'Pesanan Telah Dibayar',
                'Pesanan ' || NEW.order_number || ' sudah dibayar! Segera siapkan dan kirim barang.',
                v_seller_route,
                v_meta
            );
        ELSIF NEW.payment_status IN ('expired', 'failed') THEN
            PERFORM public.rollback_order_stock(NEW.id);
            PERFORM public.rollback_order_flash_sale_quota(NEW.id);
            PERFORM public.rollback_voucher_quota(NEW.id);
            PERFORM public.create_notification(
                NEW.user_id,
                'transaction',
                'payment_' || NEW.payment_status,
                CASE WHEN NEW.payment_status = 'expired' THEN 'Pembayaran Kedaluwarsa' ELSE 'Pembayaran Gagal' END,
                'Pembayaran untuk pesanan ' || NEW.order_number || ' ' ||
                    CASE WHEN NEW.payment_status = 'expired' THEN 'telah melewati batas waktu.' ELSE 'gagal diproses.' END,
                v_order_route,
                v_meta
            );
        END IF;
    END IF;

    IF NEW.status IS DISTINCT FROM OLD.status THEN
        IF NEW.status = 'shipped' THEN
            PERFORM public.create_notification(
                NEW.user_id,
                'transaction',
                'order_shipped',
                'Pesanan Sedang Dikirim',
                'Pesanan ' || NEW.order_number || ' telah dikirim oleh penjual' ||
                    COALESCE(' (Resi: ' || NULLIF(NEW.tracking_number, '') || ')', '') || '.',
                v_order_route,
                v_meta
            );
        ELSIF NEW.status = 'completed' THEN
            PERFORM public.create_notification(
                NEW.user_id,
                'transaction',
                'order_completed',
                'Pesanan Selesai — Beri Ulasan',
                'Terima kasih! Pesanan ' || NEW.order_number || ' telah selesai. Yuk berikan rating & ulasan produk.',
                v_order_route,
                v_meta
            );

            PERFORM public.notify_store_stakeholders(
                NEW.store_id,
                'transaction',
                'seller_order_completed',
                'Pesanan Diselesaikan Pembeli',
                'Pesanan ' || NEW.order_number || ' telah dikonfirmasi diterima oleh pembeli.',
                v_seller_route,
                v_meta
            );
        ELSIF NEW.status = 'cancelled' THEN
            PERFORM public.rollback_order_stock(NEW.id);
            PERFORM public.rollback_order_flash_sale_quota(NEW.id);
            PERFORM public.rollback_voucher_quota(NEW.id);
        END IF;
    END IF;

    IF NEW.tracking_status IS DISTINCT FROM OLD.tracking_status
       AND NEW.tracking_status IN ('allocated', 'picking_up', 'dropping_off', 'delivered') THEN
        v_tracking_msg := CASE NEW.tracking_status
            WHEN 'allocated' THEN 'Kurir telah ditugaskan untuk menjemput pesanan ' || NEW.order_number || '.'
            WHEN 'picking_up' THEN 'Kurir sedang dalam perjalanan menjemput pesanan ' || NEW.order_number || ' dari toko.'
            WHEN 'dropping_off' THEN 'Kurir sedang mengantarkan pesanan ' || NEW.order_number || ' ke alamat tujuan Anda.'
            WHEN 'delivered' THEN 'Kurir menandai pesanan ' || NEW.order_number || ' telah tiba di tujuan.'
        END;

        PERFORM public.create_notification(
            NEW.user_id,
            'transaction',
            'tracking_' || NEW.tracking_status,
            'Update Pengiriman Kurir',
            v_tracking_msg,
            v_order_route,
            v_meta || jsonb_build_object('tracking_status', NEW.tracking_status)
        );
    END IF;

    RETURN NEW;
END;
$$;

-- ------------------------------------------------------------------------------
-- 6. BITESHIP BOOKING LOCK, WEBHOOK TRACKING RECOVERY & DISCREPANCY WITHOUT BALANCE
-- ------------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.claim_order_biteship_booking(p_order_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_order public.orders;
    v_next_attempt INT;
BEGIN
    SELECT * INTO v_order
    FROM public.orders
    WHERE id = p_order_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'code', 'not_found', 'error', 'Order not found');
    END IF;

    IF v_order.payment_status <> 'paid' OR v_order.status <> 'processing' THEN
        RETURN jsonb_build_object(
            'ok', false,
            'code', 'invalid_state',
            'error', 'Pesanan belum lunas atau tidak berstatus diproses'
        );
    END IF;

    IF v_order.biteship_order_id IS NOT NULL THEN
        RETURN jsonb_build_object(
            'ok', false,
            'code', 'already_booked',
            'biteship_order_id', v_order.biteship_order_id,
            'error', 'Pesanan sudah memiliki booking Biteship aktif'
        );
    END IF;

    IF COALESCE(v_order.tracking_status, '') = 'booking_courier' THEN
        RETURN jsonb_build_object(
            'ok', false,
            'code', 'booking_in_progress',
            'error', 'Sedang memproses pemesanan kurir untuk pesanan ini. Mohon tunggu sebentar.'
        );
    END IF;

    v_next_attempt := COALESCE(v_order.biteship_booking_attempt, 0) + 1;

    UPDATE public.orders
    SET tracking_status = 'booking_courier',
        biteship_booking_attempt = v_next_attempt,
        updated_at = NOW()
    WHERE id = p_order_id;

    RETURN jsonb_build_object(
        'ok', true,
        'attempt', v_next_attempt
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.release_order_biteship_booking_lock(p_order_id UUID)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
    UPDATE public.orders
    SET tracking_status = 'pending',
        updated_at = NOW()
    WHERE id = p_order_id
      AND biteship_order_id IS NULL
      AND tracking_status = 'booking_courier';
END;
$$;

CREATE OR REPLACE FUNCTION public.apply_biteship_webhook_tracking(
    p_order_id UUID,
    p_tracking_status TEXT,
    p_biteship_order_id TEXT DEFAULT NULL,
    p_waybill_id TEXT DEFAULT NULL,
    p_driver_name TEXT DEFAULT NULL,
    p_driver_phone TEXT DEFAULT NULL,
    p_driver_plate TEXT DEFAULT NULL,
    p_tracking_url TEXT DEFAULT NULL,
    p_driver_lat DOUBLE PRECISION DEFAULT NULL,
    p_driver_lng DOUBLE PRECISION DEFAULT NULL,
    p_history_entries JSONB DEFAULT '[]'::jsonb,
    p_replace_history BOOLEAN DEFAULT false
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_order public.orders;
    v_norm_status TEXT := LOWER(TRIM(COALESCE(p_tracking_status, '')));
    v_history JSONB;
    v_next_order_status TEXT;
    v_is_failed_pickup BOOLEAN;
BEGIN
    SELECT * INTO v_order
    FROM public.orders
    WHERE id = p_order_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'code', 'not_found', 'error', 'Order not found');
    END IF;

    -- Prevent state downgrade after terminal order completion or cancellation
    IF v_order.status IN ('completed', 'cancelled') THEN
        RETURN jsonb_build_object(
            'ok', true,
            'ignored', true,
            'message', 'Order already in terminal state',
            'order', to_jsonb(v_order)
        );
    END IF;

    IF p_replace_history AND jsonb_typeof(p_history_entries) = 'array' AND jsonb_array_length(p_history_entries) > 0 THEN
        v_history := p_history_entries;
    ELSE
        v_history := COALESCE(v_order.tracking_history, '[]'::jsonb);
        IF p_history_entries IS NOT NULL AND jsonb_typeof(p_history_entries) = 'array' AND jsonb_array_length(p_history_entries) > 0 THEN
            v_history := v_history || p_history_entries;
        END IF;
    END IF;

    v_is_failed_pickup := v_norm_status IN ('courier_not_found', 'cancelled', 'rejected');

    IF v_is_failed_pickup AND v_order.payment_status = 'paid' THEN
        UPDATE public.orders
        SET status = 'processing',
            tracking_status = v_norm_status,
            biteship_order_id = NULL,
            waybill_id = NULL,
            tracking_number = NULL,
            tracking_history = v_history,
            updated_at = NOW()
        WHERE id = p_order_id
        RETURNING * INTO v_order;

        RETURN jsonb_build_object(
            'ok', true,
            'ignored', false,
            'recovered_for_rebook', true,
            'order', to_jsonb(v_order)
        );
    END IF;

    v_next_order_status := v_order.status;
    IF v_norm_status IN ('picking_up', 'allocated', 'dropping_off', 'picked', 'on_delivery')
       AND v_order.status = 'processing'
       AND v_order.payment_status = 'paid'
    THEN
        v_next_order_status := 'shipped';
    ELSIF v_norm_status = 'delivered' AND v_order.payment_status = 'paid' THEN
        v_next_order_status := 'completed';
    END IF;

    UPDATE public.orders
    SET tracking_status = COALESCE(NULLIF(v_norm_status, ''), tracking_status),
        status = v_next_order_status,
        shipped_at = CASE
            WHEN v_next_order_status = 'shipped' AND shipped_at IS NULL THEN NOW()
            ELSE shipped_at
        END,
        completed_at = CASE
            WHEN v_next_order_status = 'completed' AND completed_at IS NULL THEN NOW()
            ELSE completed_at
        END,
        biteship_order_id = COALESCE(biteship_order_id, NULLIF(TRIM(p_biteship_order_id), '')),
        waybill_id = COALESCE(NULLIF(TRIM(p_waybill_id), ''), waybill_id),
        tracking_number = COALESCE(NULLIF(TRIM(p_waybill_id), ''), tracking_number),
        driver_name = COALESCE(NULLIF(TRIM(p_driver_name), ''), driver_name),
        driver_phone = COALESCE(NULLIF(TRIM(p_driver_phone), ''), driver_phone),
        driver_vehicle_plate = COALESCE(NULLIF(TRIM(p_driver_plate), ''), driver_vehicle_plate),
        tracking_url = COALESCE(NULLIF(TRIM(p_tracking_url), ''), tracking_url),
        driver_latitude = COALESCE(p_driver_lat, driver_latitude),
        driver_longitude = COALESCE(p_driver_lng, driver_longitude),
        driver_last_updated = CASE
            WHEN p_driver_lat IS NOT NULL AND p_driver_lng IS NOT NULL THEN NOW()
            ELSE driver_last_updated
        END,
        tracking_history = v_history,
        updated_at = NOW()
    WHERE id = p_order_id
    RETURNING * INTO v_order;

    RETURN jsonb_build_object(
        'ok', true,
        'ignored', false,
        'recovered_for_rebook', false,
        'order', to_jsonb(v_order)
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.apply_shipping_discrepancy(
    p_order_id UUID,
    p_actual_shipping_cost NUMERIC,
    p_discrepancy_amount NUMERIC,
    p_original_weight NUMERIC DEFAULT NULL,
    p_actual_weight NUMERIC DEFAULT NULL,
    p_notes TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_order RECORD;
BEGIN
    SELECT * INTO v_order
    FROM public.orders
    WHERE id = p_order_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Order % not found', p_order_id;
    END IF;

    IF EXISTS (
        SELECT 1
        FROM public.biteship_discrepancies
        WHERE order_id = p_order_id
          AND actual_shipping_cost = p_actual_shipping_cost
          AND discrepancy_amount = p_discrepancy_amount
    ) THEN
        RETURN jsonb_build_object(
            'success', true,
            'idempotent_skip', true,
            'order_id', p_order_id,
            'store_id', v_order.store_id,
            'original_shipping_cost', v_order.shipping_cost,
            'actual_shipping_cost', p_actual_shipping_cost,
            'discrepancy_amount', p_discrepancy_amount
        );
    END IF;

    UPDATE public.orders
    SET actual_shipping_cost = p_actual_shipping_cost,
        shipping_discrepancy = p_discrepancy_amount,
        updated_at = NOW()
    WHERE id = p_order_id;

    INSERT INTO public.biteship_discrepancies (
        order_id,
        original_shipping_cost,
        actual_shipping_cost,
        discrepancy_amount,
        original_weight,
        actual_weight,
        seller_balance_adjusted,
        notes
    ) VALUES (
        p_order_id,
        v_order.shipping_cost,
        p_actual_shipping_cost,
        p_discrepancy_amount,
        p_original_weight,
        p_actual_weight,
        FALSE,
        p_notes
    );

    RETURN jsonb_build_object(
        'success', true,
        'idempotent_skip', false,
        'order_id', p_order_id,
        'store_id', v_order.store_id,
        'original_shipping_cost', v_order.shipping_cost,
        'actual_shipping_cost', p_actual_shipping_cost,
        'discrepancy_amount', p_discrepancy_amount
    );
END;
$$;

REVOKE EXECUTE ON FUNCTION public.claim_order_biteship_booking(UUID) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.claim_order_biteship_booking(UUID) TO service_role;

REVOKE EXECUTE ON FUNCTION public.release_order_biteship_booking_lock(UUID) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.release_order_biteship_booking_lock(UUID) TO service_role;

REVOKE EXECUTE ON FUNCTION public.apply_biteship_webhook_tracking(UUID, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, DOUBLE PRECISION, DOUBLE PRECISION, JSONB, BOOLEAN) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.apply_biteship_webhook_tracking(UUID, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, DOUBLE PRECISION, DOUBLE PRECISION, JSONB, BOOLEAN) TO service_role;

REVOKE EXECUTE ON FUNCTION public.apply_shipping_discrepancy(UUID, NUMERIC, NUMERIC, NUMERIC, NUMERIC, TEXT) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.apply_shipping_discrepancy(UUID, NUMERIC, NUMERIC, NUMERIC, NUMERIC, TEXT) TO service_role;

NOTIFY pgrst, 'reload schema';
