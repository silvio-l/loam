import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../config/source_config.dart';
import '../model/finding.dart';
import '../model/fingerprint.dart';
import '../model/project_path.dart';
import 'finding_adapter.dart';

/// `Finding.kind` of every finding read from a SARIF source.
const sarifFindingKind = 'external-finding';

/// An external tool's SARIF file (`sources:` in `loam.yaml`) as a
/// [FindingAdapter]. loam reads the file; it never starts the tool.
final class SarifAdapter implements FindingAdapter {
  /// Creates the source for [config].
  const SarifAdapter(this.config);

  /// The `sources:` entry this source reads.
  final SourceConfig config;

  @override
  String get name => config.name;

  /// A missing or unreadable file yields an empty list and an [onSkipped]
  /// message that names the fix.
  @override
  Future<List<Finding>> collect(
    String projectRoot, {
    required void Function(String message) onSkipped,
  }) async {
    final path = p.normalize(
      p.join(projectRoot, p.joinAll(p.posix.split(config.sarif))),
    );
    void skip(String reason) => onSkipped(
      'source "$name" skipped: $reason; write ${config.sarif} before the run '
      'or remove the source from loam.yaml',
    );
    final String text;
    try {
      text = File(path).readAsStringSync();
    } on FileSystemException {
      skip('${config.sarif} not found');
      return const [];
    }
    return parseSarif(
      text,
      sourceName: name,
      projectRoot: projectRoot,
      onBroken: skip,
    );
  }

  @override
  Set<String> overlappingLoamRules(String ruleId) => const {};
}

/// Translates a SARIF 2.1.0 log into [Finding]s with origin [sourceName].
///
/// - `ruleId` is `<sourceName>/<result ruleId>`; `filePath` is
///   project-relative POSIX. A `file:` URI or a relative URI (resolved
///   against its `uriBaseId` from `originalUriBaseIds`, else [projectRoot])
///   is accepted; results outside [projectRoot] are left out.
/// - Severity: `level` of the result, else of the rule's
///   `defaultConfiguration`, else SARIF's default `warning`; `error` →
///   error, `warning` → warning, `note`/`none` → info.
/// - The fingerprint anchor is content based (rule + trimmed source line, or
///   rule + message), never the line number; identical anchors in one file get
///   an occurrence suffix.
///
/// Never throws: output that is not a SARIF log calls [onBroken] and yields an
/// empty list; a single result without rule or location is left out.
List<Finding> parseSarif(
  String text, {
  required String sourceName,
  required String projectRoot,
  required void Function(String reason) onBroken,
}) {
  final Object? doc;
  try {
    doc = jsonDecode(text);
  } on FormatException {
    onBroken('not valid JSON');
    return const [];
  }
  final runs = doc is Map ? doc['runs'] : null;
  if (runs is! List) {
    onBroken('no SARIF "runs" array');
    return const [];
  }
  final seen = <String, int>{};
  final findings = <Finding>[];
  for (final run in runs) {
    if (run is! Map) continue;
    final rules = _rulesById(run);
    final bases = _uriBases(run, projectRoot);
    final results = run['results'];
    if (results is! List) continue;
    for (final result in results) {
      final f = _toFinding(
        result,
        sourceName: sourceName,
        projectRoot: projectRoot,
        rules: rules,
        bases: bases,
        seen: seen,
      );
      if (f != null) findings.add(f);
    }
  }
  return findings;
}

Map<String, Map<Object?, Object?>> _rulesById(Map<Object?, Object?> run) {
  final tool = run['tool'];
  final driver = tool is Map ? tool['driver'] : null;
  final rules = driver is Map ? driver['rules'] : null;
  return {
    if (rules is List)
      for (final rule in rules)
        if (rule is Map && rule['id'] is String) rule['id'] as String: rule,
  };
}

/// `originalUriBaseIds` of [run] that point at a local directory.
Map<String, String> _uriBases(Map<Object?, Object?> run, String projectRoot) {
  final raw = run['originalUriBaseIds'];
  final bases = <String, String>{};
  if (raw is! Map) return bases;
  for (final entry in raw.entries) {
    final uri = entry.value is Map ? (entry.value as Map)['uri'] : null;
    if (uri is! String) continue;
    final dir = _toLocalPath(uri, projectRoot);
    if (dir != null) bases['${entry.key}'] = dir;
  }
  return bases;
}

