/// Allowed verdict labels.
const verdictLabels = <String>{'slop', 'ok'};

/// Thrown when a verdict (or its serialised form) is invalid.
class VerdictFormatException implements FormatException {
  /// Creates the exception with a human-readable [message].
  const VerdictFormatException(this.message);

  @override
  final String message;

  @override
  dynamic get source => null;

  @override
  int? get offset => null;

  @override
  String toString() => 'VerdictFormatException: $message';
}

/// An LLM verdict on a piece of code: a [score] in 0.0–1.0 and a [label]
/// from the fixed set [verdictLabels].
///
/// Validation is strict: invalid values are rejected, never guessed.
class Verdict {
  /// Creates a verdict; throws [VerdictFormatException] on invalid values.
  factory Verdict({required double score, required String label}) {
    if (score.isNaN || score < 0.0 || score > 1.0) {
      throw VerdictFormatException('score must be within 0.0..1.0, got $score');
    }
    if (!verdictLabels.contains(label)) {
      throw VerdictFormatException(
        'label must be one of ${verdictLabels.join('/')}, got "$label"',
      );
    }
    return Verdict._(score, label);
  }

  const Verdict._(this.score, this.label);

  /// Parses a decoded JSON object; throws [VerdictFormatException] if the
  /// shape, types or values are invalid.
  factory Verdict.fromJson(Object? json) {
    if (json is! Map) {
      throw const VerdictFormatException('verdict must be a JSON object');
    }
    final score = json['score'];
    final label = json['label'];
    if (score is! num) {
      throw const VerdictFormatException('score must be a number');
    }
    if (label is! String) {
      throw const VerdictFormatException('label must be a string');
    }
    return Verdict(score: score.toDouble(), label: label);
  }

  /// Slop likelihood, 0.0 (clean) to 1.0 (slop).
  final double score;

  /// One of [verdictLabels].
  final String label;

  /// JSON form with stable key order.
  Map<String, Object> toJson() => {'label': label, 'score': score};

  @override
  bool operator ==(Object other) =>
      other is Verdict && other.score == score && other.label == label;

  @override
  int get hashCode => Object.hash(score, label);

  @override
  String toString() => 'Verdict($label, $score)';
}
