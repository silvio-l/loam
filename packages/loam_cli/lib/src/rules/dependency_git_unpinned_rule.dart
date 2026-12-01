import '../model/finding.dart';
import '../model/pubspec_dependencies.dart';
import 'pubspec_dependency_rule.dart';

/// Flags `git:` dependencies that do not point at an immutable ref.
///
/// Rule ID: `dependency-git-unpinned`
///
/// A ref is fixed when it is a 40-character commit SHA or a tag-like version
/// (`v1.2.3`, `1.2.3`). A missing ref (default branch) or a branch name such
/// as `main` moves under the project and is reported. Applies to all three
/// dependency sections.
class DependencyGitUnpinnedRule extends PubspecDependencyRule {
  /// The stable rule ID.
  static const String ruleIdStatic = 'dependency-git-unpinned';

  /// Creates the rule rooted at [projectRoot].
  const DependencyGitUnpinnedRule({required super.projectRoot});

  static final RegExp _sha = RegExp(r'^[0-9a-fA-F]{40}$');
  static final RegExp _tag = RegExp(
    r'^v?\d+(\.\d+){0,3}([-+][0-9A-Za-z.\-+]+)?$',
  );

  /// Whether [ref] names an immutable commit or version tag.
  static bool isFixedRef(String? ref) =>
      ref != null && (_sha.hasMatch(ref) || _tag.hasMatch(ref));

  @override
  String get ruleId => ruleIdStatic;

  @override
  DependencyIssue? check(PubspecDependency dep, Set<String> workspaceMembers) {
    if (dep.kind != DependencySourceKind.git) return null;
    if (isFixedRef(dep.gitRef)) return null;
    final ref = dep.gitRef;
    return DependencyIssue(
      kind: 'unpinned-ref',
      severity: Severity.warning,
      message:
          'git dependency `${dep.name}` in `${dep.section.yamlKey}` '
          '${ref == null ? 'has no `ref`' : 'uses the movable ref `$ref`'} — '
          'the resolved code changes whenever the branch moves.',
      remedy:
          'Set `ref:` to a full 40-character commit SHA or a version tag '
          '(e.g. `v1.2.3`).',
    );
  }
}
