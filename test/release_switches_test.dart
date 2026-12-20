import 'package:flutter_test/flutter_test.dart';
import 'package:notihub/services/ai_rule_client.dart';

void main() {
  test('premium switch: AI rules are free while the app is in testing', () {
    // Keep in step with REQUIRE_SUBSCRIPTION in worker/wrangler.toml (the
    // worker test checks that side). Flip both to true when premium launches.
    expect(kAiRulesRequirePremium, isFalse);
  });
}
