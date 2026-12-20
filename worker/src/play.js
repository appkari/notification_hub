// Checks a Google Play subscription purchase token with the Play Developer API.
const b64url = (buf) =>
  btoa(String.fromCharCode(...new Uint8Array(buf))).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");

// Google access tokens last an hour. Reusing one per isolate keeps a flood of
// bad purchase tokens from costing a Google sign-in each, which would burn the
// quota that real subscribers need.
const tokenCache = new Map();
const TOKEN_REUSE_MS = 50 * 60 * 1000;

async function accessToken(sa, fetchFn) {
  const cached = tokenCache.get(sa.client_email);
  if (cached && cached.until > Date.now()) return cached.token;
  const token = await mintAccessToken(sa, fetchFn);
  tokenCache.set(sa.client_email, { token, until: Date.now() + TOKEN_REUSE_MS });
  return token;
}

async function mintAccessToken(sa, fetchFn) {
  const now = Math.floor(Date.now() / 1000);
  const enc = (o) => b64url(new TextEncoder().encode(JSON.stringify(o)));
  const unsigned = `${enc({ alg: "RS256", typ: "JWT" })}.${enc({
    iss: sa.client_email,
    scope: "https://www.googleapis.com/auth/androidpublisher",
    aud: "https://oauth2.googleapis.com/token",
    iat: now,
    exp: now + 3600,
  })}`;
  const pem = sa.private_key.replace(/-----[A-Z ]+-----|\s/g, "");
  const der = Uint8Array.from(atob(pem), (c) => c.charCodeAt(0));
  const key = await crypto.subtle.importKey("pkcs8", der, { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" }, false, ["sign"]);
  const sig = await crypto.subtle.sign("RSASSA-PKCS1-v1_5", key, new TextEncoder().encode(unsigned));
  const res = await fetchFn("https://oauth2.googleapis.com/token", {
    method: "POST",
    headers: { "content-type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({
      grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer",
      assertion: `${unsigned}.${b64url(sig)}`,
    }),
  });
  if (!res.ok) throw new Error("google_auth");
  const access = (await res.json()).access_token;
  if (!access) throw new Error("google_auth");
  return access;
}

// Active, in grace period, or cancelled but still paid up until the expiry time.
export function isActive(sub, productId, now = Date.now()) {
  const state = sub?.subscriptionState;
  const live = ["SUBSCRIPTION_STATE_ACTIVE", "SUBSCRIPTION_STATE_IN_GRACE_PERIOD"].includes(state);
  const cancelledButPaid = state === "SUBSCRIPTION_STATE_CANCELED";
  if (!live && !cancelledButPaid) return false;
  return (sub?.lineItems || []).some((l) => {
    if (l.productId !== productId) return false;
    if (!cancelledButPaid) return true;
    const end = Date.parse(l.expiryTime || "");
    return Number.isFinite(end) && end > now;
  });
}

export async function verifySubscription(env, purchaseToken, fetchFn = fetch) {
  const sa = JSON.parse(env.GOOGLE_SERVICE_ACCOUNT_JSON);
  const url = `https://androidpublisher.googleapis.com/androidpublisher/v3/applications/${env.PLAY_PACKAGE}/purchases/subscriptionsv2/tokens/${encodeURIComponent(purchaseToken)}`;
  let res;
  // A 401 usually means the reused access token expired: sign in again and ask
  // once more, so this request does not fail for a stale token.
  for (let attempt = 0; attempt < 2; attempt++) {
    const token = await accessToken(sa, fetchFn);
    res = await fetchFn(url, { headers: { authorization: `Bearer ${token}` } });
    if (res.status !== 401) break;
    tokenCache.delete(sa.client_email);
  }
  // A bad or unknown token is a clear no. Anything else (Play outage, quota)
  // is not the user's fault, so let the caller answer with a server error.
  if ([400, 404, 410].includes(res.status)) return false;
  if (!res.ok) throw new Error(`play_${res.status}`);
  const sub = await res.json();
  // A purchase made by a license tester costs nothing. Only count it when the
  // Worker is told to (testing).
  if (sub?.testPurchase != null && env.ALLOW_TEST_PURCHASES !== "true") return false;
  return isActive(sub, env.PLAY_PRODUCT_ID);
}
