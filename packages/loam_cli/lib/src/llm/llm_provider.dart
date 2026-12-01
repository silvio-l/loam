import 'verdict.dart';

/// A request for a [Verdict] on one piece of code.
class VerdictRequest {
  /// Creates a request.
  const VerdictRequest({
    required this.key,
    required this.prompt,
    required this.code,
  });

  /// Cache key (`verdictKey(code, promptVersion)`); answers are matched by it.
  final String key;

  /// The fixed prompt text the provider must answer.
  final String prompt;

  /// The code snippet to judge.
  final String code;
}

/// Source of verdicts for [VerdictRequest]s (the session provider, ADR-0009).
///
/// loam.dev itself never calls a model: implementations relay requests to the
/// agent session or an opt-in headless command. A provider may answer only a
/// subset of the requests — or none; unanswered requests simply stay open.
abstract interface class LlmProvider {
  /// Returns verdicts keyed by [VerdictRequest.key] for those [requests] it
  /// could answer. Unknown keys in the result are ignored by the caller.
  Future<Map<String, Verdict>> judge(List<VerdictRequest> requests);
}
