import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

test("release switch: wrangler.toml requires a subscription", () => {
  // Keep in step with kAiRulesRequirePremium in the app. "false" is only for a
  // test deployment.
  const toml = readFileSync(new URL("../wrangler.toml", import.meta.url), "utf8");
  assert.match(toml, /^REQUIRE_SUBSCRIPTION\s*=\s*"true"\s*$/m);
});
