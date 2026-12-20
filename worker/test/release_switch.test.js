import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const toml = () => readFileSync(new URL("../wrangler.toml", import.meta.url), "utf8");

test("premium switch: wrangler.toml is off while the app is in testing", () => {
  // Keep in step with kAiRulesRequirePremium in the app. Flip both to "true"
  // when premium launches.
  assert.match(toml(), /^REQUIRE_SUBSCRIPTION\s*=\s*"false"\s*$/m);
});

test("cost limits are set, test purchases are off, and no secret is in the file", () => {
  const t = toml();
  assert.match(t, /^GLOBAL_DAILY_LIMIT\s*=\s*"\d+"\s*$/m);
  assert.match(t, /^VERIFY_IP_LIMIT\s*=\s*"\d+"\s*$/m);
  assert.match(t, /^ALLOW_TEST_PURCHASES\s*=\s*"false"\s*$/m);
  // The secrets are only named in comments.
  assert.doesNotMatch(t, /^\s*(RATE_SALT|DEBUG_TOKEN|OPENAI_API_KEY|GOOGLE_SERVICE_ACCOUNT_JSON)\s*=/m);
  assert.match(t, /^\[\[kv_namespaces\]\]/m);
});
