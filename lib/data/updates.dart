/// Finds newer versions among the app's GitHub releases, downloads them and hands them to Android.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

/// Three numbers, as in "0.2.0" or "v0.2.0". Anything else, such as a test tag, is not a version.
typedef Version = (int, int, int);

Version? parseVersion(String s) {
  final m = RegExp(r'^v?(\d{1,6})\.(\d{1,6})\.(\d{1,6})$').firstMatch(s.trim());
  return m == null ? null : (int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!));
}

bool isNewer(Version a, Version b) {
  if (a.$1 != b.$1) return a.$1 > b.$1;
  if (a.$2 != b.$2) return a.$2 > b.$2;
  return a.$3 > b.$3;
}

class Release {
  const Release({required this.version, required this.url, required this.size, required this.sha256});
  final Version version;
  final Uri url;
  final int size;
  final String sha256;

  String get name => '${version.$1}.${version.$2}.${version.$3}';
}

/// The newest release in GitHub's list that is newer than [installed]. A release appears before its
/// build has finished, so those without a finished app are passed over. Releases marked
/// as pre-release count, because every early version is one.
Release? newestRelease(Object? json, Version installed) {
  Release? best;
  for (final r in (json as List).cast<Map<String, Object?>>()) {
    final version = parseVersion('${r['tag_name']}');
    if (version == null || r['draft'] == true || !isNewer(version, best?.version ?? installed)) continue;
    // Files carry the version in their name since 0.2.1. Before that it was only JustPrint.apk.
    final names = {'JustPrint-${version.$1}.${version.$2}.${version.$3}.apk', 'JustPrint.apk'};
    for (final a in (r['assets'] as List? ?? []).cast<Map<String, Object?>>()) {
      final url = Uri.tryParse('${a['browser_download_url']}');
      final digest = RegExp(r'^sha256:([0-9a-f]{64})$').firstMatch('${a['digest']}');
      final size = a['size'];
      if (!names.contains(a['name']) || a['state'] != 'uploaded') continue;
      if (url == null || digest == null || size is! int || size <= 0) continue;
      best = Release(version: version, url: url, size: size, sha256: digest[1]!);
    }
  }
  return best;
}

/// This app's own version, such as "0.2.0". Null where the phone side does not say, as in tests.
Future<String?> installedVersion() async {
  try {
    return await Updates._phone.invokeMethod<String>('version');
  } catch (_) {
    return null;
  }
}

enum UpdateStep { available, downloading, downloaded, downloadFailed, installFailed }

class Updates extends ChangeNotifier {
  Updates(
    this.folder, {
    Uri? releases,
    this.retry = const Duration(seconds: 15),
    this.pause = const Duration(minutes: 15),
  }) : releases = releases ?? Uri.https('api.github.com', '/repos/qSharpy/just-print/releases', {'per_page': '20'});

  /// Where downloads are kept. Android shares this folder with its installer, see update_paths.xml.
  final Directory folder;
  final Uri releases;

  /// How soon to ask again after an answer, when the person comes back to the app. A new release has
  /// no file for its first quarter of an hour. GitHub answers 60 questions an hour for all phones
  /// behind one router together, and this makes at most four for each.
  final Duration pause;

  /// How long to wait after a failed check. Doubles each time, for [_tries] checks in all.
  final Duration retry;

  static const _tries = 4;
  static const _phone = MethodChannel('just_print/update');

  String installed = '';
  Release? release;
  UpdateStep step = UpdateStep.available;
  int received = 0;

  DateTime? _checked;
  bool _checking = false;
  HttpClient? _download;
  bool _gone = false;
  int _failed = 0;
  Timer? _again;

  double get progress => release == null ? 0 : received / release!.size;
  File _file(Release r) => File(p.join(folder.path, 'JustPrint-${r.name}.apk'));

  /// Looks for a newer version, at most every few hours. Without internet it stays quiet and tries a
  /// few more times, since a phone is often still connecting when the app opens.
  Future<void> check() {
    _failed = 0;
    return _check();
  }

