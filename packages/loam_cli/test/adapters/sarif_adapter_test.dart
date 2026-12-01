@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:loam/src/adapters/sarif_adapter.dart';
import 'package:loam/src/model/finding.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

/// SARIF → findings: rule prefix, origin, severity, paths. Real files, since
/// the fingerprint anchor reads the source line.

late Directory _root;

String _sarif(List<Map<String, Object?>> results, {Object? bases}) =>
    jsonEncode({
      'version': '2.1.0',
      'runs': [
        {
          'tool': {
            'driver': {
              'name': 'semgrep',
              'rules': [
                {
                  'id': 'no-print',
                  'defaultConfiguration': {'level': 'error'},
                  'help': {'text': 'Use a logger.'},
                },
              ],
            },
          },
          'originalUriBaseIds': ?bases,
          'results': results,
        },
      ],
    });

Map<String, Object?> _result(
  String ruleId,
  String uri, {
  int line = 2,
  String? level,
  String? baseId,
}) => {
  'ruleId': ruleId,
  'level': ?level,
  'message': {'text': 'found $ruleId'},
  'locations': [
    {
      'physicalLocation': {
        'artifactLocation': {'uri': uri, 'uriBaseId': ?baseId},
        'region': {'startLine': line, 'startColumn': 3},
      },
    },
  ],
};

List<Finding> _parse(String text, {List<String>? broken}) => parseSarif(
  text,
  sourceName: 'semgrep',
  projectRoot: _root.path,
  onBroken: (r) => broken?.add(r),
);

void main() {
  setUp(() {
    _root = Directory.systemTemp.createTempSync('loam_sarif_');
    Directory(p.join(_root.path, 'lib')).createSync();
    File(
      p.join(_root.path, 'lib', 'a.dart'),
    ).writeAsStringSync('void main() {\n  print(1);\n  print(2);\n}\n');
  });
  tearDown(() => _root.deleteSync(recursive: true));

  test('maps rule ID, origin, location, message and remedy', () {
    final f = _parse(_sarif([_result('no-print', 'lib/a.dart')])).single;
    expect(f.ruleId, 'semgrep/no-print');
    expect(f.origin, const FindingOrigin.source('semgrep'));
    expect(f.origin.name, 'semgrep');
    expect(f.filePath, 'lib/a.dart');
    expect((f.line, f.column), (2, 3));
    expect(f.message, 'found no-print');
    expect(f.remedy, 'Use a logger.');
  });

  test('severity: result level, else rule default, else warning', () {
    final f = _parse(
      _sarif([
        _result('no-print', 'lib/a.dart'),
        _result('other', 'lib/a.dart', line: 3),
        _result('other', 'lib/a.dart', line: 1, level: 'note'),
      ]),
    );
    expect(f.map((e) => e.severity), [
      Severity.error,
      Severity.warning,
      Severity.info,
    ]);
  });

  test('file URIs and uriBaseIds resolve; results outside the root drop', () {
    final absolute = Uri.file(p.join(_root.path, 'lib', 'a.dart')).toString();
    final f = _parse(
      _sarif(
        [
          _result('a', absolute),
          _result('b', 'a.dart', baseId: 'SRC'),
          _result('c', '../elsewhere.dart'),
        ],
        bases: {
          'SRC': {'uri': Uri.directory(p.join(_root.path, 'lib')).toString()},
        },
      ),
    );
    expect(f.map((e) => '${e.ruleId} ${e.filePath}'), [
      'semgrep/a lib/a.dart',
      'semgrep/b lib/a.dart',
    ]);
  });

  test('the fingerprint ignores the line number', () {
    final before = _parse(_sarif([_result('no-print', 'lib/a.dart')]));
    File(
      p.join(_root.path, 'lib', 'a.dart'),
    ).writeAsStringSync('\n\nvoid main() {\n  print(1);\n  print(2);\n}\n');
    final after = _parse(_sarif([_result('no-print', 'lib/a.dart', line: 4)]));
    expect(after.single.fingerprint, before.single.fingerprint);
  });

  test('broken input reports why and yields nothing', () {
    final broken = <String>[];
    expect(_parse('not json', broken: broken), isEmpty);
    expect(_parse('{"version":"2.1.0"}', broken: broken), isEmpty);
    expect(broken, hasLength(2));
  });
}
