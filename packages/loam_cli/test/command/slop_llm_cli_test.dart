@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../support/cli_runner.dart';

void main() {
  final fixture = p.join(
    Directory.current.path,
    'test',
    'fixtures',
    'llm_slop_fixture',
  );
  late Directory work;

  setUp(() {
    work = Directory.systemTemp.createTempSync('loam_slop_llm_');
    for (final name in ['pubspec.yaml', 'analysis_options.yaml']) {
      File(p.join(fixture, name)).copySync(p.join(work.path, name));
    }
    // An app without a lockfile would add an `app-lockfile-not-committed` finding.
    File(p.join(work.path, 'pubspec.lock')).writeAsStringSync('# lock\n');
    for (final f in Directory(
      p.join(fixture, 'lib'),
    ).listSync().whereType<File>()) {
      File(p.join(work.path, 'lib', p.basename(f.path)))
        ..parent.createSync(recursive: true)
        ..writeAsBytesSync(f.readAsBytesSync());
    }
  });
  tearDown(() => work.deleteSync(recursive: true));

  Future<CliResult> slop(List<String> extra, {String format = 'json'}) =>
      runCli(['--format', format, 'slop', work.path, ...extra]);

  File requestsFile() => File(p.join(work.path, '.loam', 'llm-requests.json'));
  File verdictsFile() => File(p.join(work.path, '.loam', 'verdicts.json'));

  Map<String, Object?> openRequests() =>
      (jsonDecode(requestsFile().readAsStringSync()) as Map<String, Object?>);

  File writeAnswers(Object body) =>
      File(p.join(work.path, 'answers.json'))
        ..writeAsStringSync(jsonEncode(body));

  test('without --llm: offline, no files, no llm block', () async {
    final r = await slop([]);
    expect(r.exitCode, 0, reason: r.stderr);
    expect(r.stderr, isEmpty);
    expect(Directory(p.join(work.path, '.loam')).existsSync(), isFalse);
    expect(jsonDecode(r.stdout), isNot(contains('llm')));
    expect(r.stdout, isNot(contains('llm-slop')));
  });

  test(
    '--llm writes open requests and counts them in the JSON report',
    () async {
      final r = await slop(['--llm']);
      expect(r.exitCode, 0, reason: r.stderr);
      final report = jsonDecode(r.stdout) as Map<String, Object?>;
      final requests = openRequests()['requests']! as List;
      expect(requests, isNotEmpty);
      expect(report['llm'], {
        'openRequests': requests.length,
        'requestsFile': '.loam/llm-requests.json',
      });
      expect(r.stderr, contains('--answers'));
      expect(verdictsFile().existsSync(), isFalse);
    },
  );

  test('requests -> answers -> second run: 0 open, stable findings', () async {
    await slop(['--llm']);
    final keys = [
      for (final r in openRequests()['requests']! as List)
        (r as Map)['key'] as String,
    ];
    final answers = writeAnswers({
      'verdicts': {
        for (final k in keys) k: {'score': 0.9, 'label': 'slop'},
      },
    });

    final applied = await slop(['--llm', '--answers', answers.path]);
    expect(applied.exitCode, 1, reason: applied.stderr);
    expect(verdictsFile().existsSync(), isTrue);
    expect(requestsFile().existsSync(), isFalse);
    final first = jsonDecode(applied.stdout) as Map<String, Object?>;
    expect((first['llm']! as Map)['openRequests'], 0);
    expect(first['findings'], isNotEmpty);

    final second = await slop(['--llm']);
    expect(second.exitCode, 1);
    expect(second.stdout, applied.stdout);
    expect(second.stderr, isEmpty);
  });

  test('invalid answers are rejected with 64 and store nothing', () async {
    await slop(['--llm']);
    final key =
        ((openRequests()['requests']! as List).first as Map)['key'] as String;

    for (final body in <Object>[
      {
        'verdicts': {
          'deadbeef@prompt@1': {'score': 0.9, 'label': 'slop'},
        },
      },
      {
        'verdicts': {
          key: {'score': 1.5, 'label': 'slop'},
        },
      },
      {
        'verdicts': {
          key: {'score': 0.5, 'label': 'maybe'},
        },
      },
      {'nope': 1},
    ]) {
      final r = await slop(['--llm', '--answers', writeAnswers(body).path]);
      expect(r.exitCode, 64, reason: '$body');
      expect(r.stderr, contains('rejected'));
    }
    expect(verdictsFile().existsSync(), isFalse);
    expect(requestsFile().existsSync(), isTrue);
  });

  test('--answers without --llm is a usage error', () async {
    final r = await slop(['--answers', writeAnswers({}).path]);
    expect(r.exitCode, 64);
    expect(r.stderr, contains('--llm'));
  });
  group('--llm-command', () {
    final fake = p.join(fixture, '..', 'llm_command', 'fake_llm.dart');
    late File log;
    setUp(() => log = File(p.join(work.path, 'calls.log')));

    String command(String mode) =>
        'dart "${p.normalize(fake)}" $mode "${log.path}"';

    test(
      'answers each open request, stores verdicts, no request file',
      () async {
        final r = await slop(['--llm', '--llm-command', command('ok')]);
        expect(r.exitCode, 1, reason: r.stderr);
        expect(log.readAsLinesSync(), isNotEmpty);
        expect(verdictsFile().existsSync(), isTrue);
        expect(requestsFile().existsSync(), isFalse);
        final report = jsonDecode(r.stdout) as Map<String, Object?>;
        expect((report['llm']! as Map)['openRequests'], 0);
        expect(report['findings'], isNotEmpty);
      },
    );

    test('loam.yaml llm_command works like the option', () async {
      File(
        p.join(work.path, 'loam.yaml'),
      ).writeAsStringSync('llm_command: ${jsonEncode(command('ok'))}\n');
      final r = await slop(['--llm']);
      expect(r.exitCode, 1, reason: r.stderr);
      expect(verdictsFile().existsSync(), isTrue);
    });

    for (final mode in ['fail', 'garbage', 'badscore']) {
      test('$mode: requests stay open, message on stderr', () async {
        final r = await slop(['--llm', '--llm-command', command(mode)]);
        expect(r.exitCode, 0, reason: r.stderr);
        expect(log.readAsLinesSync(), isNotEmpty);
        expect(r.stderr, contains('stays open'));
        expect(verdictsFile().existsSync(), isFalse);
        expect(requestsFile().existsSync(), isTrue);
        final report = jsonDecode(r.stdout) as Map<String, Object?>;
        expect((report['llm']! as Map)['openRequests'], greaterThan(0));
      });
    }

    test('without --llm-command no process is ever started', () async {
      final r = await slop(['--llm']);
      expect(r.exitCode, 0, reason: r.stderr);
      expect(log.existsSync(), isFalse);
    });

    test('--llm-command without --llm is a usage error', () async {
      final r = await slop(['--llm-command', command('ok')]);
      expect(r.exitCode, 64);
      expect(log.existsSync(), isFalse);
    });
  });
}
