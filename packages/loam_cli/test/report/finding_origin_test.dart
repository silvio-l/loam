@TestOn('vm')
library;

import 'dart:convert';

import 'package:loam/src/model/finding.dart';
import 'package:loam/src/report/agent_reporter.dart';
import 'package:loam/src/report/html_reporter.dart';
import 'package:loam/src/report/human_reporter.dart';
import 'package:loam/src/report/json_reporter.dart';
import 'package:loam/src/report/markdown_reporter.dart';
import 'package:loam/src/report/reporter.dart';
import 'package:loam/src/report/sarif_reporter.dart';
import 'package:test/test.dart';

Finding _f(String id, {FindingOrigin? origin}) => Finding(
  ruleId: id,
  severity: Severity.warning,
  filePath: '/project/lib/a.dart',
  line: 3,
  message: 'msg $id',
  fingerprint: 'fp-$id',
  origin: origin ?? FindingOrigin.loam,
);

ReportPayload _payload() => ReportPayload(
  findings: [
    _f('loam-rule'),
    _f('ext-rule', origin: FindingOrigin.analyzer),
  ],
  projectRoot: '/project',
  rulesetVersion: 'ruleset@abc12345',
  toolVersion: '0.0.2',
  isTty: false,
);

void main() {
  test('origin defaults to loam', () {
    expect(_f('x').origin, FindingOrigin.loam);
  });

  test('JSON carries origin per finding', () {
    final doc =
        jsonDecode(const JsonReporter().render(_payload()))
            as Map<String, dynamic>;
    final origins = [
      for (final f in doc['findings'] as List) (f as Map)['origin'],
    ];
    expect(origins, ['loam', 'analyzer']);
  });

  test('SARIF carries origin in result properties', () {
    final doc =
        jsonDecode(const SarifReporter().render(_payload()))
            as Map<String, dynamic>;
    final results = (doc['runs'] as List).first['results'] as List;
    expect(
      [for (final r in results) r['properties']['origin']],
      ['loam', 'analyzer'],
    );
    expect(results.first['partialFingerprints'].values.single, 'fp-loam-rule');
  });

  test('human, markdown, agent and html mark analyzer findings only', () {
    final payload = _payload();
    final human = const HumanReporter().render(payload);
    expect(human, contains('ext-rule [analyzer]'));
    expect(human, isNot(contains('loam-rule [')));
    final md = const MarkdownReporter().render(payload);
    expect(md, contains('ext-rule (analyzer)'));
    expect(md, isNot(contains('loam-rule (')));
    final agent = const AgentReporter().render(payload);
    expect(agent, contains('ext-rule [analyzer]'));
    expect(agent, isNot(contains('loam-rule [')));
    final html = const HtmlReporter().render(payload);
    expect(html, contains('origin-tag'));
    expect(html, contains('"origin": "analyzer"'));
  });
}
