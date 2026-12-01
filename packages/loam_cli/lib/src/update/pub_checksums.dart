import 'dart:convert';
import 'dart:io' show gzip;

import 'package:pub_semver/pub_semver.dart';

import 'integrity.dart';

/// The pub.dev package whose published archive carries the release checksums.
const String kPubPackage = 'loam';

/// The file at the package root that lists the SHA-256 of every release
/// archive of that version. tool/release-local.sh `--stage` writes it before
/// the tag; pub.dev freezes it with the published version.
const String kReleaseChecksumsFile = 'release_checksums.json';

/// Upper bound for the pub.dev version JSON.
const int kMaxPubVersionJsonBytes = 1024 * 1024;

/// Upper bound for the pub.dev package archive (a few hundred kilobytes today).
const int kMaxPubArchiveBytes = 20 * 1024 * 1024;

/// The pub.dev API URL that describes [version] of the package.
Uri pubVersionUri(Version version) =>
    Uri.https('pub.dev', '/api/packages/$kPubPackage/versions/$version');

/// The `archive_url` and `archive_sha256` of a pub.dev version JSON, or `null`
/// when either is missing or malformed.
({Uri url, String sha256})? parsePubVersionArchive(String json) {
  try {
    final decoded = jsonDecode(json);
    if (decoded is! Map<String, dynamic>) return null;
    final url = decoded['archive_url'];
    final digest = decoded['archive_sha256'];
    if (url is! String || digest is! String) return null;
    final hex = parseSha256File(digest);
    final uri = Uri.tryParse(url);
    if (hex == null || uri == null || uri.scheme != 'https') return null;
    return (url: uri, sha256: hex);
  } on FormatException {
    return null;
  }
}

/// The content of the regular file [name] in the gzip-compressed tar
/// [archive], or `null` when the archive is unreadable or has no such file.
/// Reads the ustar layout pub writes; a leading `./` is ignored.
List<int>? readTarGzEntry(List<int> archive, String name) {
  final List<int> tar;
  try {
    tar = gzip.decode(archive);
  } on FormatException {
    return null;
  }
  var offset = 0;
  while (offset + 512 <= tar.length) {
    final header = tar.sublist(offset, offset + 512);
    // tar closes with zero blocks; nothing after them is an entry.
    if (header.every((b) => b == 0)) return null;
    final size = _octal(header, 124, 12);
    if (size == null) return null;
    final dataStart = offset + 512;
    if (dataStart + size > tar.length) return null;
    final type = header[156];
    final isFile = type == 0x30 || type == 0; // '0' or NUL
    if (isFile && _entryName(header) == name) {
      return tar.sublist(dataStart, dataStart + size);
    }
    offset = dataStart + (size + 511) ~/ 512 * 512;
  }
  return null;
}

String _cString(List<int> bytes, int start, int length) {
  final field = bytes.sublist(start, start + length);
  final end = field.indexOf(0);
  return latin1.decode(end < 0 ? field : field.sublist(0, end));
}

String _entryName(List<int> header) {
  final name = _cString(header, 0, 100);
  final isUstar = _cString(header, 257, 6).startsWith('ustar');
  final prefix = isUstar ? _cString(header, 345, 155) : '';
  final full = prefix.isEmpty ? name : '$prefix/$name';
  return full.startsWith('./') ? full.substring(2) : full;
}

int? _octal(List<int> bytes, int start, int length) {
  final text = _cString(bytes, start, length).trim();
  if (text.isEmpty) return 0;
  return int.tryParse(text, radix: 8);
}

/// The SHA-256 of [asset] from a `release_checksums.json`, or `null` when the
/// file is malformed, belongs to another version than [version], or does not
/// list [asset]. A stale file from an earlier release therefore never counts.
String? parseReleaseChecksums(String json, Version version, String asset) {
  try {
    final decoded = jsonDecode(json);
    if (decoded is! Map<String, dynamic>) return null;
    if (decoded['version'] != version.toString()) return null;
    final digests = decoded['sha256'];
    if (digests is! Map<String, dynamic>) return null;
    final digest = digests[asset];
    return digest is String ? parseSha256File(digest) : null;
  } on FormatException {
    return null;
  }
}
