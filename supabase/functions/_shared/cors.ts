/**
 * Builds CORS headers using the comma-separated `ALLOWED_ORIGINS` allowlist.
 * Never emits a wildcard `Access-Control-Allow-Origin: *`.
 */
export function getCorsHeaders(
  req: Request,
  methods = "POST, OPTIONS",
  allowHeaders = "authorization, x-client-info, apikey, content-type",
): Record<string, string> {
  const allowedOrigins = (Deno.env.get("ALLOWED_ORIGINS") ?? "")
    .split(",")
    .map((origin) => origin.trim())
    .filter(Boolean);
  const requestOrigin = req.headers.get("Origin")?.trim() ?? "";

  const headers: Record<string, string> = {
    "Access-Control-Allow-Headers": allowHeaders,
    "Access-Control-Allow-Methods": methods,
  };

  if (requestOrigin && allowedOrigins.includes(requestOrigin)) {
    headers["Access-Control-Allow-Origin"] = requestOrigin;
    headers["Vary"] = "Origin";
  }

  return headers;
}
