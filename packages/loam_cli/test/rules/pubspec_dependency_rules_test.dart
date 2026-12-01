@TestOn('vm')
library;

import 'dart:io';

import 'package:loam/src/loader/project_loader.dart';
import 'package:loam/src/model/finding.dart';
import 'package:loam/src/model/pubspec_dependencies.dart';
import 'package:loam/src/rules/dependency_git_unpinned_rule.dart';
import 'package:loam/src/rules/dependency_insecure_source_rule.dart';
import 'package:loam/src/rules/dependency_no_constraint_rule.dart';
import 'package:loam/src/rules/dependency_overrides_in_published_rule.dart';
import 'package:loam/src/rules/pubspec_dependency_rule.dart';
import 'package:loam/src/rules/rule.dart';
import 'package:loam/src/rules/rule_profile.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

const _empty = ProjectLoadResult(resolved: [], errors: []);

String _fixture(String name) => p.normalize(
  p.join(
    Directory.current.path,
    'test',
    'fixtures',
    'pubspec_dependency_fixture',
    name,
  ),
);

List<Finding> _run(PubspecDependencyRule Function(String) make, String name) =>
    make(_fixture(name)).run(_empty);

Set<String> _names(List<Finding> findings) => {
  for (final f in findings) f.fingerprint,
};

String _pkg(Finding f) => f.message.split('`')[1];

void main() {
  group('pubspec model', () {
    test('reads all dependency forms with positions', () {
      final model = parsePubspec(
        File(p.join(_fixture('flagged'), 'pubspec.yaml')).readAsStringSync(),
      )!;
      final byName = {for (final d in model.dependencies) d.name: d};
      expect(byName['empty_dep']!.version, isNull);
      expect(byName['any_dep']!.version, 'any');
      expect(byName['empty_dep']!.line, 5);
      expect(byName['empty_dep']!.column, 3);
      expect(byName['branch_git']!.gitRef, 'main');
      expect(byName['http_hosted']!.hostedUrl, 'http://pub.example.com');
      expect(byName['dev_any']!.section, DependencySection.devDependencies);
      expect(byName['override_git']!.kind, DependencySourceKind.git);
    });

    test('broken YAML yields null, not an exception', () {
      expect(parsePubspec('foo: [unclosed'), isNull);
      expect(parsePubspec('- just\n- a list'), isNull);
    });
  });

  group('dependency-no-constraint', () {
    DependencyNoConstraintRule make(String r) =>
        DependencyNoConstraintRule(projectRoot: r);

    test('flags empty, any and hosted without version', () {
      final f = _run(make, 'flagged');
      expect(f.map(_pkg).toSet(), {
        'empty_dep',
        'any_dep',
        'map_any',
        'hosted_no_version',
        'dev_any',
      });
      expect(f.first.filePath, 'pubspec.yaml');
      expect(f.first.line, 5);
      expect(f.first.column, 3);
    });

    test('stays silent for sdk/path/git/overrides/pinned/https', () {
      expect(_run(make, 'clean'), isEmpty);
    });

    test('workspace sibling with resolution: workspace is exempt', () {
      expect(_run(make, 'workspace'), isEmpty);
      expect(_run(make, p.join('workspace', 'packages', 'app')), isEmpty);
    });

    test('broken YAML: no finding, no crash', () {
      expect(_run(make, 'broken'), isEmpty);
    });

    test('is deterministic and the fingerprint ignores position', () {
      expect(_names(_run(make, 'flagged')), _names(_run(make, 'flagged')));
      final tmp = Directory.systemTemp.createTempSync('loam_pd_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      File(p.join(tmp.path, 'pubspec.yaml')).writeAsStringSync(
        'name: x\n\n\n\n\n\n\n# shifted\ndependencies:\n  any_dep:   any\n',
      );
      final shifted = make(tmp.path).run(_empty).single;
      final original = _run(
        make,
        'flagged',
      ).firstWhere((f) => _pkg(f) == 'any_dep');
      expect(shifted.line, isNot(original.line));
      // Different path -> different fingerprint only through the path; the
      // anchor itself is section:package:kind.
      expect(shifted.fingerprint, original.fingerprint);
    });
  });

  group('dependency-git-unpinned', () {
    DependencyGitUnpinnedRule make(String r) =>
        DependencyGitUnpinnedRule(projectRoot: r);

    test('flags missing ref and branch names, in every section', () {
      expect(_run(make, 'flagged').map(_pkg).toSet(), {
        'floating_git',
        'branch_git',
        'override_git',
      });
    });

    test('accepts SHA and tag-like refs', () {
      expect(_run(make, 'clean'), isEmpty);
      expect(DependencyGitUnpinnedRule.isFixedRef('v1.2.3'), isTrue);
      expect(DependencyGitUnpinnedRule.isFixedRef('abc1234'), isFalse);
      expect(DependencyGitUnpinnedRule.isFixedRef('release'), isFalse);
    });

    test(
      'broken YAML: no finding',
      () => expect(_run(make, 'broken'), isEmpty),
    );
  });

  group('dependency-insecure-source', () {
    DependencyInsecureSourceRule make(String r) =>
        DependencyInsecureSourceRule(projectRoot: r);

    test('flags http hosted and git URLs', () {
      final f = _run(make, 'flagged');
      expect(f.map(_pkg).toSet(), {'http_hosted', 'http_git'});
      expect(f.every((x) => x.severity == Severity.error), isTrue);
    });

    test('https and loopback are fine', () {
      expect(_run(make, 'clean'), isEmpty);
    });

    test(
      'broken YAML: no finding',
      () => expect(_run(make, 'broken'), isEmpty),
    );
  });

  group('dependency-overrides-in-published', () {
    DependencyOverridesInPublishedRule make(String r) =>
        DependencyOverridesInPublishedRule(projectRoot: r);

    test('flags each override of a publishable package with position', () {
      final f = _run(make, 'overrides_published');
      expect(f.map(_pkg), ['foo', 'bar']);
      expect(f.first.filePath, 'pubspec.yaml');
      expect(f.first.line, 7);
      expect(f.first.column, 3);
      expect(f.map((x) => x.fingerprint).toSet(), hasLength(2));
    });

    test('silent for publish_to: none, no override and workspaces', () {
      expect(_run(make, 'overrides_app'), isEmpty);
      expect(_run(make, 'overrides_none'), isEmpty);
      expect(_run(make, 'overrides_ws_member'), isEmpty);
      expect(
        _run(make, p.join('overrides_ws_member', 'packages', 'm')),
        isEmpty,
      );
      expect(_run(make, 'broken'), isEmpty);
    });
  });

  test('all pubspec rules are strict and registered', () {
    for (final id in [
      'dependency-overrides-in-published',
      'dependency-no-constraint',
      'dependency-git-unpinned',
      'dependency-insecure-source',
    ]) {
      expect(kRuleProfiles[id], RuleProfile.strict);
    }
    expect(
      DependencyNoConstraintRule(projectRoot: '.'),
      isA<ResolutionFreeRule>(),
    );
  });
}
