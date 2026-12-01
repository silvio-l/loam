@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../support/cli_runner.dart';

/// The SDK analyzer's diagnostics join scan/gate/baseline: both origins show
/// up once, the switches turn the import off, the baseline freezes them, and
/// broken analyzer output never aborts a run. The analyzer process is injected.

Directory _project({String? config}) {
  final dir = Directory.systemTemp.createTempSync('loam_analyzer_int_');
  addTearDown(() => dir.deleteSync(recursive: true));
  File(p.join(dir.path, 'pubspec.yaml')).writeAsStringSync('''
name: analyzer_int_pkg
publish_to: none
environment:
  sdk: ">=3.0.0 <4.0.0"
''');
  Directory(p.join(dir.path, 'lib')).createSync();
  File(p.join(dir.path, 'lib', 'a.dart')).writeAsStringSync(
    'class Unused {}\n'
    'void f() {\n'
    '  try {\n'
    '    g();\n'
    '  } catch (e) {}\n'
    '}\n'
    'void g() {}\n',
  );
  if (config != null) {
    File(p.join(dir.path, 'loam.yaml')).writeAsStringSync(config);
  }
  return dir;
}

Map<String, Object?> _diag(
  Directory dir,
  String code,
  int line, {
  String severity = 'WARNING',
}) => {
  'code': code,
  'severity': severity,
  'problemMessage': 'diagnostic $code',
  'location': {
    'file': p.join(dir.path, 'lib', 'a.dart'),
    'range': {
      'start': {'line': line, 'column': 1},
    },
  },
};

String _output(List<Map<String, Object?>> diagnostics) =>
    jsonEncode({'diagnostics': diagnostics});

List<String> _ruleIds(String stdout) => [
  for (final f in (jsonDecode(stdout) as Map)['findings'] as List)
    (f as Map)['ruleId'] as String,
];

void main() {
  test('findings of both origins appear once, overlaps are dropped', () async {
    final dir = _project();
    final out = _output([
      _diag(dir, 'unused_element', 1),
      _diag(dir, 'unused_element', 1), // exact duplicate
      _diag(dir, 'empty_catches', 5), // loam's slop-empty-catch reports it
    ]);
    final result = await runCli([
      '--format',
      'json',
      'scan',
      dir.path,
    ], analyzerOutput: out);
    final ids = _ruleIds(result.stdout);
    expect(ids.where((i) => i == 'analyzer/unused_element'), hasLength(1));
    expect(ids, contains('unused-public-exports'));
    expect(ids, contains('slop-empty-catch'));
    expect(ids, isNot(contains('analyzer/empty_catches')));
  });

  test('--no-analyzer and `analyzer: false` switch the import off', () async {
    final withFlag = _project();
    final out = _output([_diag(withFlag, 'unused_element', 1)]);
    final flagged = await runCli([
      '--format',
      'json',
      'scan',
      '--no-analyzer',
      withFlag.path,
    ], analyzerOutput: out);
    expect(
      _ruleIds(flagged.stdout),
      isNot(contains('analyzer/unused_element')),
    );

    final withConfig = _project(config: 'analyzer: false\n');
    final configured = await runCli([
      '--format',
      'json',
      'scan',
      withConfig.path,
    ], analyzerOutput: _output([_diag(withConfig, 'unused_element', 1)]));
    expect(
      _ruleIds(configured.stdout),
      isNot(contains('analyzer/unused_element')),
    );

    final on = await runCli([
      '--format',
      'json',
      'scan',
      withFlag.path,
    ], analyzerOutput: out);
    expect(_ruleIds(on.stdout), contains('analyzer/unused_element'));
  });

  test(
    'baseline freezes an analyzer finding, a new one fails the gate',
    () async {
      final dir = _project();
      final frozen = _output([_diag(dir, 'unused_element', 1)]);
      final write = await runCli([
        'baseline',
        '--write',
        dir.path,
      ], analyzerOutput: frozen);
      expect(write.exitCode, 0);

      final same = await runCli(['gate', dir.path], analyzerOutput: frozen);
      expect(same.exitCode, 0, reason: same.stdout + same.stderr);

      final more = _output([
        _diag(dir, 'unused_element', 1),
        _diag(dir, 'unused_local_variable', 4, severity: 'ERROR'),
      ]);
      final regression = await runCli(['gate', dir.path], analyzerOutput: more);
      expect(regression.exitCode, isNot(0));
    },
  );

  test('broken analyzer output does not abort the run', () async {
    final dir = _project();
    final result = await runCli([
      '--format',
      'json',
      'scan',
      dir.path,
    ], analyzerOutput: 'not json {');
    expect(result.exitCode, anyOf(0, 1));
    expect(_ruleIds(result.stdout), contains('unused-public-exports'));
    expect(result.stderr, contains('--no-analyzer'));
  });

  test('--no-a11y keeps `analyzer: false` from loam.yaml', () async {
    final dir = _project(config: 'analyzer: false\n');
    final result = await runCli([
      '--format',
      'json',
      'scan',
      '--no-a11y',
      dir.path,
    ], analyzerOutput: _output([_diag(dir, 'unused_element', 1)]));
    expect(_ruleIds(result.stdout), isNot(contains('analyzer/unused_element')));
  });

  test(
    'baseline --prune keeps analyzer entries when the analyzer fails',
    () async {
      final dir = _project();
      final frozen = _output([_diag(dir, 'unused_element', 1)]);
      await runCli(['baseline', '--write', dir.path], analyzerOutput: frozen);
      final file = File(p.join(dir.path, 'baseline.json'));
      final before = file.readAsStringSync();

      final result = await runCli([
        'baseline',
        '--prune',
        dir.path,
      ], analyzerOutput: () async => throw const ProcessException('dart', []));
      expect(result.exitCode, isNot(0));
      expect(file.readAsStringSync(), before);
    },
  );

  for (final flag in ['--update', '--write']) {
    test('baseline $flag refuses to rewrite when the analyzer fails', () async {
      final dir = _project();
      final frozen = _output([_diag(dir, 'unused_element', 1)]);
      await runCli(['baseline', '--write', dir.path], analyzerOutput: frozen);
      final file = File(p.join(dir.path, 'baseline.json'));
      final before = file.readAsStringSync();

      final result = await runCli([
        'baseline',
        flag,
        dir.path,
      ], analyzerOutput: () async => throw const ProcessException('dart', []));
      expect(result.exitCode, isNot(0));
      expect(file.readAsStringSync(), before);
    });
  }
}
