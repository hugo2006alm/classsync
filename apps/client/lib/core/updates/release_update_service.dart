import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';

const _repository = 'hugo2006alm/classsync';
const _latestRelease =
    'https://api.github.com/repos/$_repository/releases/latest';
const _maxAssetBytes = 300 * 1024 * 1024;

enum ReleasePlatform { windows, android, ios }

class ReleaseUpdate {
  const ReleaseUpdate({
    required this.version,
    required this.assetUrl,
    required this.assetName,
    required this.checksumUrl,
    required this.assetSize,
  });

  final String version;
  final Uri assetUrl;
  final String assetName;
  final Uri checksumUrl;
  final int assetSize;

  Uri get releasePage =>
      Uri.https('github.com', '/$_repository/releases/tag/v$version');
}

class ReleaseUpdateService {
  ReleaseUpdateService({
    Dio? dio,
    String? currentVersion,
    String? token,
    ReleasePlatform? platform,
  }) : _dio = dio ?? Dio(),
       _currentVersion = currentVersion,
       _token = token,
       _platform =
           platform ??
           (Platform.isAndroid
               ? ReleasePlatform.android
               : Platform.isWindows
               ? ReleasePlatform.windows
               : Platform.isIOS
               ? ReleasePlatform.ios
               : null);

  final Dio _dio;
  final String? _currentVersion;
  final String? _token;
  final ReleasePlatform? _platform;

  Map<String, String> _headers(String accept) => {
    'Accept': accept,
    'X-GitHub-Api-Version': '2022-11-28',
    if (_token?.isNotEmpty == true) 'Authorization': 'Bearer $_token',
  };

  Future<ReleaseUpdate?> check() async {
    if (_platform == null) return null;
    final current =
        _currentVersion ?? (await PackageInfo.fromPlatform()).version;
    final response = await _dio.get<Map<String, dynamic>>(
      _latestRelease,
      options: Options(
        headers: _headers('application/vnd.github+json'),
        receiveTimeout: const Duration(seconds: 15),
      ),
    );
    final release = response.data;
    if (release == null) throw const FormatException('Empty release response.');
    final tag = release['tag_name'];
    if (tag is! String || !RegExp(r'^v\d+\.\d+\.\d+$').hasMatch(tag)) {
      throw const FormatException('Invalid release version.');
    }
    final version = tag.substring(1);
    if (compareVersions(version, current) <= 0) return null;
    final assets = release['assets'];
    if (assets is! List) throw const FormatException('Missing release assets.');
    final wanted = _assetNameFor(_platform, version);
    if (_platform == ReleasePlatform.ios &&
        !assets.any((item) => item is Map && item['name'] == wanted)) {
      return null;
    }
    final asset = _asset(assets, wanted);
    final checksum = _asset(assets, 'SHA256SUMS.txt');
    final size = asset['size'];
    if (size is! int || size <= 0 || size > _maxAssetBytes) {
      throw const FormatException('Invalid update size.');
    }
    final update = ReleaseUpdate(
      version: version,
      assetUrl: _assetApiUrl(asset),
      assetName: wanted,
      checksumUrl: _assetApiUrl(checksum),
      assetSize: size,
    );
    _validateUpdate(update);
    return update;
  }

  static String _assetNameFor(ReleasePlatform platform, String version) =>
      switch (platform) {
        ReleasePlatform.android => 'ClassSync-Android.apk',
        ReleasePlatform.windows => 'ClassSync-Setup-$version.exe',
        ReleasePlatform.ios => 'ClassSync-iOS.ipa',
      };

  void _validateUpdate(ReleaseUpdate update) {
    final platform = _platform;
    if (platform == null ||
        !RegExp(r'^\d+\.\d+\.\d+$').hasMatch(update.version) ||
        update.assetName != _assetNameFor(platform, update.version)) {
      throw const FormatException('Invalid update identity.');
    }
    if (update.assetSize <= 0 || update.assetSize > _maxAssetBytes) {
      throw const FormatException('Invalid update size.');
    }
    _validateAssetUri(update.assetUrl);
    _validateAssetUri(update.checksumUrl);
    if (update.assetUrl.path == update.checksumUrl.path) {
      throw const FormatException(
        'Update and checksum must be distinct assets.',
      );
    }
  }

