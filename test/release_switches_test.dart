import 'package:flutter_test/flutter_test.dart';
import 'package:notihub/services/ai_rule_client.dart';

void main() {
  test('release switch: AI rules require premium in the app', () {
    // Keep in step with REQUIRE_SUBSCRIPTION in worker/wrangler.toml (the
    // worker test checks that side). Turn off only on a test deployment.
    expect(kAiRulesRequirePremium, isTrue);
  });
}
