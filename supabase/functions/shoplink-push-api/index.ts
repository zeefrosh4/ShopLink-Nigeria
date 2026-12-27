import { createClient } from "npm:@supabase/supabase-js@2.91.0";

const SUPABASE_URL = Deno.env.get("SUPABASE_URL")!;
const secretKeys = JSON.parse(Deno.env.get("SUPABASE_SECRET_KEYS") ?? "{}");
const adminKey = secretKeys.default || Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
if (!adminKey) throw new Error("Supabase server key is not configured.");

const admin = createClient(SUPABASE_URL, adminKey, {
  auth: { autoRefreshToken: false, persistSession: false },
});

function corsHeaders(origin: string | null) {
  const allowed = origin && (
    origin === "https://shoplink-nigeria.pages.dev" ||
    origin.endsWith(".shoplink-nigeria.pages.dev") ||
    origin === "http://localhost:3000"
  );
  return {
    "Access-Control-Allow-Origin": allowed ? origin! : "https://shoplink-nigeria.pages.dev",
    "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
    "Access-Control-Allow-Methods": "POST, OPTIONS",
    "Vary": "Origin",
  };
}

function json(data: unknown, status = 200, origin: string | null = null) {
  return new Response(JSON.stringify(data), {
    status,
    headers: { ...corsHeaders(origin), "Content-Type": "application/json" },
  });
}

function base64Url(bytes: Uint8Array) {
  let binary = "";
  for (const byte of bytes) binary += String.fromCharCode(byte);
  return btoa(binary).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/g, "");
}

Deno.serve(async (req: Request) => {
  const origin = req.headers.get("origin");
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders(origin) });
  if (req.method !== "POST") return json({ error: "Method not allowed." }, 405, origin);

  try {
    const authorization = req.headers.get("Authorization") || "";
    const token = authorization.replace(/^Bearer\s+/i, "");
    if (!token || token === authorization) return json({ error: "Please sign in first." }, 401, origin);

    const { data: authData, error: authError } = await admin.auth.getUser(token);
    if (authError || !authData.user) return json({ error: "Your session could not be verified. Please sign in again." }, 401, origin);

    const body = await req.json().catch(() => ({}));
    if (body?.action === "replay-latest-unread") {
      const { data, error } = await admin.rpc("shoplink_push_replay_latest_unread", {
        p_user_id: authData.user.id,
      });
      if (error) throw error;
      return json({ queued: data === true }, 200, origin);
    }
    if (body?.action !== "get-public-key") return json({ error: "Unsupported push action." }, 400, origin);

    let { data: config, error } = await admin.rpc("shoplink_push_get_config");
    if (error) throw error;

    if (!config?.public_key || !config?.private_key || !config?.webhook_secret || !config?.subject) {
      const pair = await crypto.subtle.generateKey(
        { name: "ECDSA", namedCurve: "P-256" },
        true,
        ["sign", "verify"],
      );
      const publicBytes = new Uint8Array(await crypto.subtle.exportKey("raw", pair.publicKey));
      const privateJwk = await crypto.subtle.exportKey("jwk", pair.privateKey);
      if (!privateJwk.d) throw new Error("Could not create push signing key.");

      const randomSecret = crypto.getRandomValues(new Uint8Array(48));
      const { error: initError } = await admin.rpc("shoplink_push_initialize_config", {
        p_public_key: base64Url(publicBytes),
        p_private_key: privateJwk.d,
        p_webhook_secret: base64Url(randomSecret),
        p_subject: "mailto:hello.shoplinknigeria@gmail.com",
      });
      if (initError) throw initError;

      const refreshed = await admin.rpc("shoplink_push_get_config");
      if (refreshed.error) throw refreshed.error;
      config = refreshed.data;
    }

    if (!config?.public_key) throw new Error("Phone notifications are not configured yet.");
    return json({ publicKey: config.public_key }, 200, origin);
  } catch (error) {
    console.error("ShopLink push setup error:", error);
    return json({ error: "We could not prepare phone notifications. Please try again later." }, 500, origin);
  }
});
