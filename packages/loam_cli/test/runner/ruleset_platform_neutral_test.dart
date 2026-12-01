@TestOn('vm')
library;

import 'dart:io';

import 'package:loam/src/config/config_loader.dart';
import 'package:loam/src/config/loam_config.dart';
import 'package:loam/src/runner/analysis_runner.dart';
import 'package:test/test.dart';

void main() {
  test('ruleset hash is identical for a CRLF and an LF loam.yaml', () async {
    const yaml =
        'source_dirs:\n  - lib\n  - tool\n'
        'layers:\n  ui: lib/ui\n  data: lib/data\n'
        'code_duplicates:\n  boilerplate_methods:\n    - build\n';
    final lf = Directory.systemTemp.createTempSync('loam_lf_');
    final crlf = Directory.systemTemp.createTempSync('loam_crlf_');
    addTearDown(() {
      lf.deleteSync(recursive: true);
      crlf.deleteSync(recursive: true);
    });
    File('${lf.path}/loam.yaml').writeAsStringSync(yaml);
    File(
      '${crlf.path}/loam.yaml',
    ).writeAsStringSync(yaml.replaceAll('\n', '\r\n'));
    final a = AnalysisRunner.rulesetVersionForConfig(
      await ConfigLoader.load(lf.path),
    );
    final b = AnalysisRunner.rulesetVersionForConfig(
      await ConfigLoader.load(crlf.path),
    );
    expect(b, a);
  });

  test('ruleset hash ignores path separators in configured dirs', () {
    LoamConfig cfg(List<String> dirs, Map<String, String> layers) => LoamConfig(
      ruleToggles: const {},
      ignoreGlobs: const [],
      sourceDirs: dirs,
      layers: layers,
    );
    expect(
      AnalysisRunner.rulesetVersionForConfig(
        cfg([r'lib\src'], {'ui': r'lib\ui'}),
      ),
      AnalysisRunner.rulesetVersionForConfig(
        cfg(['lib/src'], {'ui': 'lib/ui'}),
      ),
    );
  });
}
