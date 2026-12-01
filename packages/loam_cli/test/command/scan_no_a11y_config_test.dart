@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../support/cli_runner.dart';

Set<String> _ruleIds(String stdout) {
  final json = jsonDecode(stdout) as Map<String, dynamic>;
  return {
    for (final f in json['findings'] as List<dynamic>)
      (f as Map<String, dynamic>)['ruleId'] as String,
  };
}

void main() {
  late Directory dir;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('loam_no_a11y_cfg_');
    void write(String rel, String content) {
      final f = File(p.join(dir.path, rel));
      f.parent.createSync(recursive: true);
      f.writeAsStringSync(content);
    }

    write(
      'pubspec.yaml',
      'name: proj\nenvironment:\n  sdk: ">=3.0.0 <4.0.0"\n',
    );
    write('lib/features/home.dart', 'class Home {}\n');
    write(
      'lib/core/leaky.dart',
      "import '../features/home.dart';\n\nHome leak() => Home();\n",
    );
    write(
      '''loam.yaml''',
      '''
layers:
  core: lib/core
  features: lib/features
boundaries:
  - from: core
    deny: [features]
''',
    );
  });

  tearDown(() => dir.deleteSync(recursive: true));

  Future<Set<String>> scan(List<String> extra) async {
    final r = await runCli(['--format', 'json', 'scan', ...extra, dir.path]);
    return _ruleIds(r.stdout);
  }

  test('--no-a11y keeps the layers/boundaries of loam.yaml', () async {
    expect(await scan([]), contains('architecture-boundaries'));
    expect(await scan(['--no-a11y']), contains('architecture-boundaries'));
  });
}
