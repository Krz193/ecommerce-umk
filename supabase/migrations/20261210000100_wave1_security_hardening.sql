-- ==============================================================================
-- Migration: 20261210000100_wave1_security_hardening.sql
-- Description (Wave 1 Security Hardening):
--   1. [C-02] Drop permissive client INSERT/UPDATE/DELETE policies on
--      storage.objects for bucket 'store-contents' (keep public SELECT only)
--   2. [H-06] Harden product_reviews RLS INSERT/UPDATE policies + BEFORE UPDATE
--      column-level guard trigger
--   3. [H-07] Fix training_participants INSERT policy (OR -> AND) and apply
--      least-privilege grants on trainings and training_participants
--   4. [H-08] Tighten assistance_logs INSERT policy & log_assistance_activity
--      RPC store ownership/assistant membership verification
--   5. [H-09] Restrict public.stores SELECT grants for anon/authenticated to
--      non-sensitive columns (exclude payout_* and balance)
-- ==============================================================================

-- ------------------------------------------------------------------------------
-- 1. [C-02] STORE-CONTENTS STORAGE BUCKET: DENY CLIENT WRITES (LEAST PRIVILEGE)
-- ------------------------------------------------------------------------------

DROP POLICY IF EXISTS "Assistants and store owners can upload store content objects" ON storage.objects;
DROP POLICY IF EXISTS "Assistants and store owners can update store content objects" ON storage.objects;
DROP POLICY IF EXISTS "Assistants and store owners can delete store content objects" ON storage.objects;

-- ------------------------------------------------------------------------------
-- 2. [H-06] PRODUCT_REVIEWS RLS & BEFORE UPDATE COLUMN GUARD
-- ------------------------------------------------------------------------------

DROP POLICY IF EXISTS "Buyers can insert review for delivered order" ON public.product_reviews;
DROP POLICY IF EXISTS "Buyers can insert review for completed order" ON public.product_reviews;

CREATE POLICY "Buyers can insert review for completed order"
ON public.product_reviews
FOR INSERT
TO authenticated
WITH CHECK (
    auth.uid() = user_id
    AND EXISTS (
        SELECT 1
        FROM public.orders o
        JOIN public.order_items oi ON oi.order_id = o.id
        WHERE o.id = product_reviews.order_id
          AND o.user_id = auth.uid()
          AND o.status = 'completed'
          AND oi.product_id = product_reviews.product_id
    )
);

DROP POLICY IF EXISTS "Buyers or store owners can update review" ON public.product_reviews;
DROP POLICY IF EXISTS "Buyers can update own review" ON public.product_reviews;
DROP POLICY IF EXISTS "Store owners and assistants can reply to product reviews" ON public.product_reviews;
DROP POLICY IF EXISTS "Admins can update product reviews" ON public.product_reviews;

CREATE POLICY "Buyers can update own review"
ON public.product_reviews
FOR UPDATE
TO authenticated
USING (auth.uid() = user_id)
WITH CHECK (auth.uid() = user_id);

CREATE POLICY "Store owners and assistants can reply to product reviews"
ON public.product_reviews
FOR UPDATE
TO authenticated
USING (
    EXISTS (
        SELECT 1
        FROM public.products p
        JOIN public.stores s ON s.id = p.store_id
        WHERE p.id = product_reviews.product_id
          AND (
              s.owner_id = auth.uid()
              OR public.is_store_assistant_user(s.id, auth.uid())
          )
    )
)
WITH CHECK (
    EXISTS (
        SELECT 1
        FROM public.products p
        JOIN public.stores s ON s.id = p.store_id
        WHERE p.id = product_reviews.product_id
          AND (
              s.owner_id = auth.uid()
              OR public.is_store_assistant_user(s.id, auth.uid())
          )
    )
);

CREATE POLICY "Admins can update product reviews"
ON public.product_reviews
FOR UPDATE
TO authenticated
USING (public.is_admin())
WITH CHECK (public.is_admin());

CREATE OR REPLACE FUNCTION public.enforce_product_review_update_guard()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_uid UUID := auth.uid();
    v_is_buyer BOOLEAN := FALSE;
    v_is_store_staff BOOLEAN := FALSE;
