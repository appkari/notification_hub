import 'dart:convert';
import 'dart:io';

import '../models/rule_model.dart';

/// Where the AI rule service runs (a Cloudflare Worker, see worker/).
const String kRulesApiUrl =
    'https://notihub-rules.sudhansh-42c.workers.dev/v1/rules';

/// While true the app asks only premium subscribers. Keep it in step with
/// REQUIRE_SUBSCRIPTION on the Worker: both off while the app is in testing
/// (AI rules are free), both on when premium launches.
const bool kAiRulesRequirePremium = false;

/// Shown when premium is required but Play did not give a token this session.
const String kUnverifiedMessage =
    'Your subscription could not be verified. Try again online.';

class AiRuleException implements Exception {
  final String code;
  final String message;
  const AiRuleException(this.code, this.message);

  @override
  String toString() => message;
}

/// Sends one POST and returns the status code and body. Replaceable in tests.
typedef RulePost = Future<(int, String)> Function(Uri url, String body);

Future<(int, String)> _dartIoPost(Uri url, String body) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
  try {
    final req = await client.postUrl(url);
    req.headers.contentType = ContentType.json;
    req.add(utf8.encode(body));
    final res = await req.close().timeout(const Duration(seconds: 60));
    return (res.statusCode, await res.transform(utf8.decoder).join());
  } finally {
    client.close(force: true);
  }
}

/// Reads the Play purchase token from memory at request time. Null means the
/// subscription could not be verified (Play not reached in this session).
typedef PurchaseTokenSource = Future<String?> Function();

class AiRuleClient {
  AiRuleClient({RulePost? post, Uri? url})
    : _post = post ?? _dartIoPost,
      _url = url ?? Uri.parse(kRulesApiUrl);

  final RulePost _post;
  final Uri _url;

  /// Turns a sentence into a rule. Only the sentence and app names are sent,
  /// never notification contents.
  ///
  /// When [tokenSource] is given, the token is read from it now, at request
  /// time (the token is never stored). If it returns no token, the request is
  /// not sent and an `unverified` error is thrown, so a missing token is never
  /// silently skipped. Without [tokenSource], [purchaseToken] is sent as given
  /// (nothing when null), which keeps the premium-off behavior unchanged.
  Future<Rule> createRule(
    String text, {
    List<String> apps = const [],
    String? purchaseToken,
    PurchaseTokenSource? tokenSource,
  }) async {
    if (tokenSource != null) {
      final token = await tokenSource();
      if (token == null || token.isEmpty) {
        throw const AiRuleException('unverified', kUnverifiedMessage);
      }
      purchaseToken = token;
    }
    final body = jsonEncode({
      'text': text,
      'apps': apps.take(50).toList(),
      if (purchaseToken != null) 'purchaseToken': purchaseToken,
    });
    final (status, raw) = await _post(_url, body).catchError(
      (Object _) =>
          throw const AiRuleException('network', 'Could not reach the server.'),
    );
    Map<String, dynamic>? json;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) json = decoded;
    } catch (_) {}
    if (status == 200 && json != null) {
      final rule = Rule.tryParse(json['rule']);
      if (rule != null) return rule;
      throw const AiRuleException(
        'unclear',
        'That was not specific enough. Name an app, words or a time, and say '
            'what to do (hide, snooze or mark important).',
      );
    }
    final code = json?['error']?.toString() ?? 'http_$status';
    throw AiRuleException(code, switch (code) {
      'subscription_required' => 'AI rules need a premium subscription.',
      'daily_limit' => 'Daily limit reached. Try again tomorrow.',
      'bad_text' => 'Describe the rule in 1 to 300 characters.',
      _ => 'The server could not make that rule. Try again later.',
    });
  }
}
