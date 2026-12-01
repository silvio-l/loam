import '../model/finding.dart';
import '../model/pubspec_dependencies.dart';
import 'pubspec_dependency_rule.dart';

/// Flags dependencies fetched over plaintext `http://`.
///
/// Rule ID: `dependency-insecure-source`
///
/// Applies to `hosted:` URLs and `git:` URLs in all dependency sections.
/// Loopback hosts (`localhost`, `127.0.0.1`, `[::1]`) are exempt: they never
/// leave the machine.
class DependencyInsecureSourceRule extends PubspecDependencyRule {
  /// The stable rule ID.
  static const String ruleIdStatic = 'dependency-insecure-source';

  /// Creates the rule rooted at [projectRoot].
  const DependencyInsecureSourceRule({required super.projectRoot});

  @override
  String get ruleId => ruleIdStatic;

  /// Whether [url] is a non-loopback `http://` URL.
  static bool isInsecureUrl(String? url) {
    if (url == null) return false;
    final uri = Uri.tryParse(url.trim());
    if (uri == null || uri.scheme.toLowerCase() != 'http') return false;
    final host = uri.host.toLowerCase();
    return !(host == 'localhost' || host == '127.0.0.1' || host == '::1');
  }

  @override
  DependencyIssue? check(PubspecDependency dep, Set<String> workspaceMembers) {
    final url = switch (dep.kind) {
      DependencySourceKind.hosted => dep.hostedUrl,
      DependencySourceKind.git => dep.gitUrl,
      _ => null,
    };
    if (!isInsecureUrl(url)) return null;
    return DependencyIssue(
      kind: 'http-source',
      severity: Severity.error,
      message:
          '`${dep.name}` in `${dep.section.yamlKey}` is fetched over '
          'plaintext `http://` — the download can be tampered with in transit.',
      remedy: 'Use an `https://` URL for the ${dep.kind.name} source.',
    );
  }
}
