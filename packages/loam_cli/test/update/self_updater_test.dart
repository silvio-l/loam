import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:loam/src/update/integrity.dart';
import 'package:loam/src/update/pub_checksums.dart';
import 'package:loam/src/update/self_updater.dart';
import 'package:pub_semver/pub_semver.dart';
import 'package:test/test.dart';

/// Serves fixed bytes per URL path suffix and records the requests.
class _FakeDownloads {
  _FakeDownloads(this.files);

  final Map<String, List<int>?> files;
  final requested = <Uri>[];

  Future<List<int>?> call(Uri uri, {required int maxBytes}) async {
    requested.add(uri);
    for (final entry in files.entries) {
      if (uri.path.endsWith('/${entry.key}')) return entry.value;
    }
    return null;
  }
}

/// A gzip-compressed ustar archive with one regular file per entry, laid out
/// like the package archives pub.dev serves.
List<int> _tarGz(Map<String, List<int>> files) {
  final out = <int>[];
  for (final MapEntry(key: name, value: data) in files.entries) {
    final header = List<int>.filled(512, 0);
    void put(int at, String text) => header.setAll(at, latin1.encode(text));
    put(0, name);
    put(100, '0000644');
    put(108, '0000000');
    put(116, '0000000');
    put(124, data.length.toRadixString(8).padLeft(11, '0'));
    put(136, '00000000000');
    header[156] = 0x30;
    put(257, 'ustar');
    put(263, '00');
    header.fillRange(148, 156, 0x20);
    final sum = header.fold<int>(0, (a, b) => a + b);
    put(148, '${sum.toRadixString(8).padLeft(6, '0')}\u0000 ');
    out
      ..addAll(header)
      ..addAll(data)
      ..addAll(List<int>.filled((512 - data.length % 512) % 512, 0));
  }
  out.addAll(List<int>.filled(1024, 0));
  return gzip.encode(out);
}

