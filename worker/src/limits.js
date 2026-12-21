// Limits and the verification cache. Everything here is optional: without the
// RATE KV binding nothing is counted and nothing is cached.
const enc = (s) => new TextEncoder().encode(s);
const hex = (buf) => [...new Uint8Array(buf)].map((b) => b.toString(16).padStart(2, "0")).join("");

let warnedNoSalt = false;

// HMAC-SHA-256 of s with the secret RATE_SALT. Counter keys and cache keys use
// it so that stored ids cannot be turned back into an IP address or a token.
export async function hmac(env, s) {
  if (!env.RATE_SALT && !warnedNoSalt) {
    warnedNoSalt = true;
    console.error("RATE_SALT is not set: caller ids are not secret. Set it with `wrangler secret put RATE_SALT`.");
  }
  const key = await crypto.subtle.importKey(
    "raw",
    enc(env.RATE_SALT || "unsalted"),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign"],
  );
  return hex(await crypto.subtle.sign("HMAC", key, enc(s)));
}

// The address a limit is counted on. An IPv6 customer owns a whole /64, so
// rotating inside it must not give a fresh allowance: only its first four
// groups count. An IPv4-mapped address counts as the IPv4 address.
export function ipKey(ip) {
  const raw = String(ip || "unknown").trim().toLowerCase().split("%")[0];
  if (!raw.includes(":")) return raw;
  const mapped = raw.match(/^::ffff:(\d+\.\d+\.\d+\.\d+)$/);
  if (mapped) return mapped[1];
  if (raw.includes(".")) return raw;
  const parts = raw.split("::");
  if (parts.length > 2) return raw;
  const head = parts[0] ? parts[0].split(":") : [];
  const tail = parts.length === 2 && parts[1] ? parts[1].split(":") : [];
  let groups;
  if (parts.length === 2) {
    const fill = 8 - head.length - tail.length;
    if (fill < 1) return raw;
    groups = [...head, ...Array(fill).fill("0"), ...tail];
  } else {
    groups = head;
  }
  if (groups.length !== 8 || !groups.every((g) => /^[0-9a-f]{1,4}$/.test(g))) return raw;
  return `v6:${groups.slice(0, 4).map((g) => parseInt(g, 16).toString(16)).join(":")}`;
}

const day = () => new Date().toISOString().slice(0, 10);

async function readInt(env, key) {
  return parseInt((await env.RATE.get(key)) || "0", 10) || 0;
}

// Counters. A read problem lets the request through (a storage hiccup must not
// turn into an error for a paying subscriber). A write problem is logged and
// never thrown. KV is eventually consistent, so limits are approximate.
export async function isOver(env, key, limit) {
  if (!env.RATE) return false;
  try {
    return (await readInt(env, key)) >= limit;
  } catch (e) {
    console.error("KV read failed:", e?.message || e);
    return false;
  }
}

export async function add(env, key, delta = 1) {
  if (!env.RATE) return;
  try {
    const used = await readInt(env, key);
    await env.RATE.put(key, String(Math.max(0, used + delta)), { expirationTtl: 172800 });
  } catch (e) {
    console.error("KV write failed:", e?.message || e);
  }
}

export const callerKey = async (env, who) => `u:${await hmac(env, who)}:${day()}`;
export const ipLimitKey = async (env, ip) => `i:${await hmac(env, ip)}:${day()}`;
export const globalKey = () => `g:${day()}`;

export const int = (v, fallback) => {
  const n = parseInt(v, 10);
  return Number.isFinite(n) && n >= 0 ? n : fallback;
};

// Verification results, kept by HMAC of the purchase token: a valid answer for
// an hour, an invalid one for 10 minutes. Errors are never kept.
export const VALID_TTL = 3600;
export const INVALID_TTL = 600;

export async function cachedVerification(env, token) {
  if (!env.RATE) return null;
  try {
    const v = await env.RATE.get(`v:${await hmac(env, token)}`);
    return v === "1" ? true : v === "0" ? false : null;
  } catch (e) {
    console.error("KV read failed:", e?.message || e);
    return null;
  }
}

export async function cacheVerification(env, token, ok) {
  if (!env.RATE) return;
  try {
    await env.RATE.put(`v:${await hmac(env, token)}`, ok ? "1" : "0", {
      expirationTtl: ok ? VALID_TTL : INVALID_TTL,
    });
  } catch (e) {
    console.error("KV write failed:", e?.message || e);
  }
}

// A purchase token is 1 to 1000 characters of this set.
export const validToken = (t) => typeof t === "string" && /^[A-Za-z0-9._:-]{1,1000}$/.test(t);

// Equal strings, compared without stopping at the first difference.
export function sameSecret(a, b) {
  if (typeof a !== "string" || typeof b !== "string" || !a || a.length !== b.length) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i++) diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return diff === 0;
}
