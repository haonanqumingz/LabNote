import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

const _repo = 'haonanqumingz/LabNote';
const releasePage = 'https://github.com/$_repo/releases/latest';
const _latest = 'https://api.github.com/repos/$_repo/releases/latest';
const mirrorHost = 'gh-proxy.com';

class ReleaseUpdate {
  const ReleaseUpdate._(
    this.version,
    this.notes,
    this.name,
    this.bytes,
    this.digest,
  );
  final String version, notes, name, digest;
  final int bytes;

  Uri get url =>
      Uri.https('github.com', '/$_repo/releases/download/v$version/$name');

  // Only the public, validated asset URL is shared. Metadata, including
  // the expected digest, always comes directly from GitHub.
  Uri get mirrorUrl => Uri.parse('https://$mirrorHost/$url');

  static List<int> _parts(String version) {
    if (!RegExp(
      r'^(0|[1-9]\d{0,8})(\.(0|[1-9]\d{0,8})){2}$',
    ).hasMatch(version)) {
      throw const FormatException('无法识别正式版版本号。');
    }
    return version.split('.').map(int.parse).toList();
  }

  static ReleaseUpdate? parse(
    Object? data, {
    required String installed,
    required bool android,
  }) {
    if (data is! Map ||
        data['draft'] != false ||
        data['prerelease'] != false ||
        data['tag_name'] is! String ||
        !(data['tag_name'] as String).startsWith('v')) {
      throw const FormatException('没有可验证的正式版。');
    }
    final version = (data['tag_name'] as String).substring(1);
    final from = _parts(installed), to = _parts(version);
    for (var i = 0; i < 3; i++) {
      if (from[i] < to[i]) break;
      if (from[i] > to[i] || i == 2) return null;
    }
    final name =
        'LabNote-$version-' + (android ? 'Android.apk' : 'Windows-x64.zip');
    final assets = data['assets'];
    final matches = assets is List
        ? assets
              .whereType<Map>()
              .where((a) => a['name'] == name && a['state'] == 'uploaded')
              .toList()
        : <Map>[];
    if (matches.length != 1) throw const FormatException('新版暂未提供此设备的安装包。');
    final asset = matches.single;
    final bytes = asset['size'], digest = asset['digest'];
    if (bytes is! int ||
        bytes <= 0 ||
        bytes > 300 * 1024 * 1024 ||
        digest is! String ||
        !RegExp(r'^sha256:[a-f0-9]{64}$').hasMatch(digest)) {
      throw const FormatException('安装包缺少可靠的大小或校验信息，已停止下载。');
    }
    final body = data['body'];
    final notes = body is String
        ? body
              .split(RegExp(r'<details>|\[下载|## 下载'))
              .first
              .replaceAll('**', '')
              .trim()
        : '';
    final result = ReleaseUpdate._(
      version,
      notes,
      name,
      bytes,
      digest.substring(7),
    );
    if (asset['browser_download_url'] != result.url.toString()) {
      throw const FormatException('安装包地址与 LabNote 发布页不符。');
    }
    return result;
  }

  Future<bool> verifies(File file) async =>
      await file.exists() &&
      await file.length() == bytes &&
      (await sha256.bind(file.openRead()).first).toString() == digest;

  Future<File> save(
    Stream<List<int>> chunks,
    Directory folder,
    void Function(int) progress,
  ) async {
    final file = File(p.join(folder.path, name));
    if (await file.exists()) throw const FileSystemException('安装包已存在');
    // A process killed during download must not block a later retry.
    final staging = await folder.createTemp('.partial-');
    final part = File(p.join(staging.path, 'download.part'));
    try {
      final handle = await part.open(mode: FileMode.write);
      try {
        var total = 0;
        await for (final chunk in chunks) {
          total += chunk.length;
          if (total > bytes) throw const FormatException('安装包大小不符，下载已停止。');
          await handle.writeFrom(chunk);
          progress(total);
        }
      } finally {
        await handle.close();
      }
      if (!await verifies(part)) throw const FormatException('安装包校验失败，请重新下载。');
      return await part.rename(file.path);
    } finally {
      if (await part.exists()) await part.delete();
      await staging.delete();
    }
  }
}

