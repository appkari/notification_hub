import test from "node:test";
import assert from "node:assert/strict";
import { handle } from "../src/index.js";
import { hmac, ipKey, sameSecret, validToken } from "../src/limits.js";
import { MAX_OUTPUT_TOKENS } from "../src/rules.js";

const env = { REQUIRE_SUBSCRIPTION: "false", OPENAI_API_KEY: "k", OPENAI_MODEL: "m", RATE_SALT: "salt" };
const rule = {
  name: "n", action: "ignore", snoozeMinutes: null, appNames: ["a"], channels: [],
  anyWords: [], allWords: [], notWords: [], fromHour: null, toHour: null,
};
const ai = (r = rule) => async () =>
  new Response(JSON.stringify({ choices: [{ message: { content: JSON.stringify(r) } }] }));
const kv = () => {
  const m = new Map();
  const opts = new Map();
  return { m, opts, get: async (k) => m.get(k) ?? null, put: async (k, v, o) => void (m.set(k, v), opts.set(k, o)) };
};
const post = (ip, headers = {}) =>
  new Request("https://x.test/v1/rules", {
    method: "POST",
    headers: { "cf-connecting-ip": ip, ...headers },
    body: JSON.stringify({ text: "hide a" }),
  });

test("a global daily cap stops every caller with daily_limit", async () => {
  const RATE = kv();
  const e = { ...env, RATE, GLOBAL_DAILY_LIMIT: "3", DAILY_LIMIT: "100" };
  for (const ip of ["1.1.1.1", "2.2.2.2", "3.3.3.3"]) {
    assert.equal((await handle(post(ip), e, ai())).status, 200);
  }
  const r = await handle(post("4.4.4.4"), e, ai());
  assert.equal(r.status, 429);
  assert.equal((await r.json()).error, "daily_limit");
});

test("a failed AI call also gives the global use back", async () => {
  const RATE = kv();
  const e = { ...env, RATE, GLOBAL_DAILY_LIMIT: "1" };
  const failing = async () => new Response("no", { status: 500 });
  assert.equal((await handle(post("1.1.1.1"), e, failing)).status, 502);
  assert.equal((await handle(post("2.2.2.2"), e, ai())).status, 200);
});

test("the OpenAI request has an output token cap, and a cut-off answer is an error", async () => {
  let sent;
  const spy = async (url, init) => {
    sent = JSON.parse(init.body);
    return new Response(JSON.stringify({ choices: [{ finish_reason: "length", message: { content: JSON.stringify(rule) } }] }));
  };
  const r = await handle(post("1.1.1.1"), env, spy);
  assert.equal(sent.max_completion_tokens, MAX_OUTPUT_TOKENS);
  assert.ok(MAX_OUTPUT_TOKENS > 0 && MAX_OUTPUT_TOKENS <= 4000);
  assert.equal(r.status, 502);
});

test("IPv6 callers are limited by /64", async () => {
  assert.equal(ipKey("2001:db8:1:2:aaaa:bbbb:cccc:dddd"), ipKey("2001:DB8:1:2::1"));
  assert.equal(ipKey("2001:db8:1:2:0:0:0:1"), ipKey("2001:db8:1:2::ffff"));
  assert.notEqual(ipKey("2001:db8:1:2::1"), ipKey("2001:db8:1:3::1"));
  assert.equal(ipKey("::ffff:9.9.9.9"), "9.9.9.9");
  assert.equal(ipKey("5.6.7.8"), "5.6.7.8");
  assert.equal(ipKey(null), "unknown");
  const RATE = kv();
  const e = { ...env, RATE, DAILY_LIMIT: "2" };
  assert.equal((await handle(post("2001:db8:1:2::1"), e, ai())).status, 200);
  assert.equal((await handle(post("2001:db8:1:2:aaaa::2"), e, ai())).status, 200);
  assert.equal((await handle(post("2001:db8:1:2:bbbb::3"), e, ai())).status, 429);
  assert.equal((await handle(post("2001:db8:1:9::1"), e, ai())).status, 200);
});

