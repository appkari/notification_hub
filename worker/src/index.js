import { askOpenAI, cleanApps, cleanText } from "./rules.js";
import { verifySubscription } from "./play.js";

const json = (obj, status = 200) =>
  new Response(JSON.stringify(obj), { status, headers: { "content-type": "application/json" } });

async function sha256(s) {
  const d = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(s));
  return [...new Uint8Array(d)].map((b) => b.toString(16).padStart(2, "0")).join("");
}

// Counts requests per purchase token per day. Skipped when no KV is bound.
async function overLimit(env, token) {
  if (!env.RATE) return false;
  const key = `u:${await sha256(token)}:${new Date().toISOString().slice(0, 10)}`;
  const used = parseInt((await env.RATE.get(key)) || "0", 10);
  if (used >= parseInt(env.DAILY_LIMIT || "30", 10)) return true;
  await env.RATE.put(key, String(used + 1), { expirationTtl: 172800 });
  return false;
}

export async function handle(request, env, fetchFn = fetch) {
  const url = new URL(request.url);
  if (request.method !== "POST" || url.pathname !== "/v1/rules") return json({ error: "not_found" }, 404);

  let body;
  try {
    body = await request.json();
  } catch {
    return json({ error: "bad_json" }, 400);
  }
  const text = cleanText(body?.text);
  if (!text) return json({ error: "bad_text" }, 400);

  const purchaseToken = typeof body?.purchaseToken === "string" ? body.purchaseToken : "";
  if (env.REQUIRE_SUBSCRIPTION !== "false") {
    if (!purchaseToken) return json({ error: "subscription_required" }, 402);
    let ok = false;
    try {
      ok = await verifySubscription(env, purchaseToken, fetchFn);
    } catch {
      return json({ error: "verify_failed" }, 502);
    }
    if (!ok) return json({ error: "subscription_required" }, 402);
  }
  if (await overLimit(env, purchaseToken || "dev")) return json({ error: "daily_limit" }, 429);

  try {
    return json({ rule: await askOpenAI(env, text, cleanApps(body?.apps), fetchFn) });
  } catch (e) {
    // Details only while the subscription check is off (testing).
    const detail = env.REQUIRE_SUBSCRIPTION === "false" ? String(e?.message || e).slice(0, 400) : undefined;
    return json({ error: "ai_failed", detail }, 502);
  }
}

export default { fetch: (request, env) => handle(request, env) };