  Future<File> download(
    ReleaseUpdate update, {
    void Function(int received, int total)? onProgress,
  }) async {
    // Also validate a caller-supplied descriptor before network or file I/O.
    _validateUpdate(update);
    final checksumStream = (await _openAsset(update.checksumUrl)).stream;
    final checksumBytes = <int>[];
    await for (final chunk in checksumStream) {
      checksumBytes.addAll(chunk);
      if (checksumBytes.length > 32768) {
        throw const FormatException('Checksum list too large.');
      }
    }
    final expected = checksumForAsset(
      utf8.decode(checksumBytes),
      update.assetName,
    );
    final directory = Directory(
      '${(await getTemporaryDirectory()).path}${Platform.pathSeparator}classsync-updates',
    );
    await directory.create(recursive: true);
    // Each operation owns its own temporary directory and verified result.
    // Another app instance's normal download cannot share its staging name.
    final operation = await directory.createTemp('download-');
    final file = File(
      '${operation.path}${Platform.pathSeparator}${update.assetName}',
    );
    final partial = File('${file.path}.part');
    try {
      final stream = (await _openAsset(update.assetUrl)).stream;
      final sink = partial.openWrite();
      var received = 0;
      try {
        await for (final chunk in stream) {
          received += chunk.length;
          if (received > update.assetSize || received > _maxAssetBytes) {
            throw const FormatException('Update exceeds expected size.');
          }
          sink.add(chunk);
          onProgress?.call(received, update.assetSize);
        }
        await sink.flush();
      } finally {
        await sink.close();
      }
      if (received != update.assetSize) {
        throw const FormatException('Incomplete update download.');
      }
      final actual = (await sha256.bind(partial.openRead()).first).toString();
      if (actual != expected) {
        throw const FormatException('Update checksum mismatch.');
      }
      // Publish only this operation's verified file. It remains in the OS
      // temporary/cache area for the installer (including permission handoff),
      // not application data. Do not remove any earlier successful result.
      return await partial.rename(file.path);
    } catch (_) {
      try {
        if (await partial.exists()) await partial.delete();
        // Non-recursive: never remove another operation or unexpected content.
        await operation.delete();
      } on FileSystemException {
        // Best-effort cleanup; the app's temporary area can be reclaimed by
        // the OS. Preserve the underlying download failure.
      }
      rethrow;
    }
  }

  static void _validateAssetUri(Uri uri) {
    if (uri.scheme != 'https' ||
        uri.host != 'api.github.com' ||
        uri.port != 443 ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        !RegExp(
          r'^/repos/hugo2006alm/classsync/releases/assets/[1-9]\d*$',
        ).hasMatch(uri.path)) {
      throw const FormatException('Untrusted release asset URL.');
    }
  }

  Future<ResponseBody> _openAsset(Uri uri) async {
    _validateAssetUri(uri);
    final response = await _dio.get<ResponseBody>(
      uri.toString(),
      options: Options(
        headers: _headers('application/octet-stream'),
        responseType: ResponseType.stream,
        followRedirects: false,
        validateStatus: (status) => status == 200 || status == 302,
        receiveTimeout: const Duration(minutes: 2),
      ),
    );
    if (response.statusCode == 200 && response.data != null) {
      return response.data!;
    }
    final location = Uri.tryParse(response.headers.value('location') ?? '');
    if (location == null ||
        location.scheme != 'https' ||
        !location.host.endsWith('.githubusercontent.com') ||
        location.port != 443 ||
        location.hasFragment ||
        location.userInfo.isNotEmpty) {
      throw const FormatException('Untrusted release redirect.');
    }
    final redirected = await _dio.get<ResponseBody>(
      location.toString(),
      options: Options(
        // Dio merges these with base headers. Explicitly suppress inherited
        // Authorization as well as avoiding the service's GitHub bearer.
        headers: {HttpHeaders.authorizationHeader: null},
        responseType: ResponseType.stream,
        followRedirects: false,
        validateStatus: (status) => status == 200,
        receiveTimeout: const Duration(minutes: 2),
      ),
    );
    if (redirected.data == null) {
      throw const FormatException('Empty release asset.');
    }
    return redirected.data!;
  }

  static Map<String, dynamic> _asset(List<dynamic> assets, String name) {
    Map<String, dynamic>? found;
    for (final item in assets) {
      if (item is Map<String, dynamic> && item['name'] == name) {
        if (found != null) {
          throw FormatException('Duplicate release asset: $name');
        }
        found = item;
      }
    }
    if (found == null) throw FormatException('Release asset missing: $name');
    return found;
  }

  static Uri _assetApiUrl(Map<String, dynamic> asset) {
    final raw = asset['url'];
    if (raw is! String) throw const FormatException('Invalid release URL.');
    final uri = Uri.tryParse(raw);
    final id = asset['id'];
    if (uri == null ||
        id is! int ||
        id <= 0 ||
        uri.path != '/repos/$_repository/releases/assets/$id') {
      throw const FormatException('Untrusted release URL.');
    }
    _validateAssetUri(uri);
    return uri;
  }
}

int compareVersions(String left, String right) {
  final expression = RegExp(r'^\d+\.\d+\.\d+$');
  if (!expression.hasMatch(left) || !expression.hasMatch(right)) {
    throw const FormatException('Invalid app version.');
  }
  final a = left.split('.').map(int.parse).toList();
  final b = right.split('.').map(int.parse).toList();
  for (var index = 0; index < 3; index++) {
    if (a[index] != b[index]) return a[index].compareTo(b[index]);
  }
  return 0;
}

String checksumForAsset(String body, String name) {
  String? found;
  for (final line in const LineSplitter().convert(body)) {
    final match = RegExp(
      r'^([a-fA-F0-9]{64})\s+\*?(.+)$',
    ).firstMatch(line.trim());
    if (match != null && match.group(2) == name) {
      if (found != null) throw FormatException('Duplicate checksum for $name.');
      found = match.group(1)!.toLowerCase();
    }
  }
  if (found == null) throw FormatException('Checksum missing for $name.');
  return found;
}
