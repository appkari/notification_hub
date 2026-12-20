import test from "node:test";
import assert from "node:assert/strict";
import { verifySubscription } from "../src/play.js";

async function serviceAccount(email) {
  const pair = await crypto.subtle.generateKey(
    { name: "RSASSA-PKCS1-v1_5", modulusLength: 2048, publicExponent: new Uint8Array([1, 0, 1]), hash: "SHA-256" },
    true,
    ["sign", "verify"],
  );
  const der = Buffer.from(await crypto.subtle.exportKey("pkcs8", pair.privateKey)).toString("base64");
  const private_key = `-----BEGIN PRIVATE KEY-----\n${der}\n-----END PRIVATE KEY-----\n`;
  return JSON.stringify({ client_email: email, private_key });
}

const sub = { subscriptionState: "SUBSCRIPTION_STATE_ACTIVE", lineItems: [{ productId: "p" }] };

function fakeGoogle(playStatus = 200) {
  const calls = { auth: 0, play: 0 };
  const fetchFn = async (url) => {
    if (String(url).startsWith("https://oauth2.googleapis.com/token")) {
      calls.auth += 1;
      return new Response(JSON.stringify({ access_token: `a${calls.auth}` }));
    }
    calls.play += 1;
    return new Response(JSON.stringify(sub), { status: playStatus });
  };
  return { calls, fetchFn };
}

test("one Google sign-in serves many purchase checks", async () => {
  const env = { GOOGLE_SERVICE_ACCOUNT_JSON: await serviceAccount("cache@x.test"), PLAY_PACKAGE: "pk", PLAY_PRODUCT_ID: "p" };
  const { calls, fetchFn } = fakeGoogle();
  assert.equal(await verifySubscription(env, "t1", fetchFn), true);
  assert.equal(await verifySubscription(env, "t2", fetchFn), true);
  assert.equal(calls.auth, 1);
  assert.equal(calls.play, 2);
});

test("a refused access token is dropped so the next check signs in again", async () => {
  const env = { GOOGLE_SERVICE_ACCOUNT_JSON: await serviceAccount("refused@x.test"), PLAY_PACKAGE: "pk", PLAY_PRODUCT_ID: "p" };
  const refused = fakeGoogle(401);
  await assert.rejects(verifySubscription(env, "t1", refused.fetchFn), /play_401/);
  const ok = fakeGoogle();
  assert.equal(await verifySubscription(env, "t2", ok.fetchFn), true);
  assert.equal(ok.calls.auth, 1);
});
