// Minimal permissive CORS so these functions can also be poked from the
// Supabase dashboard's "Invoke" tab or a browser during development. The
// iOS app itself doesn't need CORS (it's not a browser), but there's no
// downside to allowing it here since these endpoints don't take any
// credential from the caller other than their normal Supabase session JWT.
export const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
};

export function handleCors(req: Request): Response | null {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }
  return null;
}
