import test from "node:test";
import assert from "node:assert/strict";
import { handle } from "../src/index.js";
import { verifySubscription } from "../src/play.js";
import { hmac } from "../src/limits.js";

async function serviceAccount(email) {
  const pair = await crypto.subtle.generateKey(
    { name: "RSASSA-PKCS1-v1_5", modulusLength: 2048, publicExponent: new Uint8Array([1, 0, 1]), hash: "SHA-256" },
    true,
    ["sign", "verify"],
  );
  const der = Buffer.from(await crypto.subtle.exportKey("pkcs8", pair.privateKey)).toString("base64");
  return JSON.stringify({ client_email: email, private_key: `-----BEGIN PRIVATE KEY-----\n${der}\n-----END PRIVATE KEY-----\n` });
}

const active = { subscriptionState: "SUBSCRIPTION_STATE_ACTIVE", lineItems: [{ productId: "p" }] };
const kv = () => {
  const m = new Map();
  const opts = new Map();
  return { m, opts, get: async (k) => m.get(k) ?? null, put: async (k, v, o) => void (m.set(k, v), opts.set(k, o)) };
};
const rule = {
  name: "n", action: "ignore", snoozeMinutes: null, appNames: ["a"], channels: [],
  anyWords: [], allWords: [], notWords: [], fromHour: null, toHour: null,
};

// A fake Google and OpenAI. playResponses are used in order, the last repeats.
function fakes(playResponses) {
  const calls = { auth: 0, play: 0, ai: 0 };
  const fetchFn = async (url) => {
    const u = String(url);
    if (u.startsWith("https://oauth2.googleapis.com/token")) {
      calls.auth += 1;
      return new Response(JSON.stringify({ access_token: `a${calls.auth}` }));
    }
    if (u.startsWith("https://api.openai.com/")) {
      calls.ai += 1;
      return new Response(JSON.stringify({ choices: [{ message: { content: JSON.stringify(rule) } }] }));
    }
    const r = playResponses[Math.min(calls.play, playResponses.length - 1)];
    calls.play += 1;
    return new Response(JSON.stringify(r.body ?? active), { status: r.status ?? 200 });
  };
  return { calls, fetchFn };
}

let n = 0;
async function setup(extra = {}) {
  n += 1;
  return {
    REQUIRE_SUBSCRIPTION: "true",
    OPENAI_API_KEY: "k",
    OPENAI_MODEL: "m",
    PLAY_PACKAGE: "pk",
    PLAY_PRODUCT_ID: "p",
    RATE_SALT: "salt",
    GOOGLE_SERVICE_ACCOUNT_JSON: await serviceAccount(`v${n}@x.test`),
    RATE: kv(),
    ...extra,
  };
}
const post = (token, ip = "1.1.1.1") =>
  new Request("https://x.test/v1/rules", {
    method: "POST",
    headers: { "cf-connecting-ip": ip },
    body: JSON.stringify({ text: "hide a", purchaseToken: token }),
  });

test("a token that is not 1 to 1000 allowed characters is a 400 before any call", async () => {
  const e = await setup();
  const { calls, fetchFn } = fakes([{}]);
  for (const bad of ["a b", "tok/en", "x".repeat(1001), "tök", "a\nb"]) {
    const r = await handle(post(bad), e, fetchFn);
    assert.equal(r.status, 400, bad.slice(0, 10));
    assert.equal((await r.json()).error, "bad_token");
  }
  assert.equal(calls.auth + calls.play, 0);
  assert.equal((await handle(post(""), e, fetchFn)).status, 402);
});

test("a valid answer is cached for an hour, by HMAC of the token", async () => {
  const e = await setup();
  const { calls, fetchFn } = fakes([{}]);
  assert.equal((await handle(post("good-token"), e, fetchFn)).status, 200);
  assert.equal((await handle(post("good-token"), e, fetchFn)).status, 200);
  assert.equal(calls.play, 1);
  const key = `v:${await hmac(e, "good-token")}`;
  assert.equal(e.RATE.m.get(key), "1");
  assert.equal(e.RATE.opts.get(key).expirationTtl, 3600);
  assert.ok(![...e.RATE.m.keys()].some((k) => k.includes("good-token")));
});

