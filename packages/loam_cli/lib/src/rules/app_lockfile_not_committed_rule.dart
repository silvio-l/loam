import 'dart:io';

import 'package:path/path.dart' as p;

import '../loader/project_loader.dart';
import '../model/finding.dart';
import '../model/fingerprint.dart';
import '../model/pubspec_dependencies.dart';
import 'rule.dart';

/// Flags an app whose `pubspec.lock` is missing or not under version control.
///
/// Rule ID: `app-lockfile-not-committed`
///
/// An app (`publish_to: none`) is the end of the dependency chain: without a
/// committed `pubspec.lock` every checkout and CI run may resolve different
/// versions, so a build is not reproducible and a compromised new release is
/// pulled in silently. Libraries (publishable packages) are exempt — pub
/// recommends not committing their lockfile.
///
/// Two kinds, one finding on `pubspec.yaml`:
/// - `missing`: no `pubspec.lock` next to the pubspec;
/// - `not-committed`: the file exists but git does not track it (untracked or
///   ignored through `.gitignore`). Decided offline by the local `git`
///   binary; outside a git work tree, or when `git` is unavailable, only the
///   `missing` case is reported.
///
/// Workspace members (`resolution: workspace`) are never checked — their
/// lockfile lives at the workspace root, which is checked as a normal app.
class AppLockfileNotCommittedRule implements ResolutionFreeRule {
  /// The stable rule ID.
  static const String ruleIdStatic = 'app-lockfile-not-committed';

  /// Creates the rule rooted at [projectRoot].
  const AppLockfileNotCommittedRule({required this.projectRoot});

  /// Absolute path of the project being analysed.
  final String projectRoot;

  @override
  String get ruleId => ruleIdStatic;

  @override
  RuleCategory get category => RuleCategory.slop;

  @override
  List<Finding> run(ProjectLoadResult result) {
    try {
      final model = _readModel(p.join(projectRoot, 'pubspec.yaml'));
      if (model == null ||
          model.publishTo != 'none' ||
          model.usesWorkspaceResolution) {
        return const [];
      }
      final kind = _problem();
      if (kind == null) return const [];
      final missing = kind == 'missing';
      return [
        Finding(
          ruleId: ruleId,
          severity: Severity.warning,
          filePath: 'pubspec.yaml',
          line: 1,
          column: 1,
          message: missing
              ? 'This app (`publish_to: none`) has no `pubspec.lock` — '
                    'builds are not reproducible.'
              : '`pubspec.lock` of this app (`publish_to: none`) is not under '
                    'version control (untracked or ignored by `.gitignore`).',
          kind: kind,
          remedy: missing
              ? 'Run `dart pub get` and commit the generated `pubspec.lock`.'
              : 'Remove `pubspec.lock` from `.gitignore` and commit it '
                    '(`git add pubspec.lock`).',
          fingerprint: computeFingerprint(
            ruleId: ruleId,
            relativePath: 'pubspec.yaml',
            semanticAnchor: kind,
          ),
        ),
      ];
    } catch (_) {
      return const [];
    }
  }

  /// `missing`, `not-committed`, or `null` when the lockfile is fine or
  /// cannot be judged (no git work tree, no git binary).
  String? _problem() {
    if (!File(p.join(projectRoot, 'pubspec.lock')).existsSync()) {
      return 'missing';
    }
    final ProcessResult tracked;
    try {
      tracked = Process.runSync('git', [
        '-C',
        projectRoot,
        'ls-files',
        '--error-unmatch',
        '--',
        'pubspec.lock',
      ]);
    } on ProcessException {
      return null;
    }
    if (tracked.exitCode == 0) return null;
    // Exit 1 is "not tracked" inside a work tree; outside one git exits 128.
    final inside = Process.runSync('git', [
      '-C',
      projectRoot,
      'rev-parse',
      '--is-inside-work-tree',
    ]);
    return inside.exitCode == 0 ? 'not-committed' : null;
  }
}

PubspecModel? _readModel(String path) {
  try {
    final file = File(path);
    if (!file.existsSync()) return null;
    return parsePubspec(file.readAsStringSync());
  } catch (_) {
    return null;
  }
}
