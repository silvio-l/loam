@TestOn('vm')
library;

import 'dart:io';

import 'package:loam/src/duplicates/boilerplate_matcher.dart';
import 'package:loam/src/duplicates/duplicate_code_collector.dart';
import 'package:loam/src/duplicates/information_content.dart';
import 'package:loam/src/loader/project_loader.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../support/fixture_packages.dart';
import '../support/shared_store.dart';

final _fixturePath = p.normalize(
  p.join(
    Directory.current.path,
    'test',
    'fixtures',
    'flutter_boilerplate_fixture',
  ),
);

final _pureDartFixturePath = p.normalize(
  p.join(Directory.current.path, 'test', 'fixtures', 'code_duplicates_fixture'),
);

Future<List<DuplicateCluster>> _collect(
  String root,
  BoilerplateMatcher boilerplate,
) async {
  final result = await const ProjectLoader().load(root);
  return const DuplicateCodeCollector().collect(
    result,
    root,
    boilerplate: boilerplate,
  );
}

Set<String> _firstFiles(List<DuplicateCluster> clusters) => {
  for (final c in clusters)
    '${c.locations.first.filePath}:${c.locations.first.startLine}',
};

void main() {
  useSharedAnalyzerStore();

  setUpAll(() => ensureFixtureResolved(_fixturePath));

  group('InformationModel', () {
    const rare = BodyTerm('computeTax', TermKind.domain);
    const common = BodyTerm('Text', TermKind.framework);

    test('a lexeme every body uses carries less than a rare one', () {
      final model = InformationModel.fromCorpus([
        [common, rare],
        [common],
        [common],
      ]);
      expect(model.surprisal('Text'), lessThan(model.surprisal('computeTax')));
    });

    test('a body without framework vocabulary is never filtered', () {
      final model = InformationModel.fromCorpus([
        [rare],
      ]);
      expect(model.domainShare(const [rare]), 1);
      expect(model.domainShare(const []), 1);
    });

    test('Dart SDK type names alone never filter a body', () {
      const string = BodyTerm('String', TermKind.sdkType);
      const duration = BodyTerm('Duration', TermKind.sdkType);
      final model = InformationModel.fromCorpus([
        [string, duration, rare],
        [string, duration],
      ]);
      // Pure Dart code: SDK types without any Flutter vocabulary.
      expect(model.domainShare(const [string, duration, string]), 1);
      // With Flutter vocabulary they weigh like framework vocabulary.
      expect(model.domainShare(const [common, string, duration]), 0);
    });

    test('a body of framework vocabulary only scores 0', () {
      final model = InformationModel.fromCorpus([
        [common, rare],
        [common],
      ]);
      expect(model.domainShare(const [common, common]), 0);
    });
  });

  group('flutter_boilerplate_fixture', () {
    test('widget boilerplate clusters fall below the threshold', () async {
      final all = await _collect(
        _fixturePath,
        const BoilerplateMatcher.disabled(),
      );
      final filtered = await _collect(_fixturePath, const BoilerplateMatcher());

      // Text-style factory, controller set-up, list tile with navigation and
      // radio group: four clusters the plain detector reports.
      final boilerplate = _firstFiles(all).difference(_firstFiles(filtered));
      expect(boilerplate, {
        'lib/profile_screen.dart:6',
        'lib/profile_screen.dart:32',
        'lib/profile_screen.dart:46',
        'lib/profile_screen.dart:61',
      });
    });

    test('real duplicates stay reported with unchanged identity', () async {
      final all = await _collect(
        _fixturePath,
        const BoilerplateMatcher.disabled(),
      );
      final filtered = await _collect(_fixturePath, const BoilerplateMatcher());

      // cartSummary (widget with own logic) and shippingCostCents.
      expect(filtered, hasLength(2));
      for (final cluster in filtered) {
        expect(
          cluster.locations.map((l) => l.filePath),
          containsAll(['lib/cart.dart', 'lib/order_history.dart']),
        );
        // The filter only removes clusters: a kept cluster is the very
        // cluster of the unfiltered scan, so its fingerprint is unchanged.
        expect(all, contains(cluster));
      }
    });

    test('same code yields the same findings', () async {
      final first = await _collect(_fixturePath, const BoilerplateMatcher());
      final second = await _collect(_fixturePath, const BoilerplateMatcher());
      expect(second, equals(first));
    });
  });

  test('pure Dart duplicates are untouched by the filter', () async {
    final all = await _collect(
      _pureDartFixturePath,
      const BoilerplateMatcher.disabled(),
    );
    final filtered = await _collect(
      _pureDartFixturePath,
      const BoilerplateMatcher(),
    );
    // The fixture holds no boilerplate methods and no Flutter vocabulary:
    // every body scores 1, so the filter keeps every cluster.
    expect(filtered, isNotEmpty);
    expect(filtered, equals(all));
  });
}
