import { createClient } from "npm:@supabase/supabase-js@2.91.0";
import { buildPushPayload } from "npm:@block65/webcrypto-web-push@2.0.0";

const SUPABASE_URL = Deno.env.get("SUPABASE_URL")!;
const secretKeys = JSON.parse(Deno.env.get("SUPABASE_SECRET_KEYS") ?? "{}");
const adminKey = secretKeys.default || Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
if (!adminKey) throw new Error("Supabase server key is not configured.");

const admin = createClient(SUPABASE_URL, adminKey, {
  auth: { autoRefreshToken: false, persistSession: false },
});

function json(data: unknown, status = 200) {
  return new Response(JSON.stringify(data), {
    status,
    headers: { "Content-Type": "application/json" },
  });
}

function allowedPushEndpoint(endpoint: string) {
  try {
    const url = new URL(endpoint);
    if (url.protocol !== "https:" || url.username || url.password || (url.port && url.port !== "443")) return false;
    const host = url.hostname.toLowerCase();
    return host === "fcm.googleapis.com" ||
      host === "push.services.mozilla.com" ||
      host.endsWith(".push.services.mozilla.com") ||
      host.endsWith(".push.apple.com") ||
      host.endsWith(".notify.windows.com") ||
      host.endsWith(".push.samsung.com");
  } catch {
    return false;
  }
}

Deno.serve(async (req: Request) => {
  if (req.method !== "POST") return json({ error: "Method not allowed." }, 405);

  try {
    const suppliedSecret = req.headers.get("x-shoplink-webhook-secret") || "";
    const { data: validSecret, error: secretError } = await admin.rpc(
      "shoplink_push_validate_webhook",
      { p_secret: suppliedSecret },
    );
    if (secretError || validSecret !== true) return json({ error: "Unauthorized." }, 401);

    const payload = await req.json();
    if (
      payload?.type !== "INSERT" ||
      payload?.schema !== "public" ||
      payload?.table !== "shoplink_notifications" ||
      !payload?.record?.recipient_user_id
    ) {
      return json({ ignored: true });
    }

    const notification = payload.record;
    const [{ data: config, error: configError }, { data: subscriptions, error: subscriptionsError }] = await Promise.all([
      admin.rpc("shoplink_push_get_config"),
      admin.from("shoplink_push_subscriptions")
        .select("id, endpoint, subscription")
        .eq("user_id", notification.recipient_user_id),
    ]);
    if (configError) throw configError;
    if (subscriptionsError) throw subscriptionsError;
    if (!config?.public_key || !config?.private_key || !config?.subject) {
      return json({ sent: 0, reason: "Push configuration is incomplete." });
    }
    if (!subscriptions?.length) return json({ sent: 0, reason: "No subscribed devices." });

    const vapid = {
      subject: config.subject,
      publicKey: config.public_key,
      privateKey: config.private_key,
    };
    let sent = 0;
    let removed = 0;
    let failed = 0;

    for (const item of subscriptions) {
      if (!allowedPushEndpoint(item.endpoint)) {
        await admin.from("shoplink_push_subscriptions").delete().eq("id", item.id);
        removed++;
        continue;
      }

      try {
        const request = await buildPushPayload({
          data: JSON.stringify({
            title: notification.title || "ShopLink Nigeria",
            body: notification.message || "You have a new ShopLink update.",
            url: notification.action_url || "/notifications.html",
            tag: notification.id || "shoplink-update",
          }),
          options: { ttl: 86400, urgency: "high" },
        }, item.subscription, vapid);

        const response = await fetch(item.endpoint, request);
        if (response.status === 404 || response.status === 410) {
          await admin.from("shoplink_push_subscriptions").delete().eq("id", item.id);
          removed++;
        } else if (response.ok) {
          sent++;
        } else {
          failed++;
          console.error("ShopLink push provider returned status:", response.status);
        }
      } catch (error) {
        failed++;
        console.error("ShopLink push delivery failed:", error);
      }
    }

    return json({ sent, failed, removed });
  } catch (error) {
    console.error("ShopLink push sender error:", error);
    return json({ error: "Push delivery failed." }, 500);
  }
});
