import { askOpenAI, cleanApps, cleanText } from "./rules.js";
import { verifySubscription } from "./play.js";
import {
  add,
  cacheVerification,
  cachedVerification,
  callerKey,
  globalKey,
  int,
  ipKey,
  ipLimitKey,
  isOver,
  sameSecret,
  validToken,
} from "./limits.js";

const json = (obj, status = 200) =>
  new Response(JSON.stringify(obj), { status, headers: { "content-type": "application/json" } });

// Testing helpers (`/v1/models`, error `detail`) need the switch off AND the
// secret DEBUG_TOKEN in the `x-debug-token` header. Without a DEBUG_TOKEN
// secret they are never available.
function debugAllowed(request, env) {
  return env.REQUIRE_SUBSCRIPTION === "false" && sameSecret(request.headers.get("x-debug-token"), env.DEBUG_TOKEN);
}

// Daily use. A use is reserved before the AI call and given back if OpenAI never
// answered (an answer that cannot be used was still billed, so it stays counted).
// Counted per caller and across all callers; KV is eventually consistent, so
// the limits are approximate under many parallel requests.
async function reserve(env, who) {
  await add(env, await callerKey(env, who), 1);
  await add(env, globalKey(), 1);
}

async function giveBack(env, who) {
  await add(env, await callerKey(env, who), -1);
  await add(env, globalKey(), -1);
}

// With the subscription check on, decides whether the purchase token is a live
// subscription. Returns true or false, or throws when Play cannot be asked.
// A cached answer is used first and costs nothing, so a real subscriber is
// never locked out by other people on the same address. Only a cache miss is
// checked against the per-address limit before Play is asked, and only real
// Play calls count against it, so made-up tokens cannot use up the Play quota.
async function subscribed(env, token, ip, fetchFn) {
  const cached = await cachedVerification(env, token);
  if (cached !== null) return cached;
  const ipKeyName = await ipLimitKey(env, ip);
  if (await isOver(env, ipKeyName, int(env.VERIFY_IP_LIMIT, 60))) return "limit";
  await add(env, ipKeyName, 1);
  const ok = await verifySubscription(env, token, fetchFn);
  await cacheVerification(env, token, ok);
  return ok;
}

export async function handle(request, env, fetchFn = fetch) {
  const url = new URL(request.url);
  // Testing helper: lists the model ids the OpenAI key can use.
  if (request.method === "GET" && url.pathname === "/v1/models" && debugAllowed(request, env)) {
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

  const ip = ipKey(request.headers.get("cf-connecting-ip"));
  const needsSubscription = env.REQUIRE_SUBSCRIPTION !== "false";
  const purchaseToken = typeof body?.purchaseToken === "string" ? body.purchaseToken : "";
  if (needsSubscription) {
    if (!purchaseToken) return json({ error: "subscription_required" }, 402);
    if (!validToken(purchaseToken)) return json({ error: "bad_token" }, 400);
    let ok;
    try {
      ok = await subscribed(env, purchaseToken, ip, fetchFn);
    } catch {
      return json({ error: "verify_failed" }, 502);
    }
    if (ok === "limit") return json({ error: "daily_limit" }, 429);
    if (!ok) return json({ error: "subscription_required" }, 402);
  }
  // With the subscription check on, the verified token identifies the caller.
  // With it off, a client-chosen token means nothing, so use the address (the
  // /64 for IPv6).
  const who = needsSubscription ? `t:${purchaseToken}` : `ip:${ip}`;
  if (await isOver(env, await callerKey(env, who), int(env.DAILY_LIMIT, 30))) {
    return json({ error: "daily_limit" }, 429);
  }
  if (await isOver(env, globalKey(), int(env.GLOBAL_DAILY_LIMIT, 300))) {
    return json({ error: "daily_limit" }, 429);
  }

  // Reserve the use before the slow AI call, so parallel requests cannot all
  // slip under the limit, and give it back if the call fails.
  await reserve(env, who);
  try {
    const rule = await askOpenAI(env, text, cleanApps(body?.apps), fetchFn);
    return json({ rule });
  } catch (e) {
    // OpenAI bills an answer it sent even if it is unusable, so that use stays counted.
    if (!e?.billed) await giveBack(env, who);
    // Details only for a caller with the debug token while the check is off.
    const detail = debugAllowed(request, env) ? String(e?.message || e).slice(0, 400) : undefined;
    return json({ error: "ai_failed", detail }, 502);
  }
}

export default { fetch: (request, env) => handle(request, env) };
