@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../support/cli_runner.dart';

/// An external SARIF source from `sources:` in loam.yaml joins scan, gate and
/// baseline with its own origin; a missing file never aborts a scan but keeps
/// the baseline from being rewritten.

const _config = '''
sources:
  - name: semgrep
    sarif: build/semgrep.sarif
''';

Directory _project({String config = _config}) {
  final dir = Directory.systemTemp.createTempSync('loam_ext_source_');
  addTearDown(() => dir.deleteSync(recursive: true));
  File(p.join(dir.path, 'pubspec.yaml')).writeAsStringSync('''
name: ext_source_pkg
publish_to: none
environment:
  sdk: ">=3.0.0 <4.0.0"
''');
  Directory(p.join(dir.path, 'lib')).createSync();
  File(
    p.join(dir.path, 'lib', 'a.dart'),
  ).writeAsStringSync('void main() {\n  print(1);\n  print(2);\n}\n');
  File(p.join(dir.path, 'loam.yaml')).writeAsStringSync(config);
  return dir;
}

void _writeSarif(Directory dir, List<int> lines) {
  final file = File(p.join(dir.path, 'build', 'semgrep.sarif'))
    ..parent.createSync(recursive: true);
  file.writeAsStringSync(
    jsonEncode({
      'version': '2.1.0',
      'runs': [
        {
          'tool': {
            'driver': {'name': 'semgrep'},
          },
          'results': [
            for (final line in lines)
              {
                'ruleId': 'no-print',
                'level': 'error',
                'message': {'text': 'print found'},
                'locations': [
                  {
                    'physicalLocation': {
                      'artifactLocation': {'uri': 'lib/a.dart'},
                      'region': {'startLine': line},
                    },
                  },
                ],
              },
          ],
        },
      ],
    }),
  );
}

List<Map<Object?, Object?>> _findings(String stdout) => [
  for (final f in (jsonDecode(stdout) as Map)['findings'] as List)
    f as Map<Object?, Object?>,
];

void main() {
  test('a configured SARIF source shows up with its own origin', () async {
    final dir = _project();
    _writeSarif(dir, [2, 2]);
    final result = await runCli(['--format', 'json', 'scan', dir.path]);
    final external = _findings(
      result.stdout,
    ).where((f) => f['origin'] == 'semgrep').toList();
    expect(external, hasLength(1), reason: result.stderr);
    expect(external.single['ruleId'], 'semgrep/no-print');
    expect(external.single['filePath'], 'lib/a.dart');
  });

  test('--no-a11y keeps the configured sources', () async {
    final dir = _project();
    _writeSarif(dir, [2]);
    final result = await runCli([
      '--format',
      'json',
      'scan',
      '--no-a11y',
      dir.path,
    ]);
    expect(
      _findings(result.stdout).where((f) => f['origin'] == 'semgrep'),
      hasLength(1),
      reason: result.stderr,
    );
  });

  test('ignore globs apply to external findings', () async {
    final dir = _project(config: '$_config\nignore:\n  - lib/**\n');
    _writeSarif(dir, [2]);
    final result = await runCli(['--format', 'json', 'scan', dir.path]);
    expect(
      _findings(result.stdout).where((f) => f['origin'] == 'semgrep'),
      isEmpty,
    );
  });

  test(
    'baseline freezes an external finding, a new one fails the gate',
    () async {
      final dir = _project();
      _writeSarif(dir, [2]);
      final write = await runCli(['baseline', '--write', dir.path]);
      expect(write.exitCode, 0, reason: write.stderr);

      final same = await runCli(['gate', dir.path]);
      expect(same.exitCode, 0, reason: same.stdout + same.stderr);

      _writeSarif(dir, [2, 3]);
      final regression = await runCli(['gate', dir.path]);
      expect(regression.exitCode, isNot(0));
    },
  );

  test(
    'a missing SARIF file warns, the scan goes on, baseline refuses',
    () async {
      final dir = _project();
      final scan = await runCli(['--format', 'json', 'scan', dir.path]);
      expect(scan.exitCode, anyOf(0, 1));
      expect(scan.stderr, contains('build/semgrep.sarif'));

      final write = await runCli(['baseline', '--write', dir.path]);
      expect(write.exitCode, isNot(0));
      expect(File(p.join(dir.path, 'baseline.json')).existsSync(), isFalse);
    },
  );
}
