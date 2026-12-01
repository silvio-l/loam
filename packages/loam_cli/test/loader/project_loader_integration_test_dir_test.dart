@TestOn('vm')
library;

import 'dart:io';

import 'package:loam/src/loader/project_loader.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../support/fixture_packages.dart';
import '../support/shared_store.dart';

void main() {
  useSharedAnalyzerStore();

  final fixturePath = p.normalize(
    p.join(
      Directory.current.path,
      'test',
      'fixtures',
      'integration_test_fixture',
    ),
  );

  test('loads integration_test/ files next to lib/ and test/', () async {
    await ensureFixtureResolved(fixturePath);
    final result = await ProjectLoader().load(fixturePath);

    final relative = result.resolved
        .map((f) => p.relative(f.path, from: fixturePath))
        .toSet();
    expect(
      relative,
      containsAll([
        p.join('lib', 'counter.dart'),
        p.join('test', 'counter_cases.dart'),
        p.join('integration_test', 'walkthrough_cases.dart'),
      ]),
    );
    expect(result.errors, isEmpty);
    final integration = result.resolved.firstWhere(
      (f) => f.path.contains('integration_test'),
    );
    expect(integration.isUnderLib, isFalse);
  });
}