class GitHubUpdates {
  final _client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 15)
    ..userAgent = 'LabNote-Updater';
  void close() => _client.close(force: true);

  Future<Stream<List<int>>> _get(
    Uri uri, {
    ReleaseUpdate? release,
    bool mirror = false,
  }) async {
    final download = release != null;
    for (var n = 0; n < 4; n++) {
      final allowed = switch (release) {
        null => uri.toString() == _latest,
        _ when mirror => uri == release.mirrorUrl,
        _ => const {
          'github.com',
          'release-assets.githubusercontent.com',
          'objects.githubusercontent.com',
        }.contains(uri.host),
      };
      if (uri.scheme != 'https' ||
          uri.userInfo.isNotEmpty ||
          uri.port != 443 ||
          !allowed) {
        throw const FormatException('更新地址不受信任，已停止连接。');
      }
      const timeout = Duration(seconds: 25);
      final request = await _client.getUrl(uri).timeout(timeout);
      request.followRedirects = false;
      request.headers.set(
        HttpHeaders.acceptHeader,
        download ? 'application/octet-stream' : 'application/vnd.github+json',
      );
      final response = await request.close().timeout(timeout);
      if (response.statusCode == HttpStatus.ok) {
        if (release != null) {
          final type = response.headers.contentType?.mimeType;
          if ((response.contentLength >= 0 &&
                  response.contentLength != release.bytes) ||
              type == 'text/html' ||
              type == 'application/json') {
            await response.listen(null).cancel();
            throw const FormatException('下载内容与正式版安装包不符，已停止下载。请换一条线路。');
          }
        }
        return response.timeout(timeout);
      }
      final location = response.headers.value(HttpHeaders.locationHeader);
      await response.listen(null).cancel();
      // Never follow redirects supplied by a third-party mirror.
      if (mirror) throw const HttpException('备用线路暂时无法提供安装包。');
      if (response.statusCode == 403 || response.statusCode == 429) {
        throw FormatException(
          download ? 'GitHub 暂时限制了下载，请稍后再试或选择备用下载。' : 'GitHub 暂时限制了请求，请稍后再试。',
        );
      }
      if (!download || !response.isRedirect || location == null)
        throw const HttpException('GitHub 请求失败');
      uri = uri.resolve(location);
    }
    throw const FormatException('下载地址多次跳转，请稍后再试。');
  }

  Future<ReleaseUpdate?> check({
    required String installed,
    required bool android,
  }) async {
    final bytes = <int>[];
    await for (final part in await _get(Uri.parse(_latest))) {
      if (bytes.length + part.length > 1024 * 1024)
        throw const FormatException('发布信息过大。');
      bytes.addAll(part);
    }
    return ReleaseUpdate.parse(
      jsonDecode(utf8.decode(bytes)),
      installed: installed,
      android: android,
    );
  }

  Future<File> download(
    ReleaseUpdate release,
    Directory destination,
    void Function(int) progress, {
    bool mirror = false,
  }) async {
    final stream = await _get(
      mirror ? release.mirrorUrl : release.url,
      release: release,
      mirror: mirror,
    );
    return release.save(stream, destination, progress);
  }
}

// Expand the verified portable build in a fresh directory. Never overwrite
// running binaries, launch downloaded code or touch the notebook directory.
Future<File> unpackWindows(ReleaseUpdate release, File zip) async {
  if (!Platform.isWindows ||
      !release.name.endsWith('.zip') ||
      !await release.verifies(zip)) {
    throw const FormatException('无法验证 Windows 安装包。');
  }
  final shell = p.join(
    Platform.environment['SystemRoot']!,
    'System32',
    'WindowsPowerShell',
    'v1.0',
    'powershell.exe',
  );
  final result = await Process.run(
    shell,
    [
      '-NoProfile',
      '-NonInteractive',
      '-Command',
      r'''
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression.FileSystem
$archive = [IO.Compression.ZipFile]::OpenRead($env:LABNOTE_UPDATE_ZIP)
try {
  $total = 0L
  foreach ($entry in $archive.Entries) {
    $total += $entry.Length
    if ($total -gt 1GB -or $entry.FullName -notmatch '^Windows/[^:\\]+$' -or
        $entry.FullName -match '(^|/)\.\.?(/|$)') { throw 'Unexpected Windows archive' }
  }
  [IO.Compression.ZipFileExtensions]::ExtractToDirectory($archive, $env:LABNOTE_UPDATE_FOLDER)
} finally { $archive.Dispose() }
''',
    ],
    environment: {
      'LABNOTE_UPDATE_ZIP': zip.path,
      'LABNOTE_UPDATE_FOLDER': zip.parent.path,
    },
  );
  final exe = File(p.join(zip.parent.path, 'Windows', 'LabNote.exe'));
  if (result.exitCode != 0 ||
      !await exe.exists() ||
      !await File(p.join(exe.parent.path, 'data', 'app.so')).exists()) {
    throw const FileSystemException('无法解压新版');
  }
  return exe;
}
