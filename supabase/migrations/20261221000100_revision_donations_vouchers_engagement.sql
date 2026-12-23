-- ==============================================================================
-- Migration: 20261221000100_revision_donations_vouchers_engagement.sql
-- Description:
--   1. Create public.donation_disbursements table with RLS and
--      donation-disbursements public read-only Storage bucket (Item #1)
--   2. Update store_vouchers_owner_policy to allow Admin access (Item #2)
--   3. Add engagement sync columns to public.store_contents (Item #4)
-- ==============================================================================

-- ------------------------------------------------------------------------------
-- 1. DONATION DISBURSEMENTS TABLE, RLS & STORAGE BUCKET (Item #1)
-- ------------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS public.donation_disbursements (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    store_id UUID NOT NULL REFERENCES public.stores(id) ON DELETE CASCADE,
    disbursed_at DATE NOT NULL,
    amount NUMERIC(12,2) NOT NULL CHECK (amount > 0),
    note TEXT NOT NULL,
    proof_photo_url TEXT NOT NULL,
    created_by_admin_email TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_donation_disbursements_store_date
ON public.donation_disbursements (store_id, disbursed_at DESC);

ALTER TABLE public.donation_disbursements ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON public.donation_disbursements FROM anon, authenticated;
GRANT SELECT ON public.donation_disbursements TO authenticated;
GRANT ALL ON public.donation_disbursements TO service_role;

DROP POLICY IF EXISTS donation_disbursements_select_authorized ON public.donation_disbursements;
CREATE POLICY donation_disbursements_select_authorized
ON public.donation_disbursements
FOR SELECT
TO authenticated
USING (
    public.is_admin()
    OR public.is_store_owner(store_id)
    OR public.is_store_assistant_user(store_id, auth.uid())
);

INSERT INTO storage.buckets (
    id,
    name,
    public,
    file_size_limit,
    allowed_mime_types
)
VALUES (
    'donation-disbursements',
    'donation-disbursements',
    true,
    5242880,
    ARRAY[
        'image/jpeg',
        'image/png',
        'image/webp'
    ]
)
ON CONFLICT (id) DO UPDATE
SET
    public = EXCLUDED.public,
    file_size_limit = EXCLUDED.file_size_limit,
    allowed_mime_types = EXCLUDED.allowed_mime_types;

-- Public read-only access; writes must go through service_role/Admin only.
DROP POLICY IF EXISTS "Public can read donation disbursement objects" ON storage.objects;
CREATE POLICY "Public can read donation disbursement objects"
ON storage.objects
FOR SELECT
USING (
    bucket_id = 'donation-disbursements'
);

-- ------------------------------------------------------------------------------
-- 2. STORE VOUCHERS RLS: ALLOW ADMIN ACCESS (Item #2)
-- ------------------------------------------------------------------------------

DROP POLICY IF EXISTS store_vouchers_owner_policy ON public.store_vouchers;
CREATE POLICY store_vouchers_owner_policy
ON public.store_vouchers
FOR ALL
TO authenticated
USING (
    public.is_admin()
    OR public.is_store_owner(store_id)
    OR public.is_store_assistant_user(store_id, auth.uid())
)
WITH CHECK (
    public.is_admin()
    OR public.is_store_owner(store_id)
    OR public.is_store_assistant_user(store_id, auth.uid())
);

-- ------------------------------------------------------------------------------
-- 3. STORE CONTENTS ENGAGEMENT SYNC COLUMNS (Item #4)
-- ------------------------------------------------------------------------------

ALTER TABLE public.store_contents
    ADD COLUMN IF NOT EXISTS last_synced_at TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS sync_status VARCHAR(20) NOT NULL DEFAULT 'pending',
    ADD COLUMN IF NOT EXISTS sync_error TEXT;

ALTER TABLE public.store_contents DROP CONSTRAINT IF EXISTS store_contents_sync_status_check;
ALTER TABLE public.store_contents ADD CONSTRAINT store_contents_sync_status_check CHECK (
    sync_status IN ('pending', 'synced', 'unsupported', 'failed')
);

NOTIFY pgrst, 'reload schema';
