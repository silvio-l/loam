import 'dart:convert';

import 'llm_provider.dart';
import 'slop_prompt.dart';
import 'verdict.dart';

/// Relative path of the open-request file inside a project root.
const llmRequestsRelativePath = '.loam/llm-requests.json';

/// Renders the open [requests] as the request file the agent answers.
///
/// Deterministic: requests sorted by key, the fixed prompt stated once,
/// trailing newline. The `answerFormat` block tells the agent exactly what to
/// write back (`loam slop --llm --answers <file>`).
String renderLlmRequests(List<VerdictRequest> requests) {
  final sorted = [...requests]..sort((a, b) => a.key.compareTo(b.key));
  return '${const JsonEncoder.withIndent('  ').convert({
    'schemaVersion': 1,
    'promptVersion': slopPromptVersion,
    'prompt': slopPrompt,
    'howToAnswer': 'For every request, judge its "code" with "prompt" and write a JSON '
        'file {"verdicts": {"<key>": {"score": 0.0-1.0, "label": "slop"|"ok"}}} '
        'using the request keys. Then run: '
        'loam slop --llm --answers <file>',
    'requests': [
      for (final r in sorted) {'key': r.key, 'code': r.code},
    ],
  })}\n';
}

/// Outcome of validating an answers file against the open requests.
class AnswerValidation {
  const AnswerValidation._(this.verdicts, this.errors);

  /// Valid answers by request key (empty when [errors] is not).
  final Map<String, Verdict> verdicts;

  /// Human-readable problems; non-empty means the file is rejected as a whole.
  final List<String> errors;

  /// Whether every answer is valid.
  bool get isValid => errors.isEmpty;
}

/// Validates the agent's answers [text] against the [open] requests.
///
/// All-or-nothing: a single wrong key (not an open request), invalid score or
/// label rejects the whole file, so a typo never lands half-applied in the
/// cache.
AnswerValidation validateAnswers(String text, List<VerdictRequest> open) {
  final Object? json;
  try {
    json = jsonDecode(text);
  } on FormatException catch (e) {
    return AnswerValidation._(const {}, [
      'answers file is not valid JSON: ${e.message}',
    ]);
  }
  final raw = json is Map ? json['verdicts'] : null;
  if (raw is! Map) {
    return const AnswerValidation._({}, [
      'answers file must be a JSON object with a "verdicts" object',
    ]);
  }
  final openKeys = {for (final r in open) r.key};
  final errors = <String>[];
  final verdicts = <String, Verdict>{};
  final keys = raw.keys.map((k) => '$k').toList()..sort();
  for (final key in keys) {
    if (!openKeys.contains(key)) {
      errors.add('"$key": does not match any open request');
      continue;
    }
    try {
      verdicts[key] = Verdict.fromJson(raw[key]);
    } on VerdictFormatException catch (e) {
      errors.add('"$key": ${e.message}');
    }
  }
  return errors.isEmpty
      ? AnswerValidation._(verdicts, const [])
      : AnswerValidation._(const {}, errors);
}
