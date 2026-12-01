import '../model/finding.dart';
import '../model/pubspec_dependencies.dart';
import 'pubspec_dependency_rule.dart';

/// Flags hosted dependencies that accept every version.
///
/// Rule ID: `dependency-no-constraint`
///
/// Reported: `foo:` (empty), `foo: any`, `foo: {version: any}` and a `hosted:`
/// map without `version` in `dependencies` and `dev_dependencies`.
///
/// Not reported: `sdk:`, `path:` and `git:` dependencies (git has its own
/// rule), anything in `dependency_overrides`, and sibling packages of a
/// `resolution: workspace` monorepo (the workspace pins them).
class DependencyNoConstraintRule extends PubspecDependencyRule {
  /// The stable rule ID.
  static const String ruleIdStatic = 'dependency-no-constraint';

  /// Creates the rule rooted at [projectRoot].
  const DependencyNoConstraintRule({required super.projectRoot});

  @override
  String get ruleId => ruleIdStatic;

  @override
  DependencyIssue? check(PubspecDependency dep, Set<String> workspaceMembers) {
    if (dep.kind != DependencySourceKind.hosted) return null;
    if (dep.section == DependencySection.dependencyOverrides) return null;
    if (workspaceMembers.contains(dep.name)) return null;
    final v = dep.version;
    if (v != null && v != 'any') return null;
    return DependencyIssue(
      kind: 'no-constraint',
      severity: Severity.warning,
      message:
          '`${dep.name}` in `${dep.section.yamlKey}` has '
          '${v == null ? 'no version constraint' : 'the constraint `any`'} — '
          'every release, including a compromised one, is accepted.',
      remedy:
          'Pin a caret range (e.g. `^1.2.3`) for `${dep.name}` and commit '
          '`pubspec.lock` for applications.',
    );
  }
}
