// Reads a `loam --format json` report, checks that its schema is the one this
// skill was written against, and hands the agent a structured, gate-aware view:
// the findings it should act on, and the baselined legacy findings only as
// counts (so they do not invite a mass refactor).
//
// Usage:
//   dart loam_findings.dart [--report <file>|-] [--baseline <baseline.json>]
//
// Without --report (or with `-`) the report is read from stdin.
//
// Exit codes: 0 = report read, schema compatible; 2 = schema drift or an
// unreadable report/baseline (the output says which); 64 = usage error.
//
// Only dart:io and dart:convert, so it runs as a plain script without a
// pubspec: the Dart SDK is already there in every Dart/Flutter project.
import 'dart:convert';
import 'dart:io';

/// The `schemaVersion` of the loam JSON report this skill understands.
/// Bump it together with SKILL.md once the skill is checked against a new
/// report schema; the loam repo test `skill_contract_test.dart` fails while
/// they differ from what `loam --format json` emits.
const supportedReportSchema = 3;

/// The `schemaVersion` of `baseline.json` this skill understands.
const supportedBaselineSchema = 1;

const _severityRank = {'error': 0, 'warning': 1, 'info': 2};

Future<void> main(List<String> args) async {
  String? reportPath;
  String? baselinePath;
  for (var i = 0; i < args.length; i++) {
    final arg = args[i];
    if ((arg == '--report' || arg == '--baseline') && i + 1 < args.length) {
      if (arg == '--report') {
        reportPath = args[++i];
      } else {
        baselinePath = args[++i];
      }
    } else if (arg == '-h' || arg == '--help') {
      stdout.writeln(
        'Usage: dart loam_findings.dart [--report <file>|-] '
        '[--baseline <baseline.json>]',
      );
      return;
    } else {
      stderr.writeln('loam_findings: unknown or incomplete argument "$arg".');
      exitCode = 64;
      return;
    }
  }

  final String reportText;
  try {
    reportText = (reportPath == null || reportPath == '-')
        ? await stdin.transform(utf8.decoder).join()
        : File(reportPath).readAsStringSync();
  } on FileSystemException catch (e) {
    _fail('cannot read the report: ${e.message} (${e.path})');
    return;
  }

  final report = _decodeObject(reportText);
  if (report == null) {
    _fail(
      'the report is not a JSON object. Run loam with --format json and '
      'read stdout only (notes and the gate verdict go to stderr).',
    );
    return;
  }
  final schema = report['schemaVersion'];
  if (schema != supportedReportSchema) {
    _fail(
      'report schemaVersion is ${schema ?? 'missing'}, this skill supports '
      '$supportedReportSchema. '
      '${schema is int && schema > supportedReportSchema ? 'loam is newer than the skill: update the loam.dev skill' : 'loam is older than the skill: update loam'} '
      'before trusting the fields.',
      drift: {'reportSchema': schema, 'supportedSchema': supportedReportSchema},
    );
    return;
  }

  final findings = [
    for (final f in (report['findings'] as List<dynamic>? ?? const []))
      if (f is Map<String, dynamic>) f,
  ];

  Set<String>? known;
  Map<String, dynamic>? baselineInfo;
  if (baselinePath != null) {
    final Map<String, dynamic>? baseline;
    try {
      baseline = _decodeObject(File(baselinePath).readAsStringSync());
    } on FileSystemException catch (e) {
      _fail(
        'cannot read the baseline: ${e.message} (${e.path}). Without a '
        'baseline, run `loam gate --absolute` or create one after cleaning up.',
      );
      return;
    }
    if (baseline == null ||
        baseline['schemaVersion'] != supportedBaselineSchema) {
      _fail(
        'baseline schemaVersion is ${baseline?['schemaVersion'] ?? 'missing'}, '
        'this skill supports $supportedBaselineSchema.',
        drift: {
          'baselineSchema': baseline?['schemaVersion'],
          'supportedSchema': supportedBaselineSchema,
        },
      );
      return;
    }
    known = {
      for (final e in (baseline['findings'] as List<dynamic>? ?? const []))
        if (e is Map<String, dynamic> && e['fingerprint'] is String)
          e['fingerprint'] as String,
    };
    baselineInfo = {
      'entries': known.length,
      'rulesetVersion': baseline['rulesetVersion'],
      'rulesetMatches': baseline['rulesetVersion'] == report['ruleset'],
    };
  }

  final actionable = <Map<String, dynamic>>[];
  final baselinedByRule = <String, int>{};
  for (final f in findings) {
    if (known != null && known.contains(f['fingerprint'])) {
      final rule = '${f['ruleId']}';
      baselinedByRule[rule] = (baselinedByRule[rule] ?? 0) + 1;
    } else {
      actionable.add(f);
    }
  }
  actionable.sort(_byImpact);

  final out = <String, dynamic>{
    'compatible': true,
    'reportSchema': schema,
    'tool': report['tool'],
    'ruleset': report['ruleset'],
    'summary': report['summary'],
    'mode': known == null ? 'full-audit' : 'ratchet',
    if (baselineInfo != null) 'baseline': baselineInfo,
    'findings': actionable,
    'baselined': {
      'total': baselinedByRule.values.fold<int>(0, (a, b) => a + b),
      'byRule': Map.fromEntries(
        baselinedByRule.entries.toList()
          ..sort((a, b) => a.key.compareTo(b.key)),
      ),
    },
    if (report['recommendations'] != null)
      'recommendations': report['recommendations'],
  };
  stdout.writeln(const JsonEncoder.withIndent('  ').convert(out));
}

int _byImpact(Map<String, dynamic> a, Map<String, dynamic> b) {
  final s = (_severityRank[a['severity']] ?? 3).compareTo(
    _severityRank[b['severity']] ?? 3,
  );
  if (s != 0) return s;
  final p = '${a['filePath']}'.compareTo('${b['filePath']}');
  if (p != 0) return p;
  return ((a['line'] as num?) ?? 0).compareTo((b['line'] as num?) ?? 0);
}

Map<String, dynamic>? _decodeObject(String text) {
  try {
    final decoded = jsonDecode(text);
    return decoded is Map<String, dynamic> ? decoded : null;
  } on FormatException {
    return null;
  }
}

void _fail(String reason, {Map<String, dynamic>? drift}) {
  stdout.writeln(
    const JsonEncoder.withIndent('  ').convert({
      'compatible': false,
      'error': reason,
      if (drift != null) ...drift,
    }),
  );
  exitCode = 2;
}
