import 'dart:io';

import '../model/finding.dart';
import 'analyzer_json_parser.dart';

/// Runs an executable and returns its stdout. Injectable so tests need no real
/// `dart analyze` run. Implementations may throw; [runAnalyzerDiagnostics]
/// catches it.
typedef AnalyzerProcessRunner =
    Future<String> Function(List<String> command, String workingDirectory);

/// Default [AnalyzerProcessRunner]: starts the real process. `dart analyze`
/// exits non-zero when it reports diagnostics, so the exit code is ignored and
/// only stdout is used.
Future<String> runProcess(List<String> command, String workingDirectory) async {
  final result = await Process.run(
    command.first,
    command.sublist(1),
    workingDirectory: workingDirectory,
  );
  return result.stdout as String;
}

/// Calls `dart analyze --format=json` for [projectRoot] through [runner] and
/// parses the result. Never throws; a failing process yields an empty list and
/// a warning via [onWarning].
Future<List<Finding>> runAnalyzerDiagnostics({
  required String projectRoot,
  AnalyzerProcessRunner runner = runProcess,
  void Function(String message)? onWarning,
  LineReader? lineReader,
}) async {
  final String stdout;
  try {
    stdout = await runner(const [
      'dart',
      'analyze',
      '--format=json',
      '.',
    ], projectRoot);
  } on Object catch (e) {
    onWarning?.call('dart analyze could not be run ($e); no analyzer findings');
    return const [];
  }
  return parseAnalyzerJson(
    stdout,
    projectRoot: projectRoot,
    onWarning: onWarning,
    lineReader: lineReader,
  );
}
