import { askOpenAI, cleanApps, cleanText } from "./rules.js";
import { verifySubscription } from "./play.js";

const json = (obj, status = 200) =>
  new Response(JSON.stringify(obj), { status, headers: { "content-type": "application/json" } });

async function sha256(s) {
  const d = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(s));
  return [...new Uint8Array(d)].map((b) => b.toString(16).padStart(2, "0")).join("");
}

// Daily use per caller, kept in KV when it is bound. A use is reserved before
// the AI call and given back if it fails. KV is eventually consistent, so the
// limit is still approximate under many parallel requests.
async function limitKey(env, who) {
  return `u:${await sha256(who)}:${new Date().toISOString().slice(0, 10)}`;
}

// A KV read problem lets the request through, like countUse: a storage hiccup
// must not turn into an error for a paying subscriber.
async function overLimit(env, who) {
  if (!env.RATE) return false;
  try {
    const used = parseInt((await env.RATE.get(await limitKey(env, who))) || "0", 10);
    return used >= parseInt(env.DAILY_LIMIT || "30", 10);
  } catch {
    return false;
  }
}

// Adds delta (1 to reserve, -1 to give back). Never throws: a KV problem must
// not turn a good answer into an error.
async function countUse(env, who, delta = 1) {
  if (!env.RATE) return;
  try {
    const key = await limitKey(env, who);
    const used = parseInt((await env.RATE.get(key)) || "0", 10);
    await env.RATE.put(key, String(Math.max(0, used + delta)), { expirationTtl: 172800 });
  } catch {
    // ignore
  }
}

export async function handle(request, env, fetchFn = fetch) {
  const url = new URL(request.url);
  // Testing helper: lists the model ids the OpenAI key can use. Only while the
  // subscription check is off.
  if (request.method === "GET" && url.pathname === "/v1/models" && env.REQUIRE_SUBSCRIPTION === "false") {
    const res = await fetchFn("https://api.openai.com/v1/models", {
      headers: { authorization: `Bearer ${env.OPENAI_API_KEY}` },
    });
    if (!res.ok) return json({ error: `openai_${res.status}` }, 502);
    const q = (url.searchParams.get("q") || "").toLowerCase();
    const ids = ((await res.json()).data || []).map((m) => m.id).filter((id) => id.toLowerCase().includes(q));
    return json({ models: ids.sort().slice(0, 300) });
  }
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
  // With the subscription check on, the verified token identifies the caller.
  // With it off, a client-chosen token means nothing, so use the address.
  const who =
    env.REQUIRE_SUBSCRIPTION !== "false"
      ? `t:${purchaseToken}`
      : `ip:${request.headers.get("cf-connecting-ip") || "unknown"}`;
  if (await overLimit(env, who)) return json({ error: "daily_limit" }, 429);

  // Reserve the use before the slow AI call, so parallel requests cannot all
  // slip under the limit, and give it back if the call fails.
  await countUse(env, who, 1);
  try {
    const rule = await askOpenAI(env, text, cleanApps(body?.apps), fetchFn);
    return json({ rule });
  } catch (e) {
    await countUse(env, who, -1);
    // Details only while the subscription check is off (testing).
    const detail = env.REQUIRE_SUBSCRIPTION === "false" ? String(e?.message || e).slice(0, 400) : undefined;
    return json({ error: "ai_failed", detail }, 502);
  }
}

export default { fetch: (request, env) => handle(request, env) };
