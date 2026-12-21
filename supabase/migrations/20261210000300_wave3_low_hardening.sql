-- ==============================================================================
-- Migration: 20261210000300_wave3_low_hardening.sql
-- Description (Wave 3 Low Security & Integrity Hardening):
--   1. [L-05] Restrict public.user_roles SELECT policy to own rows or admins
--   2. [L-06] Add partial UNIQUE indexes on orders.idempotency_key,
--      payments.(provider, provider_transaction_id),
--      donations.provider_transaction_id, and webhook_jobs.event_key
--   3. [L-NEW-01] Make public.reserve_voucher_quota idempotent when
--      orders.voucher_quota_reserved is already TRUE
-- ==============================================================================

-- ------------------------------------------------------------------------------
-- 1. [L-05] USER_ROLES RLS: RESTRICT SELECT TO OWN ROLES OR ADMINS
-- ------------------------------------------------------------------------------

DROP POLICY IF EXISTS "Authenticated users can read user roles" ON public.user_roles;
DROP POLICY IF EXISTS "Users read own roles or admins read all" ON public.user_roles;

CREATE POLICY "Users read own roles or admins read all"
ON public.user_roles
FOR SELECT
TO authenticated
USING (user_id = auth.uid() OR public.is_admin());

-- ------------------------------------------------------------------------------
-- 2. [L-06] PARTIAL UNIQUE INDEXES FOR IDEMPOTENCY & PROVIDER TRANSACTION IDS
-- ------------------------------------------------------------------------------

DROP INDEX IF EXISTS public.idx_orders_idempotency_key;
CREATE UNIQUE INDEX IF NOT EXISTS idx_orders_idempotency_key
ON public.orders (idempotency_key)
WHERE idempotency_key IS NOT NULL;

CREATE UNIQUE INDEX IF NOT EXISTS idx_payments_provider_tx_id_unique
ON public.payments (provider, provider_transaction_id)
WHERE provider_transaction_id IS NOT NULL;

CREATE UNIQUE INDEX IF NOT EXISTS idx_donations_provider_tx_id_unique
ON public.donations (provider_transaction_id)
WHERE provider_transaction_id IS NOT NULL;

ALTER TABLE public.webhook_jobs
ADD COLUMN IF NOT EXISTS event_key TEXT;

CREATE UNIQUE INDEX IF NOT EXISTS idx_webhook_jobs_event_key_unique
ON public.webhook_jobs (event_key)
WHERE event_key IS NOT NULL;

-- ------------------------------------------------------------------------------
-- 3. [L-NEW-01] RESERVE_VOUCHER_QUOTA: IDEMPOTENCY GUARD
-- ------------------------------------------------------------------------------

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
    SELECT id, user_id, voucher_quota_reserved
    INTO v_order
    FROM public.orders
    WHERE id = p_order_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RETURN false;
    END IF;

    IF COALESCE(v_order.voucher_quota_reserved, FALSE) THEN
        RETURN TRUE;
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

REVOKE EXECUTE ON FUNCTION public.reserve_voucher_quota(UUID, UUID) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.reserve_voucher_quota(UUID, UUID) TO service_role;

NOTIFY pgrst, 'reload schema';