test("counter keys are HMACs with RATE_SALT, never a plain SHA-256 of the address", async () => {
  const RATE = kv();
  await handle(post("1.2.3.4"), { ...env, RATE }, ai());
  const userKey = [...RATE.m.keys()].find((k) => k.startsWith("u:"));
  const id = userKey.split(":")[1];
  assert.equal(id, await hmac({ RATE_SALT: "salt" }, "ip:1.2.3.4"));
  const plain = Buffer.from(await crypto.subtle.digest("SHA-256", new TextEncoder().encode("ip:1.2.3.4"))).toString("hex");
  assert.notEqual(id, plain);
  // Another salt gives another id.
  assert.notEqual(id, await hmac({ RATE_SALT: "other" }, "ip:1.2.3.4"));
});

test("error details only appear with the debug token", async () => {
  const failing = async () => new Response("secret upstream text", { status: 500 });
  const e = { ...env, DEBUG_TOKEN: "s3cret" };
  const without = await (await handle(post("1.1.1.1"), e, failing)).json();
  assert.equal(without.detail, undefined);
  const withToken = await (await handle(post("1.1.1.1", { "x-debug-token": "s3cret" }), e, failing)).json();
  assert.match(withToken.detail, /secret upstream text/);
  const wrong = await (await handle(post("1.1.1.1", { "x-debug-token": "x" }), e, failing)).json();
  assert.equal(wrong.detail, undefined);
});

test("a KV write failure is logged, not thrown", async () => {
  const RATE = { get: async () => null, put: async () => { throw new Error("kv down"); } };
  const logged = [];
  const orig = console.error;
  console.error = (...a) => logged.push(a.join(" "));
  try {
    const r = await handle(post("1.1.1.1"), { ...env, RATE }, ai());
    assert.equal(r.status, 200);
  } finally {
    console.error = orig;
  }
  assert.ok(logged.some((l) => l.includes("KV write failed")));
});

test("helpers", () => {
  assert.equal(sameSecret("abc", "abc"), true);
  assert.equal(sameSecret("abc", "abd"), false);
  assert.equal(sameSecret("abc", undefined), false);
  assert.equal(sameSecret("", ""), false);
  assert.equal(validToken("aZ09._:-"), true);
  assert.equal(validToken(""), false);
  assert.equal(validToken("a b"), false);
  assert.equal(validToken("a".repeat(1000)), true);
  assert.equal(validToken("a".repeat(1001)), false);
});

test("an answer that was billed but cannot be used stays counted; a failure before an answer is given back", async () => {
  const bad = {
    truncated: async () => new Response(JSON.stringify({ choices: [{ finish_reason: "length", message: { content: JSON.stringify(rule) } }] })),
    empty: async () => new Response(JSON.stringify({ choices: [{ message: {} }] })),
    notJson: async () => new Response(JSON.stringify({ choices: [{ message: { content: "nope" } }] })),
  };
  for (const [name, fetchFn] of Object.entries(bad)) {
    const e = { ...env, RATE: kv(), DAILY_LIMIT: "1", GLOBAL_DAILY_LIMIT: "100" };
    assert.equal((await handle(post("1.1.1.1"), e, fetchFn)).status, 502, name);
    assert.equal((await handle(post("1.1.1.1"), e, ai())).status, 429, `${name} stays counted`);
  }
  const e = { ...env, RATE: kv(), DAILY_LIMIT: "1", GLOBAL_DAILY_LIMIT: "100" };
  assert.equal((await handle(post("1.1.1.1"), e, async () => new Response("no", { status: 500 }))).status, 502);
  assert.equal((await handle(post("1.1.1.1"), e, ai())).status, 200);
  const net = { ...env, RATE: kv(), DAILY_LIMIT: "1", GLOBAL_DAILY_LIMIT: "100" };
  assert.equal((await handle(post("1.1.1.1"), net, async () => { throw new Error("network"); })).status, 502);
  assert.equal((await handle(post("1.1.1.1"), net, ai())).status, 200);
});
