import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';

class AppUpdateDownload {
  const AppUpdateDownload(this.dio);

  final Dio dio;
  static final _range = RegExp(r'^bytes (\d+)-(\d+)/(\d+)$');

  Future<File> download({
    required File destination,
    required String digest,
    required List<String> sources,
    required CancelToken cancelToken,
    required void Function(int, int?) onProgress,
  }) async {
    final partial = File('${destination.path}.$digest.part');
    if (await _matches(destination, digest)) return destination;
    if (await _matches(partial, digest)) {
      return partial.rename(destination.path);
    }

    Object? lastError;
    for (final source in sources) {
      try {
        await _downloadSource(partial, source, cancelToken, onProgress);
        _checkCancelled(cancelToken);
        if (!await _matches(partial, digest)) {
          await partial.delete();
          throw const FormatException('安装包校验失败');
        }
        _checkCancelled(cancelToken);
        return await partial.rename(destination.path);
      } catch (error) {
        _checkCancelled(cancelToken);
        lastError = error;
      }
    }
    throw StateError('下载未完成，可稍后继续。$lastError');
  }

  Future<void> _downloadSource(
    File partial,
    String source,
    CancelToken token,
    void Function(int, int?) onProgress, {
    bool restartOnRangeFailure = true,
  }) async {
    _checkCancelled(token);
    final existing = await partial.exists() ? await partial.length() : 0;
    final response = await dio.get<ResponseBody>(
      source,
      cancelToken: token,
      options: Options(
        responseType: ResponseType.stream,
        headers: {
          'Accept-Encoding': 'identity',
          if (existing > 0) 'Range': 'bytes=$existing-',
        },
        validateStatus: (status) =>
            status == 200 || status == 206 || status == 416,
      ),
    );
    final body = response.data;
    if (body == null) throw const FormatException('下载源未返回文件');

    if (response.statusCode == 416 && existing > 0 && restartOnRangeFailure) {
      await body.stream.listen(null).cancel();
      _checkCancelled(token);
      await partial.delete();
      return _downloadSource(
        partial,
        source,
        token,
        onProgress,
        restartOnRangeFailure: false,
      );
    }

    final append = response.statusCode == 206;
    final range =
        _range.firstMatch(response.headers.value('content-range') ?? '');
    final expectedStart = append ? existing : 0;
    final total = append
        ? int.tryParse(range?.group(3) ?? '')
        : int.tryParse(response.headers.value('content-length') ?? '');
    final rangeEnd = int.tryParse(range?.group(2) ?? '');
    if (response.statusCode == 416 ||
        (append &&
            (range == null ||
                int.tryParse(range.group(1)!) != expectedStart ||
                rangeEnd == null ||
                rangeEnd < expectedStart ||
                total == null ||
                rangeEnd >= total))) {
      await body.stream.listen(null).cancel();
      throw const FormatException('下载源返回的文件范围无效');
    }

    final expectedEnd = append ? rangeEnd! + 1 : total;
    final output =
        await partial.open(mode: append ? FileMode.append : FileMode.write);
    var received = expectedStart;
    onProgress(received, total);
    try {
      await for (final bytes in body.stream) {
        _checkCancelled(token);
        if (expectedEnd != null && received + bytes.length > expectedEnd) {
          throw const FormatException('下载源返回了额外数据');
        }
        await output.writeFrom(bytes);
        received += bytes.length;
        onProgress(received, total);
      }
      _checkCancelled(token);
      if (total != null && received != total) {
        throw const FormatException('安装包下载中断');
      }
    } finally {
      await output.close();
    }
  }

  void _checkCancelled(CancelToken token) {
    if (token.cancelError case final DioException error) throw error;
  }

  Future<bool> _matches(File file, String digest) async =>
      await file.exists() &&
      (await sha256.bind(file.openRead()).first).toString() == digest;
}
