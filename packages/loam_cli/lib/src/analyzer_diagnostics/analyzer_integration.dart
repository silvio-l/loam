import 'dart:io';

import '../adapters/finding_adapter.dart';
import '../model/finding.dart';
import 'analyzer_runner.dart';

/// Process runner used for the `dart analyze` call of every analysis run.
/// Production code never touches it; tests replace it to inject analyzer
/// output without a real `dart analyze` run (and reset it afterwards).
AnalyzerProcessRunner analyzerProcessRunner = runProcess;

/// Analyzer diagnostics that a loam rule already reports on the same line:
/// analyzer code → loam rule IDs. Only exact functional overlaps belong here;
/// a looser mapping would hide findings nobody else reports.
const Map<String, Set<String>> kAnalyzerOverlappingRules = {
  'empty_catches': {'slop-empty-catch'},
  'cancel_subscriptions': {'slop-undisposed-resource'},
  'close_sinks': {'slop-undisposed-resource'},
};

/// Hint printed when the analyzer step is skipped; names the way out.
const analyzerSkippedFix =
    'install the Dart SDK and put `dart` on PATH, or pass --no-analyzer '
    '(or set `analyzer: false` in loam.yaml) to scan without it';

/// The SDK analyzer as a [FindingAdapter]: runs `dart analyze` and forwards its
/// diagnostics (origin `analyzer`, rule `analyzer/<code>`).
final class AnalyzerAdapter implements FindingAdapter {
  /// Creates the analyzer source.
  const AnalyzerAdapter();

  @override
  String get name => FindingOrigin.analyzer.name;

  /// A missing `dart` or a failing call yields an empty list and an
  /// [onSkipped] message that names the fix.
  @override
  Future<List<Finding>> collect(
    String projectRoot, {
    required void Function(String message) onSkipped,
  }) => runAnalyzerDiagnostics(
    projectRoot: projectRoot,
    runner: analyzerProcessRunner,
    onWarning: (m) =>
        onSkipped('analyzer diagnostics skipped: $m; $analyzerSkippedFix'),
  );

  @override
  Set<String> overlappingLoamRules(String ruleId) {
    final code = ruleId.startsWith('analyzer/')
        ? ruleId.substring('analyzer/'.length)
        : ruleId;
    return kAnalyzerOverlappingRules[code] ?? const {};
  }
}

/// Writes [message] as a `loam:` note to stderr (stdout stays machine-clean).
void warnOnStderr(String message) => stderr.writeln('loam: $message');