test("an invalid answer is cached for 10 minutes and costs no second Play call", async () => {
  const e = await setup();
  const { calls, fetchFn } = fakes([{ status: 404 }]);
  assert.equal((await handle(post("bad-token"), e, fetchFn)).status, 402);
  assert.equal((await handle(post("bad-token"), e, fetchFn)).status, 402);
  assert.equal(calls.play, 1);
  const key = `v:${await hmac(e, "bad-token")}`;
  assert.equal(e.RATE.m.get(key), "0");
  assert.equal(e.RATE.opts.get(key).expirationTtl, 600);
});

test("a Play outage is not cached", async () => {
  const e = await setup();
  const { calls, fetchFn } = fakes([{ status: 500 }, {}]);
  assert.equal((await handle(post("t1"), e, fetchFn)).status, 502);
  assert.equal([...e.RATE.m.keys()].some((k) => k.startsWith("v:")), false);
  assert.equal((await handle(post("t1"), e, fetchFn)).status, 200);
  assert.equal(calls.play, 2);
});

test("the per-address limit is checked before Play is asked", async () => {
  const e = await setup({ VERIFY_IP_LIMIT: "2" });
  const { calls, fetchFn } = fakes([{ status: 404 }]);
  assert.equal((await handle(post("t1"), e, fetchFn)).status, 402);
  assert.equal((await handle(post("t2"), e, fetchFn)).status, 402);
  const r = await handle(post("t3"), e, fetchFn);
  assert.equal(r.status, 429);
  assert.equal((await r.json()).error, "daily_limit");
  assert.equal(calls.play, 2);
  // Another address is not affected.
  assert.equal((await handle(post("t4", "9.9.9.9"), e, fetchFn)).status, 402);
});

test("a cached answer needs no allowance: a subscriber is not locked out by others on the same address", async () => {
  const e = await setup({ VERIFY_IP_LIMIT: "2" });
  const good = fakes([{}]);
  assert.equal((await handle(post("good"), e, good.fetchFn)).status, 200);
  const bad = fakes([{ status: 404 }]);
  assert.equal((await handle(post("x1"), e, bad.fetchFn)).status, 402);
  assert.equal((await handle(post("x2"), e, bad.fetchFn)).status, 429);
  // The address is now over its limit, but the cached good token still works there.
  assert.equal((await handle(post("good"), e, good.fetchFn)).status, 200);
  assert.equal(good.calls.play, 1);
  // A made-up token that is already cached as invalid also gets its answer, not 429.
  assert.equal((await handle(post("x1"), e, bad.fetchFn)).status, 402);
  // A new token from that address is limited.
  assert.equal((await handle(post("x3"), e, bad.fetchFn)).status, 429);
});

test("an IPv6 flood inside one /64 shares one allowance", async () => {
  const e = await setup({ VERIFY_IP_LIMIT: "2" });
  const { calls, fetchFn } = fakes([{ status: 404 }]);
  await handle(post("t1", "2001:db8:5:6::1"), e, fetchFn);
  await handle(post("t2", "2001:db8:5:6:1:2:3:4"), e, fetchFn);
  assert.equal((await handle(post("t3", "2001:db8:5:6:ffff::9"), e, fetchFn)).status, 429);
  assert.equal(calls.play, 2);
});

test("a Google 401 is retried once with a fresh access token", async () => {
  const e = await setup();
  const { calls, fetchFn } = fakes([{ status: 401 }, {}]);
  assert.equal(await verifySubscription(e, "tok", fetchFn), true);
  assert.equal(calls.play, 2);
  assert.equal(calls.auth, 2);
});

test("two 401s in a row fail, and the next call signs in again", async () => {
  const e = await setup();
  const refused = fakes([{ status: 401 }]);
  await assert.rejects(verifySubscription(e, "tok", refused.fetchFn), /play_401/);
  assert.equal(refused.calls.play, 2);
  const ok = fakes([{}]);
  assert.equal(await verifySubscription(e, "tok", ok.fetchFn), true);
  assert.equal(ok.calls.auth, 1);
});

test("test purchases are rejected unless ALLOW_TEST_PURCHASES is true", async () => {
  const tester = { ...active, testPurchase: {} };
  const e = await setup();
  const { fetchFn } = fakes([{ body: tester }]);
  assert.equal(await verifySubscription(e, "tok", fetchFn), false);
  assert.equal(await verifySubscription({ ...e, ALLOW_TEST_PURCHASES: "false" }, "tok", fetchFn), false);
  assert.equal(await verifySubscription({ ...e, ALLOW_TEST_PURCHASES: "true" }, "tok", fetchFn), true);
  // A normal purchase is unaffected.
  assert.equal(await verifySubscription(e, "tok", fakes([{}]).fetchFn), true);
});
