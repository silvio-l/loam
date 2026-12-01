@TestOn('vm')
library;

import 'dart:io';

import 'package:loam/src/loader/project_loader.dart';
import 'package:loam/src/rules/app_lockfile_not_committed_rule.dart';
import 'package:loam/src/rules/rule_profile.dart';
import 'package:loam/src/runner/analysis_runner.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

const _empty = ProjectLoadResult(resolved: [], errors: []);

const _app = 'name: app\npublish_to: none\nenvironment:\n  sdk: ^3.0.0\n';
const _lib = 'name: lib\nenvironment:\n  sdk: ^3.0.0\n';
const _member = 'name: m\nresolution: workspace\nenvironment:\n  sdk: ^3.6.0\n';

void _git(String dir, List<String> args) {
  final r = Process.runSync('git', ['-C', dir, ...args]);
  if (r.exitCode != 0) fail('git ${args.join(' ')} failed: ${r.stderr}');
}

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('loam_lock_'));
  tearDown(() => tmp.deleteSync(recursive: true));

  /// Writes [files] under [tmp]; `git` initialises a repo and, for entries in
  /// [commit], stages and commits them.
  String project(
    Map<String, String> files, {
    bool git = false,
    List<String> commit = const [],
  }) {
    for (final e in files.entries) {
      final f = File(p.join(tmp.path, e.key))..createSync(recursive: true);
      f.writeAsStringSync(e.value);
    }
    if (git) {
      _git(tmp.path, ['init', '-q']);
      if (commit.isNotEmpty) {
        _git(tmp.path, ['add', '-f', '--', ...commit]);
        _git(tmp.path, [
          '-c',
          'user.name=t',
          '-c',
          'user.email=t@t',
          '-c',
          'commit.gpgsign=false',
          'commit',
          '-q',
          '-m',
          'x',
        ]);
      }
    }
    return tmp.path;
  }

  List<String> kinds(String root) => [
    for (final f in AppLockfileNotCommittedRule(projectRoot: root).run(_empty))
      f.kind!,
  ];

  test('app without pubspec.lock: missing, one finding on pubspec.yaml', () {
    final root = project({'pubspec.yaml': _app});
    final f = AppLockfileNotCommittedRule(projectRoot: root).run(_empty);
    expect(f, hasLength(1));
    expect(f.single.kind, 'missing');
    expect(f.single.filePath, 'pubspec.yaml');
    expect(f.single.fingerprint, isNotEmpty);
  });

  test('app with untracked or ignored lockfile: not-committed', () {
    final root = project({
      'pubspec.yaml': _app,
      'pubspec.lock': '# lock\n',
    }, git: true);
    expect(kinds(root), ['not-committed']);
    File(p.join(root, '.gitignore')).writeAsStringSync('pubspec.lock\n');
    expect(kinds(root), ['not-committed']);
  });

  test('app with committed lockfile is silent', () {
    final root = project(
      {'pubspec.yaml': _app, 'pubspec.lock': '# lock\n'},
      git: true,
      commit: ['pubspec.yaml', 'pubspec.lock'],
    );
    expect(kinds(root), isEmpty);
  });

  test('no git repo: existing lockfile is silent, missing still reported', () {
    expect(
      kinds(project({'pubspec.yaml': _app, 'pubspec.lock': '# lock\n'})),
      isEmpty,
    );
    File(p.join(tmp.path, 'pubspec.lock')).deleteSync();
    expect(kinds(tmp.path), ['missing']);
  });

  test('publishable package, workspace member, broken pubspec: silent', () {
    expect(kinds(project({'pubspec.yaml': _lib})), isEmpty);
    expect(kinds(project({'pubspec.yaml': _member})), isEmpty);
    expect(kinds(project({'pubspec.yaml': 'foo: [unclosed'})), isEmpty);
    expect(kinds(p.join(tmp.path, 'does_not_exist')), isEmpty);
  });

  test('workspace root app is checked, its member is not', () {
    final root = project({
      'pubspec.yaml':
          '$_app'
          'workspace:\n  - packages/m\n',
      'packages/m/pubspec.yaml': _member,
    }, git: true);
    expect(kinds(root), ['missing']);
    expect(kinds(p.join(root, 'packages', 'm')), isEmpty);
  });

  test('strict profile and registered', () {
    expect(kRuleProfiles['app-lockfile-not-committed'], RuleProfile.strict);
    expect(
      AnalysisRunner.fullRegistryIds,
      contains('app-lockfile-not-committed'),
    );
  });
}
