@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:loam/src/baseline/baseline_engine.dart';
import 'package:loam/src/model/anchor.dart';
import 'package:loam/src/model/finding.dart';
import 'package:test/test.dart';

void main() {
  test('anchor ignores CRLF vs LF in the hashed content', () {
    expect(
      AnchorCounter().next('A.b', 'x();\r\ny();\r\n'),
      AnchorCounter().next('A.b', 'x();\ny();\n'),
    );
  });

  test('legacy pairing compares a Windows path against a POSIX baseline', () {
    final tmp = Directory.systemTemp.createTempSync('loam_platform_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    File('${tmp.path}/baseline.json').writeAsStringSync(
      jsonEncode({
        'schemaVersion': 1,
        'rulesetVersion': 'ruleset@x',
        'findings': [
          {
            'fingerprint': 'old',
            'ruleId': 'r',
            'filePath': 'lib/a.dart',
            'line': 1,
            'message': 'm',
          },
        ],
      }),
    );
    final engine = BaselineEngine(projectRoot: tmp.path);
    final diff = engine.diff([
      const Finding(
        ruleId: 'r',
        severity: Severity.warning,
        filePath: r'lib\a.dart',
        line: 1,
        message: 'm',
        fingerprint: 'new',
      ),
    ], engine.read());
    expect(diff.newFindings, isEmpty);
    expect(diff.keptFindings, hasLength(1));
  });
}
