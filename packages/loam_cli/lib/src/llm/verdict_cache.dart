import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'slop_prompt.dart';
import 'verdict.dart';

const _kSchemaVersion = 1;

/// Normalises [code] so that insignificant whitespace changes keep the key:
/// line endings become `\n`, trailing whitespace per line and leading/trailing
/// blank lines are removed.
String normalizeCode(String code) => code
    .replaceAll('\r\n', '\n')
    .replaceAll('\r', '\n')
    .split('\n')
    .map((l) => l.replaceFirst(RegExp(r'[ \t]+$'), ''))
    .join('\n')
    .trim();

/// Cache key: `sha256(normalizeCode(code))` plus [promptVersion].
String verdictKey(String code, String promptVersion) =>
    '${sha256.convert(utf8.encode(normalizeCode(code)))}@$promptVersion';

/// Verdicts keyed by `sha256(normalised code)` + prompt version, persisted in
/// `.loam/verdicts.json` (deterministic, key-sorted output).
///
/// Entries of other prompt versions are kept on disk but never count as hits.
class VerdictCache {
  /// Creates a cache for [promptVersion] with optional existing [entries]
  /// (full keys including version).
  VerdictCache({
    this.promptVersion = slopPromptVersion,
    Map<String, Verdict>? entries,
  }) : _entries = {...?entries};

  /// Prompt version that hits are matched against.
  final String promptVersion;

  final Map<String, Verdict> _entries;

  /// Relative path of the cache file inside a project root.
  static const relativePath = '.loam/verdicts.json';

  /// Number of stored entries (all prompt versions).
  int get length => _entries.length;

  /// Verdict for [code] under the current [promptVersion], or null.
  Verdict? lookup(String code) => _entries[verdictKey(code, promptVersion)];

  /// Stores [verdict] for [code] under the current [promptVersion].
  void put(String code, Verdict verdict) {
    _entries[verdictKey(code, promptVersion)] = verdict;
  }

  /// Loads `<projectRoot>/.loam/verdicts.json`; a missing file yields an empty
  /// cache. Throws [VerdictFormatException] for corrupt content.
  static VerdictCache load(
    String projectRoot, {
    String promptVersion = slopPromptVersion,
  }) {
    final file = File('$projectRoot/$relativePath');
    if (!file.existsSync()) return VerdictCache(promptVersion: promptVersion);
    final Object? json;
    try {
      json = jsonDecode(file.readAsStringSync());
    } on FormatException catch (e) {
      throw VerdictFormatException(
        'verdicts.json is not valid JSON: ${e.message}',
      );
    }
    if (json is! Map || json['schemaVersion'] != _kSchemaVersion) {
      throw const VerdictFormatException(
        'verdicts.json has an unsupported schema',
      );
    }
    final raw = json['verdicts'];
    if (raw is! Map) {
      throw const VerdictFormatException('verdicts.json lacks "verdicts"');
    }
    return VerdictCache(
      promptVersion: promptVersion,
      entries: {
        for (final e in raw.entries) e.key as String: Verdict.fromJson(e.value),
      },
    );
  }

  /// Serialises with sorted keys and a trailing newline (clean git diffs).
  String toJsonString() {
    final keys = _entries.keys.toList()..sort();
    return '${const JsonEncoder.withIndent('  ').convert({
      'schemaVersion': _kSchemaVersion,
      'verdicts': {for (final k in keys) k: _entries[k]!.toJson()},
    })}\n';
  }

  /// Writes the cache to `<projectRoot>/.loam/verdicts.json`.
  void save(String projectRoot) {
    final file = File('$projectRoot/$relativePath');
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(toJsonString());
  }
}