  Future<void> _check() async {
    _again?.cancel();
    final last = _checked;
    if (_checking || _download != null || (last != null && DateTime.now().difference(last) < pause)) return;
    _checking = true;
    final client = _client();
    try {
      installed = await _phone.invokeMethod<String>('version') ?? '';
      final mine = parseVersion(installed);
      if (mine == null) return;
      final response = await _get(client, releases);
      final text = await response.transform(utf8.decoder).join().timeout(const Duration(seconds: 30));
      final found = newestRelease(jsonDecode(text), mine);
      _checked = DateTime.now();
      await _tidy(found);
      final ready = found != null && await _file(found).exists();
      if (_gone || (found?.version == release?.version && !ready)) return;
      release = found;
      step = ready ? UpdateStep.downloaded : UpdateStep.available;
      notifyListeners();
    } catch (e) {
      debugPrint('No update check: $e');
      if (!_gone && ++_failed < _tries) _again = Timer(retry * (1 << (_failed - 1)), _check);
    } finally {
      client.close(force: true);
      _checking = false;
    }
  }

  /// Fetches the new version. The file only gets its real name once its checksum is right.
  Future<void> download() async {
    final r = release;
    if (r == null || _download != null) return;
    final client = _download = _client();
    received = 0;
    _go(UpdateStep.downloading);
    final part = File('${_file(r).path}.part');
    try {
      await folder.create(recursive: true);
      final response = await _get(client, r.url);
      final digest = _Digest();
      final hash = sha256.startChunkedConversion(digest);
      final out = await part.open(mode: FileMode.write);
      try {
        var shown = 0;
        await for (final chunk in response.timeout(const Duration(seconds: 30))) {
          await out.writeFrom(chunk);
          hash.add(chunk);
          received += chunk.length;
          if (received > r.size) throw const HttpException('More than the release has');
          if (received * 100 ~/ r.size == shown) continue;
          shown = received * 100 ~/ r.size;
          if (_download == client) notifyListeners();
        }
      } finally {
        await out.close();
      }
      hash.close();
      if (_download != client) return;
      if ('${digest.value}' != r.sha256) throw const HttpException('Wrong checksum');
      await part.rename(_file(r).path);
      _download = null;
      _go(UpdateStep.downloaded);
    } catch (e) {
      if (_download != client) return; // Cancelled.
      debugPrint('Update not downloaded: $e');
      _download = null;
      _go(UpdateStep.downloadFailed);
    } finally {
      client.close(force: true);
    }
  }

  void cancel() {
    final client = _download;
    if (client == null) return;
    _download = null;
    client.close(force: true);
    _go(UpdateStep.available);
  }

  /// Opens Android's installer, which asks before it replaces the app.
  Future<void> install() async {
    final r = release;
    if (r == null) return;
    // Android may have cleared the file to make room.
    if (!await _file(r).exists()) return download();
    try {
      await _phone.invokeMethod<void>('install', _file(r).path);
      _go(UpdateStep.downloaded);
    } catch (e) {
      debugPrint('Installer not opened: $e');
      _go(UpdateStep.installFailed);
    }
  }

  void _go(UpdateStep next) {
    if (_gone) return;
    step = next;
    notifyListeners();
  }

  /// Removes downloads that are installed by now or were overtaken by a newer version.
  Future<void> _tidy(Release? wanted) async {
    if (!await folder.exists()) return;
    await for (final f in folder.list()) {
      if (wanted == null || f.path != _file(wanted).path) await f.delete(recursive: true);
    }
  }

  HttpClient _client() => HttpClient()
    ..connectionTimeout = const Duration(seconds: 15)
    ..userAgent = 'JustPrint';

  static Future<HttpClientResponse> _get(HttpClient client, Uri url) async {
    final request = await client.getUrl(url);
    final response = await request.close().timeout(const Duration(seconds: 30));
    if (response.statusCode != 200) throw HttpException('HTTP ${response.statusCode}', uri: url);
    return response;
  }

  @override
  void dispose() {
    _gone = true;
    _again?.cancel();
    cancel();
    super.dispose();
  }
}

class _Digest implements Sink<Digest> {
  Digest? value;
  @override
  void add(Digest data) => value = data;
  @override
  void close() {}
}