String? _toLocalPath(String uri, String base) {
  final Uri parsed;
  try {
    parsed = Uri.parse(uri);
  } on FormatException {
    return null;
  }
  if (parsed.hasScheme) {
    if (parsed.scheme != 'file') return null;
    return p.normalize(parsed.toFilePath());
  }
  final relative = Uri.decodeComponent(parsed.path);
  return p.normalize(p.join(base, p.joinAll(p.posix.split(relative))));
}

/// Where a SARIF result points: absolute path, project-relative POSIX path,
/// 1-based line and optional column.
typedef _Location = ({String absolute, String relative, int line, int? column});

/// The first `physicalLocation` of [result] inside [projectRoot], or `null`.
_Location? _location(
  Map<Object?, Object?> result,
  String projectRoot,
  Map<String, String> bases,
) {
  final locations = result['locations'];
  final first = locations is List && locations.isNotEmpty
      ? locations.first
      : null;
  final physical = first is Map ? first['physicalLocation'] : null;
  final artifact = physical is Map ? physical['artifactLocation'] : null;
  if (artifact is! Map) return null;
  final uri = artifact['uri'];
  if (uri is! String || uri.isEmpty) return null;
  final baseId = artifact['uriBaseId'];
  final base = (baseId is String ? bases[baseId] : null) ?? projectRoot;
  final absolute = _toLocalPath(uri, base);
  if (absolute == null || !p.isWithin(projectRoot, absolute)) return null;
  final region = (physical as Map)['region'];
  return (
    absolute: absolute,
    relative: projectRelativePosixPath(absolute, projectRoot),
    line: _positive(region is Map ? region['startLine'] : null) ?? 1,
    column: _positive(region is Map ? region['startColumn'] : null),
  );
}

int? _positive(Object? value) => value is int && value > 0 ? value : null;

/// Content-based fingerprint anchor: rule + trimmed source line (or the
/// message), with an occurrence suffix for repeats in one file.
String _anchor(String id, _Location at, String message, Map<String, int> seen) {
  final sourceLine = _readLineFromDisk(at.absolute, at.line)?.trim();
  final content = (sourceLine == null || sourceLine.isEmpty)
      ? message
      : sourceLine;
  final base = '$id|$content';
  final occurrence = seen.update(
    '${at.relative}|$base',
    (n) => n + 1,
    ifAbsent: () => 0,
  );
  return occurrence == 0 ? base : '$base#$occurrence';
}

Finding? _toFinding(
  Object? result, {
  required String sourceName,
  required String projectRoot,
  required Map<String, Map<Object?, Object?>> rules,
  required Map<String, String> bases,
  required Map<String, int> seen,
}) {
  if (result is! Map) return null;
  final ref = result['rule'];
  final id = result['ruleId'] ?? (ref is Map ? ref['id'] : null);
  if (id is! String || id.isEmpty) return null;
  final at = _location(result, projectRoot, bases);
  if (at == null) return null;
  final rule = rules[id];
  final message =
      _text(result['message']) ?? _text(rule?['shortDescription']) ?? id;
  final ruleId = '$sourceName/$id';
  return Finding(
    ruleId: ruleId,
    severity: _severity(result['level'] ?? _defaultLevel(rule)),
    filePath: at.relative,
    line: at.line,
    column: at.column,
    message: message,
    kind: sarifFindingKind,
    remedy:
        _text(rule?['help']) ??
        'Fix the issue as described by $sourceName, or suppress it in '
            '$sourceName and regenerate its SARIF file.',
    origin: FindingOrigin.source(sourceName),
    fingerprint: computeFingerprint(
      ruleId: ruleId,
      relativePath: at.relative,
      semanticAnchor: _anchor(id, at, message, seen),
    ),
  );
}

Object? _defaultLevel(Map<Object?, Object?>? rule) {
  final config = rule?['defaultConfiguration'];
  return config is Map ? config['level'] : null;
}

Severity _severity(Object? level) => switch (level) {
  'error' => Severity.error,
  'note' || 'none' => Severity.info,
  _ => Severity.warning,
};

String? _text(Object? message) {
  final text = message is Map ? message['text'] : null;
  return text is String && text.trim().isNotEmpty ? text.trim() : null;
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
