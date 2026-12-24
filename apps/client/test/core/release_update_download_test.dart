import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:classsync/core/updates/release_update_service.dart';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as path;

const _latest = '/repos/hugo2006alm/classsync/releases/latest';
const _assetPath = '/repos/hugo2006alm/classsync/releases/assets/1';
const _checksumPath = '/repos/hugo2006alm/classsync/releases/assets/2';
const _assetName = 'ClassSync-Setup-0.4.6.exe';
const _testToken = 'synthetic-update-token';
final _payload = Uint8List.fromList(utf8.encode('synthetic executable bytes'));
final _trusted = Uint8List.fromList(utf8.encode('previous verified download'));
String get _checksum => sha256.convert(_payload).toString();
const _tempChannel = MethodChannel('plugins.flutter.io/path_provider');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;
  late Directory downloads;
  late File existing;
  late File partial;
  setUp(() async {
    temp = await Directory.systemTemp.createTemp('classsync-update-synthetic-');
    downloads = await Directory(
      path.join(temp.path, 'classsync-updates'),
    ).create();
    existing = File(path.join(downloads.path, _assetName));
    partial = File('${existing.path}.part');
    await existing.writeAsBytes(_trusted);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_tempChannel, (call) async {
          expect(call.method, 'getTemporaryDirectory');
          return temp.path;
        });
  });
  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_tempChannel, null);
    await temp.delete(recursive: true);
  });

  Future<void> expectPreserved() async {
    expect(await existing.readAsBytes(), _trusted);
    expect(await partial.exists(), isFalse);
    final entries = await downloads.list().map((entry) => entry.path).toList();
    expect(entries, [existing.path]);
  }

  test(
    'verified chunked download returns its own result and preserves the previous file',
    () async {
      final adapter = _DownloadAdapter();
      final service = _service(adapter);
      final update = (await service.check())!;
      final progress = <(int, int)>[];
      final result = await service.download(
        update,
        onProgress: (received, total) {
          expect(existing.readAsBytesSync(), _trusted);
          progress.add((received, total));
        },
      );
      expect(result.path, isNot(existing.path));
      expect(path.basename(result.path), _assetName);
      expect(path.dirname(path.dirname(result.path)), downloads.path);
      expect(path.basename(path.dirname(result.path)), startsWith('download-'));
      expect(await result.readAsBytes(), _payload);
      expect(await existing.readAsBytes(), _trusted);
      expect(await File('${result.path}.part').exists(), isFalse);
      expect(await partial.exists(), isFalse);
      expect(progress, isNotEmpty);
      expect(progress.last, (_payload.length, _payload.length));
      expect(progress.every((p) => p.$1 <= p.$2), isTrue);
      expect(adapter.calls.map((c) => c.uri.path), [
        _latest,
        _checksumPath,
        _assetPath,
      ]);
    },
  );

  test(
    'Android returns the exact APK within one direct operation cache directory',
    () async {
      final adapter = _DownloadAdapter()
        ..assetMetadataName = 'ClassSync-Android.apk'
        ..checksumText = '$_checksum  ClassSync-Android.apk\n';
      final service = ReleaseUpdateService(
        dio: Dio()..httpClientAdapter = adapter,
        currentVersion: '0.4.5',
        platform: ReleasePlatform.android,
      );
      final result = await service.download((await service.check())!);
      expect(path.basename(result.path), 'ClassSync-Android.apk');
      expect(path.dirname(path.dirname(result.path)), downloads.path);
      expect(path.basename(path.dirname(result.path)), startsWith('download-'));
      expect(await result.readAsBytes(), _payload);
      expect(await existing.readAsBytes(), _trusted);
    },
  );

  test('overlapping normal downloads return separate verified files', () async {
    final firstStarted = Completer<void>();
    final finishFirst = Completer<void>();
    final firstAdapter = _DownloadAdapter()
      ..assetStream = () async* {
        yield _payload.sublist(0, 4);
        await finishFirst.future;
        yield _payload.sublist(4);
      };
    final firstService = _service(firstAdapter);
    final secondService = _service(_DownloadAdapter());
    final firstUpdate = (await firstService.check())!;
    final secondUpdate = (await secondService.check())!;
    final firstDownload = firstService.download(
      firstUpdate,
      onProgress: (_, _) {
        if (!firstStarted.isCompleted) firstStarted.complete();
      },
    );
    await firstStarted.future;
    late final File second;
    try {
      second = await secondService.download(secondUpdate);
    } finally {
      finishFirst.complete();
    }
    final first = await firstDownload;
    expect(first.path, isNot(second.path));
    expect(path.basename(first.path), _assetName);
    expect(path.basename(second.path), _assetName);
    expect(await first.readAsBytes(), _payload);
    expect(await second.readAsBytes(), _payload);
    expect(await existing.readAsBytes(), _trusted);
  });

  test(
    'failed overlapping download cleans only its own temporary operation',
    () async {
      final firstStarted = Completer<void>();
      final finishFirst = Completer<void>();
      final failedAdapter = _DownloadAdapter()
        ..assetStream = () async* {
          yield _payload.sublist(0, 4);
          await finishFirst.future;
          // Ordinary truncated transport: no more bytes.
        };
      final failedService = _service(failedAdapter);
      final validService = _service(_DownloadAdapter());
      final failedUpdate = (await failedService.check())!;
      final validUpdate = (await validService.check())!;
      final failed = failedService.download(
        failedUpdate,
        onProgress: (_, _) {
          if (!firstStarted.isCompleted) firstStarted.complete();
        },
      );
      final failureCheck = expectLater(failed, throwsFormatException);
      await firstStarted.future;
      late final File valid;
      try {
        valid = await validService.download(validUpdate);
      } finally {
        finishFirst.complete();
      }
      await failureCheck;
      expect(await valid.readAsBytes(), _payload);
      expect(await existing.readAsBytes(), _trusted);
      final files = await downloads
          .list(recursive: true)
          .where((entity) => entity is File)
          .map((entity) => entity.path)
          .toList();
      expect(files, unorderedEquals([existing.path, valid.path]));
      final operations = await downloads
          .list()
          .where((entity) => entity is Directory)
          .toList();
      expect(operations, hasLength(1));
    },
  );

  for (final scenario in [
    'hash mismatch',
    'truncated',
    'oversized',
    'stream error',
  ]) {
    test('$scenario fails and preserves previous verified file', () async {
      final adapter = _DownloadAdapter();
      if (scenario == 'hash mismatch') {
        adapter.checksumText = '${List.filled(64, '0').join()}  $_assetName\n';
      } else if (scenario == 'truncated') {
        adapter.assetStream = () => Stream.value(_payload.sublist(0, 3));
      } else if (scenario == 'oversized') {
        adapter.assetStream = () => Stream.fromIterable([
          _payload,
          Uint8List.fromList([0]),
        ]);
      } else {
        adapter.assetStream = () async* {
          yield _payload.sublist(0, 3);
          throw StateError('synthetic truncated transport');
        };
      }
      final service = _service(adapter);
      final update = (await service.check())!;
      await expectLater(
        service.download(update),
        scenario == 'stream error' ? throwsA(anything) : throwsFormatException,
      );
      await expectPreserved();
    });
  }

  test(
    'bounded checksum stream rejects >32 KiB before installer download',
    () async {
      final adapter = _DownloadAdapter()..checksumText = '${'x' * 32769}\n';
      final service = _service(adapter);
      final update = (await service.check())!;
      await expectLater(service.download(update), throwsFormatException);
      expect(adapter.calls.map((c) => c.uri.path), [_latest, _checksumPath]);
      await expectPreserved();
    },
  );

  for (final identical in [false, true]) {
    test(
      'duplicate ${identical ? 'identical' : 'conflicting'} checksum is rejected before installer fetch',
      () async {
        final second = identical ? _checksum : List.filled(64, '0').join();
        final adapter = _DownloadAdapter()
          ..checksumText = '$_checksum  $_assetName\n$second *$_assetName\n';
        final service = _service(adapter);
        final update = (await service.check())!;
        await expectLater(service.download(update), throwsFormatException);
        expect(adapter.calls.map((c) => c.uri.path), [_latest, _checksumPath]);
        await expectPreserved();
      },
    );
  }

  for (final name in [_assetName, 'SHA256SUMS.txt']) {
    test(
      'duplicate named release asset $name is not selected by order',
      () async {
        final adapter = _DownloadAdapter()
          ..extraAssets.add(_assetRow(name, 3, 5));
        await expectLater(_service(adapter).check(), throwsFormatException);
        expect(adapter.calls.map((c) => c.uri.path), [_latest]);
        await expectPreserved();
      },
    );
  }

  test('asset/checksum roles cannot identify the same release asset', () async {
    final adapter = _DownloadAdapter()..checksumMetadataId = 1;
    await expectLater(_service(adapter).check(), throwsFormatException);
    expect(adapter.calls.map((c) => c.uri.path), [_latest]);
    await expectPreserved();
  });

  test(
    'redirect to GitHub CDN uses no bearer and disables nested redirects',
    () async {
      final adapter = _DownloadAdapter()
        ..assetRedirect = Uri.parse(
          'https://release-assets.githubusercontent.com/synthetic?signature=mock',
        );
      final service = _service(adapter);
      final update = (await service.check())!;
      final result = await service.download(update);
      expect(await result.readAsBytes(), _payload);
      final asset = adapter.calls.singleWhere((c) => c.uri.path == _assetPath);
      final redirected = adapter.calls.singleWhere(
        (c) => c.uri.host == 'release-assets.githubusercontent.com',
      );
      expect(asset.authorization, 'Bearer $_testToken');
      expect(asset.followRedirects, isFalse);
      expect(redirected.authorization, isNull);
      expect(redirected.followRedirects, isFalse);
    },
  );

  test(
    'redirect never inherits Authorization from a configured Dio client',
    () async {
      final adapter = _DownloadAdapter()
        ..assetRedirect = Uri.parse(
          'https://release-assets.githubusercontent.com/synthetic?signature=mock',
        );
      final dio = Dio(
        BaseOptions(headers: {'Authorization': 'Bearer synthetic-inherited'}),
      )..httpClientAdapter = adapter;
      final service = ReleaseUpdateService(
        dio: dio,
        currentVersion: '0.4.5',
        token: _testToken,
        platform: ReleasePlatform.windows,
      );
      final update = (await service.check())!;
      await service.download(update);
      final redirected = adapter.calls.singleWhere(
        (c) => c.uri.host == 'release-assets.githubusercontent.com',
      );
      expect(redirected.authorization, isNull);
    },
  );

  for (final host in [
    'release-assets.githubusercontent.com.evil.invalid',
    'evil.invalid',
  ]) {
    test('untrusted redirect $host is never contacted', () async {
      final adapter = _DownloadAdapter()
        ..assetRedirect = Uri.https(host, '/synthetic');
      final service = _service(adapter);
      final update = (await service.check())!;
      await expectLater(service.download(update), throwsFormatException);
      expect(adapter.calls.any((c) => c.uri.host == host), isFalse);
      await expectPreserved();
    });
  }

  test('metadata cannot select non-HTTPS-default API port', () async {
    final adapter = _DownloadAdapter()
      ..assetMetadataUrl = 'https://api.github.com:8443$_assetPath';
    await expectLater(_service(adapter).check(), throwsFormatException);
    expect(adapter.calls.map((c) => c.uri.path), [_latest]);
    await expectPreserved();
  });

  test('non-default CDN HTTPS port is not contacted', () async {
    final adapter = _DownloadAdapter()
      ..assetRedirect = Uri.parse(
        'https://release-assets.githubusercontent.com:8443/synthetic',
      );
    final service = _service(adapter);
    final update = (await service.check())!;
    await expectLater(service.download(update), throwsFormatException);
    expect(adapter.calls.any((c) => c.uri.port == 8443), isFalse);
    await expectPreserved();
  });

  for (final scenario in [
    'name',
    'version',
    'size zero',
    'size huge',
    'API port',
    'same asset roles',
  ]) {
    test('invalid direct $scenario descriptor rejected before I/O', () async {
      final adapter = _DownloadAdapter();
      final service = _service(adapter);
      final update = ReleaseUpdate(
        version: scenario == 'version' ? '0.4.6-rc' : '0.4.6',
        assetUrl: Uri.parse(
          scenario == 'API port'
              ? 'https://api.github.com:8443$_assetPath'
              : 'https://api.github.com$_assetPath',
        ),
        assetName: scenario == 'name' ? '../synthetic-escape.exe' : _assetName,
        checksumUrl: Uri.parse(
          'https://api.github.com${scenario == 'same asset roles' ? _assetPath : _checksumPath}',
        ),
        assetSize: scenario == 'size zero'
            ? 0
            : scenario == 'size huge'
            ? 301 * 1024 * 1024
            : _payload.length,
      );
      await expectLater(service.download(update), throwsFormatException);
      expect(adapter.calls, isEmpty);
      await expectPreserved();
      expect(
        await File(path.join(temp.path, 'synthetic-escape.exe')).exists(),
        isFalse,
      );
    });
  }
}

