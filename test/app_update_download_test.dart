import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_mobile/services/app_update_download.dart';

void main() {
  late HttpServer server;
  late Dio dio;
  late File target;
  final bytes = List<int>.generate(1000, (index) => index % 256);
  final digest = sha256.convert(bytes).toString();

  setUp(() async {
    final root = await Directory.systemTemp.createTemp('hermes-apk-');
    addTearDown(() => root.delete(recursive: true));
    target = File('${root.path}/update.apk');
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    dio = Dio(BaseOptions(receiveTimeout: const Duration(seconds: 3)));
    addTearDown(() => dio.close(force: true));
  });

  List<String> sources() => ['http://127.0.0.1:${server.port}/apk'];

  test('pauses and resumes from the stored bytes before verifying the APK',
      () async {
    final ranges = <String?>[];
    final releaseFirstResponse = Completer<void>();
    final token = CancelToken();
    server.listen((request) async {
      final range = request.headers.value(HttpHeaders.rangeHeader);
      ranges.add(range);
      if (range == null) {
        request.response.bufferOutput = false;
        request.response.contentLength = bytes.length;
        request.response.add(bytes.take(250).toList());
        await request.response.flush();
        await releaseFirstResponse.future;
        request.response.add(bytes.skip(250).toList());
      } else {
        request.response.statusCode = 206;
        final start = int.parse(range.substring(6, range.length - 1));
        request.response.headers.set('content-range', 'bytes $start-999/1000');
        request.response.contentLength = bytes.length - start;
        request.response.add(bytes.skip(start).toList());
      }
      await request.response.close();
    });
    final downloader = AppUpdateDownload(dio);
    await expectLater(
      downloader.download(
        destination: target,
        digest: digest,
        sources: sources(),
        cancelToken: token,
        onProgress: (received, _) {
          if (received == 250) {
            token.cancel();
            releaseFirstResponse.complete();
          }
        },
      ),
      throwsA(isA<DioException>()
          .having((error) => error.type, 'type', DioExceptionType.cancel)),
    );
    expect(await target.exists(), isFalse);
    final downloaded = await downloader.download(
      destination: target,
      digest: digest,
      sources: sources(),
      cancelToken: CancelToken(),
      onProgress: (_, __) {},
    );
    expect(ranges, [null, 'bytes=250-']);
    expect(await downloaded.readAsBytes(), bytes);
  });

  test('restarts cleanly if a mirror ignores Range and rejects a hash mismatch',
      () async {
    final partial = File('${target.path}.$digest.part');
    await partial.writeAsBytes(bytes.take(10).toList());
    server.listen((request) async {
      expect(request.headers.value(HttpHeaders.rangeHeader), 'bytes=10-');
      request.response.add(List.filled(bytes.length, 0));
      await request.response.close();
    });
    await expectLater(
      AppUpdateDownload(dio).download(
        destination: target,
        digest: digest,
        sources: sources(),
        cancelToken: CancelToken(),
        onProgress: (_, __) {},
      ),
      throwsStateError,
    );
    expect(await target.exists(), isFalse);
    expect(await partial.exists(), isFalse);
  });
}