void main() {
  final target = Version.parse('0.1.16');
  const asset = 'loam-macos-arm64.tar.gz';
  final archive = utf8.encode('fake archive bytes');
  final digest = sha256.convert(archive).toString();

  group('integrity helpers', () {
    test('parseSha256File accepts bare and sha256sum style, rejects junk', () {
      expect(parseSha256File('$digest\n'), digest);
      expect(parseSha256File('${digest.toUpperCase()}  $asset'), digest);
      expect(parseSha256File('not-a-digest'), isNull);
      expect(parseSha256File(''), isNull);
    });

    test('sha256Matches detects any change', () {
      expect(sha256Matches(archive, digest), isTrue);
      expect(sha256Matches([...archive, 0], digest), isFalse);
      expect(sha256Matches(archive, 'abc'), isFalse);
    });

    test('release assets exist only for the published platforms', () {
      expect(binaryAssetName(Abi.macosArm64), 'loam-macos-arm64.tar.gz');
      expect(binaryAssetName(Abi.linuxX64), 'loam-linux-x86_64.tar.gz');
      expect(binaryAssetName(Abi.macosX64), isNull);
      expect(binaryAssetName(Abi.windowsX64), isNull);
    });

    test('download URLs are HTTPS and name the exact version', () {
      final uri = releaseAssetUri(target, asset);
      expect(uri.scheme, 'https');
      expect(uri.path, endsWith('/releases/download/v0.1.16/$asset'));
    });

    test('parseVersionOutput reads line 1 of `loam --version`', () {
      expect(
        parseVersionOutput('loam 0.1.16\ninstall: binary · /x'),
        Version.parse('0.1.16'),
      );
      expect(parseVersionOutput('something else'), isNull);
    });

    test('httpsDownload refuses plain HTTP without any request', () async {
      expect(
        await httpsDownload(Uri.http('example.com', '/x'), maxBytes: 10),
        isNull,
      );
    });
  });

  group('pub.dev checksum channel', () {
    test('reads archive_url and archive_sha256, HTTPS only', () {
      final ok = parsePubVersionArchive(
        jsonEncode({
          'archive_url': 'https://pub.dev/api/archives/loam-0.1.16.tar.gz',
          'archive_sha256': digest,
        }),
      );
      expect(ok?.url.path, '/api/archives/loam-0.1.16.tar.gz');
      expect(ok?.sha256, digest);
      expect(
        parsePubVersionArchive(
          jsonEncode({'archive_url': 'http://x/a', 'archive_sha256': digest}),
        ),
        isNull,
      );
      expect(parsePubVersionArchive('{"archive_url": 1}'), isNull);
      expect(parsePubVersionArchive('<html>'), isNull);
    });

    test('finds a file in a package archive, ignores the rest', () {
      final package = _tarGz({
        'lib/a.dart': utf8.encode('x' * 700),
        './$kReleaseChecksumsFile': utf8.encode('{}'),
      });
      expect(readTarGzEntry(package, kReleaseChecksumsFile), utf8.encode('{}'));
      expect(readTarGzEntry(package, 'missing'), isNull);
      expect(readTarGzEntry(utf8.encode('not gzip'), 'x'), isNull);
    });

    test('checksums count only for the exact version and asset', () {
      final json = jsonEncode({
        'version': '0.1.16',
        'sha256': {asset: digest},
      });
      expect(parseReleaseChecksums(json, target, asset), digest);
      expect(
        parseReleaseChecksums(json, Version.parse('0.1.17'), asset),
        isNull,
      );
      expect(parseReleaseChecksums(json, target, 'other.tar.gz'), isNull);
      expect(parseReleaseChecksums('[]', target, asset), isNull);
    });
  });

  group('BinaryInstaller fails closed', () {
    const pubArchive = 'loam-0.1.16.tar.gz';

    /// What pub.dev serves for 0.1.16: the version JSON and the package
    /// archive whose release_checksums.json pins [pinned] for [asset].
    Map<String, List<int>?> pubDev(String pinned, {String version = '0.1.16'}) {
      final package = _tarGz({
        'pubspec.yaml': utf8.encode('name: loam'),
        kReleaseChecksumsFile: utf8.encode(
          jsonEncode({
            'version': version,
            'sha256': {asset: pinned},
          }),
        ),
      });
      return {
        '0.1.16': utf8.encode(
          jsonEncode({
            'archive_url': 'https://pub.dev/api/archives/$pubArchive',
            'archive_sha256': sha256.convert(package).toString(),
          }),
        ),
        pubArchive: package,
      };
    }

    Future<(String?, List<List<int>>)> install(
      Map<String, List<int>?> files,
    ) async {
      final swapped = <List<int>>[];
      final installer = BinaryInstaller(
        asset: asset,
        download: _FakeDownloads(files).call,
        swap: (bytes, version) async {
          swapped.add(bytes);
          return null;
        },
      );
      return (await installer.install(target), swapped);
    }

    test('both channels match → archive is swapped in', () async {
      final (reason, swapped) = await install({
        ...pubDev(digest),
        '$asset.sha256': utf8.encode('$digest\n'),
        asset: archive,
      });
      expect(reason, isNull);
      expect(swapped, [archive]);
    });

    // The threat this guards against: someone who can replace the GitHub
    // release assets uploads a forged archive together with a matching
    // .sha256. pub.dev still pins the real digest, so nothing is swapped.
    test('archive + .sha256 replaced on GitHub only → refused', () async {
      final forged = utf8.encode('forged archive');
      final forgedDigest = sha256.convert(forged).toString();
      final (reason, swapped) = await install({
        ...pubDev(digest),
        '$asset.sha256': utf8.encode('$forgedDigest\n'),
        asset: forged,
      });
      expect(reason, contains('differs from pub.dev'));
      expect(swapped, isEmpty);
    });

    test('pub.dev checksum missing, stale or unverifiable → refused', () async {
      final github = {'$asset.sha256': utf8.encode(digest), asset: archive};

      final noPubDev = await install(github);
      expect(noPubDev.$1, contains('pub.dev'));
      expect(noPubDev.$2, isEmpty);

      final stale = await install({
        ...pubDev(digest, version: '0.1.15'),
        ...github,
      });
      expect(stale.$1, contains('pub.dev'));
      expect(stale.$2, isEmpty);

      final tamperedPackage = pubDev(digest)
        ..[pubArchive] = _tarGz({
          kReleaseChecksumsFile: utf8.encode(
            jsonEncode({
              'version': '0.1.16',
              'sha256': {asset: digest},
            }),
          ),
        });
      final unverified = await install({...tamperedPackage, ...github});
      expect(unverified.$1, contains('pub.dev'));
      expect(unverified.$2, isEmpty);
    });

    test('checksum mismatch → nothing is swapped', () async {
      final (reason, swapped) = await install({
        ...pubDev(digest),
        '$asset.sha256': utf8.encode('$digest\n'),
        asset: [...archive, 0],
      });
      expect(reason, contains('checksum mismatch'));
      expect(swapped, isEmpty);
    });

    test('missing or malformed checksum file → nothing is swapped', () async {
      final missing = await install({...pubDev(digest), asset: archive});
      expect(missing.$1, contains('no checksum'));
      expect(missing.$2, isEmpty);

      final malformed = await install({
        ...pubDev(digest),
        '$asset.sha256': utf8.encode('<html>not found</html>'),
        asset: archive,
      });
      expect(malformed.$1, contains('malformed checksum'));
      expect(malformed.$2, isEmpty);
    });

    test('failed archive download → nothing is swapped', () async {
      final (reason, swapped) = await install({
        ...pubDev(digest),
        '$asset.sha256': utf8.encode(digest),
      });
      expect(reason, contains('download'));
      expect(swapped, isEmpty);
    });
  });

  group('PubGlobalInstaller', () {
    test(
      'activates exactly the checked version with the running SDK',
      () async {
        final calls = <List<String>>[];
        final installer = PubGlobalInstaller(
          dartExecutable: '/sdk/bin/dart',
          runProcess: (exe, args) async {
            calls.add([exe, ...args]);
            return ProcessResult(0, 0, '', '');
          },
        );
        expect(await installer.install(target), isNull);
        expect(calls.single, [
          '/sdk/bin/dart',
          'pub',
          'global',
          'activate',
          'loam',
          '0.1.16',
        ]);
      },
    );

    test('non-zero exit → failure reason', () async {
      final installer = PubGlobalInstaller(
        dartExecutable: 'dart',
        runProcess: (exe, args) async => ProcessResult(0, 69, '', ''),
      );
      expect(await installer.install(target), contains('exit 69'));
    });
  });
}
