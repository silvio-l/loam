import 'dart:io';

import 'package:loam/src/analyzer_diagnostics/analyzer_json_parser.dart';
import 'package:loam/src/analyzer_diagnostics/analyzer_runner.dart';
import 'package:loam/src/model/finding.dart';
import 'package:test/test.dart';

// Real output of `dart analyze --format=json` (SDK 3.x), shortened.
const _real = '''
{"version":1,"diagnostics":[{"code":"undefined_function","severity":"ERROR","type":"COMPILE_TIME_ERROR","location":{"file":"/proj/lib/a.dart","range":{"start":{"offset":62,"line":3,"column":12},"end":{"offset":71,"line":3,"column":21}}},"problemMessage":"The function 'undefined' isn't defined.","correctionMessage":"Try importing the library.","documentation":"https://dart.dev/diagnostics/undefined_function"},{"code":"unused_local_variable","severity":"WARNING","type":"STATIC_WARNING","location":{"file":"/proj/lib/a.dart","range":{"start":{"offset":32,"line":2,"column":15},"end":{"offset":33,"line":2,"column":16}}},"problemMessage":"The value of the local variable 'a' isn't used."},{"code":"unused_import","severity":"INFO","type":"HINT","location":{"file":"/proj/lib/b.dart","range":{"start":{"offset":0,"line":1,"column":8},"end":{"offset":5,"line":1,"column":13}}},"problemMessage":"Unused import."}]}
''';

String? _noLines(String path, int line) => null;

List<Finding> _parse(String s, {List<String>? warnings, LineReader? reader}) =>
    parseAnalyzerJson(
      s,
      projectRoot: '/proj',
      onWarning: warnings?.add,
      lineReader: reader ?? _noLines,
    );

void main() {
  test('maps real output: ruleId, path, severity, origin, kind, remedy', () {
    final f = _parse(_real);
    expect(f.map((e) => e.ruleId), [
      'analyzer/undefined_function',
      'analyzer/unused_local_variable',
      'analyzer/unused_import',
    ]);
    expect(f.map((e) => e.severity), [
      Severity.error,
      Severity.warning,
      Severity.info,
    ]);
    expect(f.first.filePath, 'lib/a.dart');
    expect(f.first.line, 3);
    expect(f.first.column, 12);
    expect(f.every((e) => e.origin == FindingOrigin.analyzer), isTrue);
    expect(f.every((e) => e.kind == analyzerFindingKind), isTrue);
    expect(f.first.remedy, 'Try importing the library.');
    expect(f[1].remedy, analyzerDefaultRemedy);
  });

  test('same input gives identical findings and fingerprints', () {
    final a = _parse(_real).map((e) => e.fingerprint).toList();
    final b = _parse(_real).map((e) => e.fingerprint).toList();
    expect(a, b);
    expect(a.toSet(), hasLength(3));
  });

  test('fingerprint ignores line number, follows line content', () {
    String shifted(int line) => _real.replaceAll('"line":3,', '"line":$line,');
    String? at(String _, int l) => 'undefined();';
    final base = _parse(_real, reader: at).first.fingerprint;
    expect(_parse(shifted(30), reader: at).first.fingerprint, base);
    final other = _parse(_real, reader: (_, _) => 'other();').first.fingerprint;
    expect(other, isNot(base));
  });

  test('identical diagnostics in one file stay distinguishable', () {
    const one =
        '{"code":"unused_import","severity":"INFO","location":{"file":"/proj/l.dart","range":{"start":{"line":1,"column":1}}},"problemMessage":"Unused."}';
    final f = _parse('{"diagnostics":[$one,$one]}');
    expect(f[0].fingerprint, isNot(f[1].fingerprint));
  });

  test('unknown or missing severity maps to info', () {
    expect(mapAnalyzerSeverity('FATAL'), Severity.info);
    expect(mapAnalyzerSeverity('error'), Severity.info);
    expect(mapAnalyzerSeverity(null), Severity.info);
    final f = _parse(
      '{"diagnostics":[{"code":"x","severity":"WEIRD","location":{"file":"/proj/a.dart"},"problemMessage":"m"}]}',
    );
    expect(f.single.severity, Severity.info);
    expect(f.single.line, 1);
  });

  for (final (name, input) in [
    ('empty', ''),
    ('whitespace', '  \n'),
    ('broken json', '{"diagnostics": ['),
    ('plain text', 'Analyzing proj...\nNo issues found!'),
    ('wrong shape', '[1,2]'),
    ('diagnostics not a list', '{"diagnostics": 5}'),
  ]) {
    test('$name -> empty list plus warning, no exception', () {
      final w = <String>[];
      expect(_parse(input, warnings: w), isEmpty);
      expect(w, hasLength(1));
    });
  }

  test('malformed entries are skipped with one warning', () {
    final w = <String>[];
    final f = _parse(
      '{"diagnostics":[42,{"code":"a"},{"code":"ok","location":{"file":"/proj/a.dart"},"problemMessage":"m"}]}',
      warnings: w,
    );
    expect(f.map((e) => e.ruleId), ['analyzer/ok']);
    expect(w.single, contains('2'));
  });

  test(
    'runner passes stdout to the parser; process failure is a warning',
    () async {
      final w = <String>[];
      final ok = await runAnalyzerDiagnostics(
        projectRoot: '/proj',
        runner: (cmd, cwd) async {
          expect(cmd, contains('--format=json'));
          expect(cwd, '/proj');
          return _real;
        },
        lineReader: _noLines,
      );
      expect(ok, hasLength(3));
      final bad = await runAnalyzerDiagnostics(
        projectRoot: '/proj',
        runner: (_, _) async => throw const ProcessException('dart', []),
        onWarning: w.add,
      );
      expect(bad, isEmpty);
      expect(w, hasLength(1));
    },
  );
}
