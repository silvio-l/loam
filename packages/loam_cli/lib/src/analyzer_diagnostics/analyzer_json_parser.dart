import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../model/finding.dart';
import '../model/fingerprint.dart';
import '../model/project_path.dart';

/// Default `remedy` when the analyzer diagnostic has no `correctionMessage`.
const analyzerDefaultRemedy =
    'Fix the diagnostic as described in the analyzer documentation, or '
    'suppress it with a justified `// ignore:` comment.';

/// `Finding.kind` of every finding forwarded from the SDK analyzer.
const analyzerFindingKind = 'analyzer-diagnostic';

/// Reads the 1-based [line] of the file at [absolutePath], or `null`.
typedef LineReader = String? Function(String absolutePath, int line);

/// Maps an analyzer `severity` string to a loam [Severity].
///
/// Deterministic table (documented in `docs/developer-guide.md`):
/// `ERROR` → [Severity.error], `WARNING` → [Severity.warning],
/// `INFO` → [Severity.info]; anything else (unknown, missing, other case)
/// → [Severity.info].
Severity mapAnalyzerSeverity(Object? raw) {
  return switch (raw) {
    'ERROR' => Severity.error,
    'WARNING' => Severity.warning,
    _ => Severity.info,
  };
}

String? _readLineFromDisk(String absolutePath, int line) {
  try {
    final lines = File(absolutePath).readAsLinesSync();
    if (line < 1 || line > lines.length) return null;
    return lines[line - 1];
  } on Object {
    return null;
  }
}

/// Translates the stdout of `dart analyze --format=json` into [Finding]s with
/// `origin: analyzer`.
///
/// Never throws: empty, broken or unexpected output yields an empty list (or
/// skips just the malformed entry) and reports a human-readable hint through
/// [onWarning].
///
/// - `ruleId` is `analyzer/<code>`; `filePath` is project-relative POSIX.
/// - The fingerprint anchor is content based (code + trimmed source line, or
///   code + message when the line is unavailable), never the line number.
///   Identical anchors in one file get an occurrence suffix to stay unique.
/// - [lineReader] resolves source lines (default: reads from disk); inject it
///   in tests.
List<Finding> parseAnalyzerJson(
  String stdout, {
  required String projectRoot,
  void Function(String message)? onWarning,
  LineReader? lineReader,
}) {
  void warn(String m) => onWarning?.call(m);
  final readLine = lineReader ?? _readLineFromDisk;

  if (stdout.trim().isEmpty) {
    warn('analyzer output is empty; no analyzer diagnostics imported');
    return const [];
  }

  final Object? decoded;
  try {
    decoded = jsonDecode(stdout);
  } on FormatException catch (e) {
    warn('analyzer output is not valid JSON (${e.message}); ignored');
    return const [];
  }
  if (decoded is! Map || decoded['diagnostics'] is! List) {
    warn('analyzer output has no "diagnostics" list; ignored');
    return const [];
  }

  final findings = <Finding>[];
  final seen = <String, int>{};
  var skipped = 0;
  for (final entry in decoded['diagnostics'] as List) {
    final finding = _toFinding(entry, projectRoot, readLine, seen);
    if (finding == null) {
      skipped++;
    } else {
      findings.add(finding);
    }
  }
  if (skipped > 0) {
    warn('skipped $skipped malformed analyzer diagnostic(s)');
  }
  return findings;
}

Finding? _toFinding(
  Object? entry,
  String projectRoot,
  LineReader readLine,
  Map<String, int> seen,
) {
  if (entry is! Map) return null;
  final code = entry['code'];
  final message = entry['problemMessage'];
  final location = entry['location'];
  if (code is! String || code.isEmpty) return null;
  if (message is! String || location is! Map) return null;
  final file = location['file'];
  if (file is! String || file.isEmpty) return null;
  final start = (location['range'] as Object?) is Map
      ? (location['range'] as Map)['start']
      : null;
  final line = start is Map && start['line'] is int ? start['line'] as int : 1;
  final column = start is Map && start['column'] is int
      ? start['column'] as int
      : null;

  final absolute = p.isAbsolute(file) ? file : p.join(projectRoot, file);
  final relative = projectRelativePosixPath(absolute, projectRoot);
  final ruleId = 'analyzer/$code';

  final sourceLine = readLine(absolute, line)?.trim();
  final content = (sourceLine == null || sourceLine.isEmpty)
      ? message
      : sourceLine;
  final baseAnchor = '$code|$content';
  final occurrence = seen.update(
    '$relative|$baseAnchor',
    (n) => n + 1,
    ifAbsent: () => 0,
  );
  final anchor = occurrence == 0 ? baseAnchor : '$baseAnchor#$occurrence';

  final correction = entry['correctionMessage'];
  return Finding(
    ruleId: ruleId,
    severity: mapAnalyzerSeverity(entry['severity']),
    filePath: relative,
    line: line < 1 ? 1 : line,
    column: column,
    message: message,
    kind: analyzerFindingKind,
    remedy: correction is String && correction.trim().isNotEmpty
        ? correction
        : analyzerDefaultRemedy,
    origin: FindingOrigin.analyzer,
    fingerprint: computeFingerprint(
      ruleId: ruleId,
      relativePath: relative,
      semanticAnchor: anchor,
    ),
  );
}
