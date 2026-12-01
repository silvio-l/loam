@TestOn('vm')
library;

import 'dart:io';

import 'package:loam/src/config/config_loader.dart';
import 'package:loam/src/config/loam_config.dart';
import 'package:loam/src/runner/analysis_runner.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

/// `sources:` in loam.yaml: paths resolve against the declaring file, layers
/// merge by name, invalid entries fail loudly, and the sources are part of the
/// ruleset version.
void main() {
  late Directory repo;

  void writeYaml(Directory dir, String body) {
    dir.createSync(recursive: true);
    File(p.join(dir.path, 'loam.yaml')).writeAsStringSync(body);
  }

  setUp(() {
    repo = Directory.systemTemp.createTempSync('loam_sources_');
    Directory(p.join(repo.path, '.git')).createSync();
  });
  tearDown(() => repo.deleteSync(recursive: true));

  test('sarif paths resolve against the declaring loam.yaml', () async {
    writeYaml(
      repo,
      'sources:\n'
      '  - {name: semgrep, sarif: build/semgrep.sarif}\n'
      '  - {name: lint, sarif: reports/lint.sarif}\n',
    );
    final pkg = Directory(p.join(repo.path, 'packages', 'app'));
    writeYaml(
      pkg,
      'sources:\n'
      '  - {name: lint, sarif: out/lint.sarif}\n'
      '  - {name: custom, sarif: ./custom.sarif}\n',
    );

    final config = await ConfigLoader.load(pkg.path);

    expect(config.sources.map((s) => '$s'), [
      'semgrep:../../build/semgrep.sarif',
      'lint:out/lint.sarif',
      'custom:custom.sarif',
    ]);
  });

  for (final (label, yaml) in [
    ('reserved name', 'sources:\n  - {name: analyzer, sarif: a.sarif}\n'),
    ('invalid name', 'sources:\n  - {name: "Sem Grep", sarif: a.sarif}\n'),
    (
      'duplicate name',
      'sources:\n  - {name: a, sarif: a.sarif}\n  - {name: a, sarif: b.sarif}\n',
    ),
    ('missing sarif', 'sources:\n  - {name: a}\n'),
    ('absolute path', 'sources:\n  - {name: a, sarif: /tmp/a.sarif}\n'),
    ('unknown key', 'sources:\n  - {name: a, sarif: a.sarif, cmd: x}\n'),
    ('not a list', 'sources: a.sarif\n'),
  ]) {
    test('rejects $label', () async {
      writeYaml(repo, yaml);
      await expectLater(
        ConfigLoader.load(repo.path),
        throwsA(isA<ConfigLoadException>()),
      );
    });
  }

  test('sources change the ruleset version', () {
    const plain = LoamConfig.defaults();
    const withSource = LoamConfig(
      ruleToggles: {},
      ignoreGlobs: [],
      sources: [SourceConfig(name: 'semgrep', sarif: 'semgrep.sarif')],
    );
    expect(
      AnalysisRunner.rulesetVersionForConfig(withSource),
      isNot(AnalysisRunner.rulesetVersionForConfig(plain)),
    );
  });
}