BEGIN
    -- Backend service_role / SQL jobs and Admins bypass
    IF v_uid IS NULL
       OR COALESCE(current_setting('request.jwt.claim.role', true), '') = 'service_role'
       OR public.is_admin()
    THEN
        RETURN NEW;
    END IF;

    -- Immutable / admin-only columns
    IF NEW.id IS DISTINCT FROM OLD.id
       OR NEW.order_id IS DISTINCT FROM OLD.order_id
       OR NEW.product_id IS DISTINCT FROM OLD.product_id
       OR NEW.user_id IS DISTINCT FROM OLD.user_id
       OR NEW.is_approved IS DISTINCT FROM OLD.is_approved
       OR NEW.created_at IS DISTINCT FROM OLD.created_at
    THEN
        RAISE EXCEPTION 'Atribut ulasan yang dilindungi hanya dapat diubah oleh Admin atau sistem';
    END IF;

    v_is_buyer := (OLD.user_id = v_uid);

    SELECT EXISTS (
        SELECT 1
        FROM public.products p
        JOIN public.stores s ON s.id = p.store_id
        WHERE p.id = OLD.product_id
          AND (
              s.owner_id = v_uid
              OR public.is_store_assistant_user(s.id, v_uid)
          )
    ) INTO v_is_store_staff;

    IF NOT v_is_buyer AND NOT v_is_store_staff THEN
        RAISE EXCEPTION 'Anda tidak memiliki izin untuk mengubah ulasan ini';
    END IF;

    IF NOT v_is_buyer
       AND (
           NEW.rating IS DISTINCT FROM OLD.rating
           OR NEW.comment IS DISTINCT FROM OLD.comment
       )
    THEN
        RAISE EXCEPTION 'Hanya pembeli yang dapat mengubah rating atau komentar ulasan';
    END IF;

    IF NOT v_is_store_staff
       AND (
           NEW.seller_reply IS DISTINCT FROM OLD.seller_reply
           OR NEW.seller_replied_at IS DISTINCT FROM OLD.seller_replied_at
       )
    THEN
        RAISE EXCEPTION 'Hanya pemilik atau asisten toko yang dapat mengubah balasan penjual';
    END IF;

    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_enforce_product_review_update_guard ON public.product_reviews;
CREATE TRIGGER trg_enforce_product_review_update_guard
    BEFORE UPDATE ON public.product_reviews
    FOR EACH ROW
    EXECUTE FUNCTION public.enforce_product_review_update_guard();

-- ------------------------------------------------------------------------------
-- 3. [H-07] TRAININGS & TRAINING_PARTICIPANTS RLS + LEAST-PRIVILEGE GRANTS
-- ------------------------------------------------------------------------------

DROP POLICY IF EXISTS "Store owners can register for trainings" ON public.training_participants;
CREATE POLICY "Store owners can register for trainings"
ON public.training_participants
FOR INSERT
TO authenticated
WITH CHECK (
    user_id = auth.uid()
    AND EXISTS (
        SELECT 1
        FROM public.stores s
        WHERE s.id = training_participants.store_id
          AND s.owner_id = auth.uid()
    )
);

REVOKE ALL ON public.trainings, public.training_participants FROM anon, authenticated;
GRANT SELECT ON public.trainings TO anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.training_participants TO authenticated;

-- ------------------------------------------------------------------------------
-- 4. [H-08] ASSISTANCE_LOGS INSERT POLICY & LOG_ASSISTANCE_ACTIVITY RPC
-- ------------------------------------------------------------------------------

DROP POLICY IF EXISTS "Assistants can insert assistance logs" ON public.assistance_logs;
CREATE POLICY "Assistants can insert assistance logs"
ON public.assistance_logs
FOR INSERT
TO authenticated
WITH CHECK (
    auth.uid() = assistant_id
    AND (
        public.is_store_assistant_user(store_id, auth.uid())
        OR public.is_store_owner(store_id)
    )
);

CREATE OR REPLACE FUNCTION public.log_assistance_activity(
    p_store_id UUID,
    p_action_type TEXT,
    p_title TEXT,
    p_description TEXT DEFAULT NULL,
    p_metadata JSONB DEFAULT '{}'::jsonb
)
RETURNS public.assistance_logs
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_uid UUID := auth.uid();
    v_new_log public.assistance_logs;
BEGIN
    IF v_uid IS NULL THEN
        RAISE EXCEPTION 'Authentication required';
    END IF;

    IF p_store_id IS NULL THEN
        RAISE EXCEPTION 'store_id is required';
    END IF;

    IF NOT (
        public.is_store_assistant_user(p_store_id, v_uid)
        OR public.is_store_owner(p_store_id)
    ) THEN
        RAISE EXCEPTION 'Unauthorized: user is neither an assistant nor owner of this store';
    END IF;

    INSERT INTO public.assistance_logs (
        assistant_id,
        store_id,
        action_type,
        title,
        description,
        metadata
    )
    VALUES (
        v_uid,
        p_store_id,
        p_action_type,
        p_title,
        p_description,
        COALESCE(p_metadata, '{}'::jsonb)
    )
    RETURNING * INTO v_new_log;

    RETURN v_new_log;
END;
$$;

REVOKE EXECUTE ON FUNCTION public.log_assistance_activity(UUID, TEXT, TEXT, TEXT, JSONB) FROM public, anon;
GRANT EXECUTE ON FUNCTION public.log_assistance_activity(UUID, TEXT, TEXT, TEXT, JSONB) TO authenticated;

-- ------------------------------------------------------------------------------
-- 5. [H-09] PUBLIC.STORES COLUMN-LEVEL SELECT RESTRICTION
-- ------------------------------------------------------------------------------

REVOKE SELECT ON public.stores FROM anon, authenticated;

GRANT SELECT (
    id,
    owner_id,
    name,
    slug,
    description,
    logo_url,
    banner_url,
    phone,
    address,
    status,
    created_at,
    updated_at,
    suspended_at,
    postal_code,
    latitude,
    longitude,
    notes,
    biteship_area_id,
    province,
    city,
    district,
    local_ojek_enabled,
    local_ojek_rates,
    local_ekspedisi_enabled,
    local_ekspedisi_rates
) ON public.stores TO anon, authenticated;

GRANT SELECT ON public.stores TO service_role;

NOTIFY pgrst, 'reload schema';
