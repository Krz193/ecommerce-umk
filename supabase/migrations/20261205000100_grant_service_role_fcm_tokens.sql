-- Grant service_role read/delete access on user_fcm_tokens for send-push Edge Function
GRANT SELECT, DELETE ON public.user_fcm_tokens TO service_role;
