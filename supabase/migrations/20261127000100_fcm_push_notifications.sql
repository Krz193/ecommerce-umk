-- FCM Push Notifications: device token storage, RPC registration, and statement-level pg_net dispatcher

CREATE EXTENSION IF NOT EXISTS pg_net;

CREATE TABLE IF NOT EXISTS public.user_fcm_tokens (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL REFERENCES public.users(id) ON DELETE CASCADE,
    token TEXT NOT NULL UNIQUE CHECK (char_length(token) BETWEEN 1 AND 4096),
    platform VARCHAR(10) NOT NULL DEFAULT 'android' CHECK (platform IN ('android', 'ios', 'web')),
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    last_seen_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_user_fcm_tokens_user_id
    ON public.user_fcm_tokens(user_id);

ALTER TABLE public.user_fcm_tokens ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON public.user_fcm_tokens FROM anon, authenticated;
GRANT SELECT, DELETE ON public.user_fcm_tokens TO authenticated;

DROP POLICY IF EXISTS user_fcm_tokens_select_own ON public.user_fcm_tokens;
CREATE POLICY user_fcm_tokens_select_own ON public.user_fcm_tokens
    FOR SELECT TO authenticated
    USING (user_id = auth.uid());

DROP POLICY IF EXISTS user_fcm_tokens_delete_own ON public.user_fcm_tokens;
CREATE POLICY user_fcm_tokens_delete_own ON public.user_fcm_tokens
    FOR DELETE TO authenticated
    USING (user_id = auth.uid());

-- No INSERT/UPDATE policy: writes only through register_fcm_token()

CREATE OR REPLACE FUNCTION public.register_fcm_token(
    p_token TEXT,
    p_platform TEXT DEFAULT 'android'
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_token TEXT;
BEGIN
    IF auth.uid() IS NULL THEN
        RAISE EXCEPTION 'Unauthorized';
    END IF;

    v_token := trim(COALESCE(p_token, ''));
    IF char_length(v_token) = 0 OR char_length(v_token) > 4096 THEN
        RAISE EXCEPTION 'Invalid token';
    END IF;

    IF p_platform IS NULL OR p_platform NOT IN ('android', 'ios', 'web') THEN
        RAISE EXCEPTION 'Invalid platform';
    END IF;

    INSERT INTO public.user_fcm_tokens (user_id, token, platform)
    VALUES (auth.uid(), v_token, p_platform)
    ON CONFLICT (token) DO UPDATE
        SET user_id = auth.uid(),
            platform = EXCLUDED.platform,
            last_seen_at = NOW();
END;
$$;

CREATE OR REPLACE FUNCTION public.unregister_fcm_token(
    p_token TEXT
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_token TEXT;
BEGIN
    IF auth.uid() IS NULL THEN
        RAISE EXCEPTION 'Unauthorized';
    END IF;

    v_token := trim(COALESCE(p_token, ''));
    IF char_length(v_token) = 0 THEN
        RETURN;
    END IF;

    DELETE FROM public.user_fcm_tokens
    WHERE token = v_token
      AND user_id = auth.uid();
END;
$$;

REVOKE EXECUTE ON FUNCTION public.register_fcm_token(TEXT, TEXT) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.unregister_fcm_token(TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.register_fcm_token(TEXT, TEXT) TO authenticated;
GRANT EXECUTE ON FUNCTION public.unregister_fcm_token(TEXT) TO authenticated;

-- Push dispatcher: never blocks or fails the notification insert.
CREATE OR REPLACE FUNCTION public.dispatch_push_notifications()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_ids UUID[];
    v_url TEXT;
    v_secret TEXT;
BEGIN
    SELECT array_agg(id) INTO v_ids FROM new_rows;
    IF v_ids IS NULL THEN
        RETURN NULL;
    END IF;

    SELECT decrypted_secret INTO v_url
    FROM vault.decrypted_secrets
    WHERE name = 'push_function_url';

    SELECT decrypted_secret INTO v_secret
    FROM vault.decrypted_secrets
    WHERE name = 'push_webhook_secret';

    IF v_url IS NULL OR v_secret IS NULL THEN
        RAISE LOG 'dispatch_push_notifications: vault secrets missing, push skipped';
        RETURN NULL;
    END IF;

    PERFORM net.http_post(
        url := v_url,
        body := jsonb_build_object('notification_ids', to_jsonb(v_ids)),
        headers := jsonb_build_object(
            'Content-Type', 'application/json',
            'x-push-secret', v_secret
        ),
        timeout_milliseconds := 10000
    );

    RETURN NULL;
EXCEPTION WHEN OTHERS THEN
    RAISE LOG 'dispatch_push_notifications failed: %', SQLERRM;
    RETURN NULL;
END;
$$;

REVOKE EXECUTE ON FUNCTION public.dispatch_push_notifications() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_notifications_dispatch_push ON public.notifications;
CREATE TRIGGER trg_notifications_dispatch_push
    AFTER INSERT ON public.notifications
    REFERENCING NEW TABLE AS new_rows
    FOR EACH STATEMENT
    EXECUTE FUNCTION public.dispatch_push_notifications();
