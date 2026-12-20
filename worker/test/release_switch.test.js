import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

test("premium switch: wrangler.toml is off while the app is in testing", () => {
  // Keep in step with kAiRulesRequirePremium in the app. Flip both to "true"
  // when premium launches.
  const toml = readFileSync(new URL("../wrangler.toml", import.meta.url), "utf8");
  assert.match(toml, /^REQUIRE_SUBSCRIPTION\s*=\s*"false"\s*$/m);
});