ReleaseUpdateService _service(_DownloadAdapter adapter) => ReleaseUpdateService(
  dio: Dio()..httpClientAdapter = adapter,
  currentVersion: '0.4.5',
  token: _testToken,
  platform: ReleasePlatform.windows,
);

Map<String, dynamic> _assetRow(String name, int id, int size) => {
  'name': name,
  'size': size,
  'id': id,
  'url':
      'https://api.github.com/repos/hugo2006alm/classsync/releases/assets/$id',
};

class _DownloadAdapter implements HttpClientAdapter {
  String checksumText = '$_checksum  $_assetName\n';
  String assetMetadataUrl = 'https://api.github.com$_assetPath';
  String assetMetadataName = _assetName;
  int checksumMetadataId = 2;
  Uri? assetRedirect;
  final extraAssets = <Map<String, dynamic>>[];
  final calls = <({Uri uri, String? authorization, bool followRedirects})>[];
  Stream<Uint8List> Function() assetStream = () =>
      Stream.fromIterable([_payload.sublist(0, 4), _payload.sublist(4)]);
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    calls.add((
      uri: options.uri,
      authorization: options.headers['Authorization'] as String?,
      followRedirects: options.followRedirects,
    ));
    if (options.uri.path == _latest) {
      return ResponseBody.fromString(
        jsonEncode({
          'tag_name': 'v0.4.6',
          'assets': [
            {
              ..._assetRow(assetMetadataName, 1, _payload.length),
              'url': assetMetadataUrl,
            },
            _assetRow(
              'SHA256SUMS.txt',
              checksumMetadataId,
              utf8.encode(checksumText).length,
            ),
            ...extraAssets,
          ],
        }),
        200,
        headers: {
          Headers.contentTypeHeader: ['application/json'],
        },
      );
    }
    if (options.uri.path == _checksumPath) {
      return ResponseBody.fromString(checksumText, 200);
    }
    if (options.uri.path == _assetPath) {
      if (assetRedirect != null) {
        return ResponseBody.fromString(
          '',
          302,
          headers: {
            'location': [assetRedirect.toString()],
          },
        );
      }
      return ResponseBody(assetStream(), 200);
    }
    if (options.uri == assetRedirect &&
        options.uri.host.endsWith('.githubusercontent.com')) {
      return ResponseBody(assetStream(), 200);
    }
    throw StateError('Unexpected mocked release path: ${options.uri.path}');
  }

  @override
  void close({bool force = false}) {}
}
