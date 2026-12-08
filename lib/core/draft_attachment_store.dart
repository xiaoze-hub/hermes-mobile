import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';

import '../models/chat_picked_file.dart';

class DraftAttachmentStore {
  DraftAttachmentStore({Directory? directory}) : _directory = directory;

  final Directory? _directory;
  static const _channel = MethodChannel('com.hermes.mobile/files');
  static final _writes = <String, Future<void>>{};
  static const _maxBytes = 30 * 1024 * 1024;
  static const _maxHeaderBytes = 64 * 1024;

  late final Future<String?> _root = _readRoot();

  Future<String?> _readRoot() async {
    if (_directory != null) return _directory.path;
    try {
      return await _channel.invokeMethod<String>('getDraftDirectory');
    } on MissingPluginException {
      return null;
    }
  }

  Future<File?> _file(String scope, String sessionId) async {
    final root = await _root;
    if (root == null || root.isEmpty) return null;
    final name = sha256.convert(utf8.encode(jsonEncode([scope, sessionId])));
    return File(
        '$root${Platform.pathSeparator}chat-drafts${Platform.pathSeparator}$name');
  }

  Future<List<ChatPickedFile>> load(String scope, String sessionId) async {
    final file = await _file(scope, sessionId);
    if (file == null) return const [];
    await _writes[file.path]?.catchError((_) {});
    if (!await file.exists()) return const [];
    final input = await file.open();
    try {
      final prefix = await input.read(4);
      if (prefix.length != 4) throw const FormatException('草稿文件不完整');
      final headerLength = ByteData.sublistView(prefix).getUint32(0);
      if (headerLength == 0 || headerLength > _maxHeaderBytes) {
        throw const FormatException('草稿文件头无效');
      }
      final metadata = jsonDecode(utf8.decode(await input.read(headerLength)));
      if (metadata is! List || metadata.length > 5) {
        throw const FormatException('草稿附件目录无效');
      }
      final attachments = <ChatPickedFile>[];
      var total = 0;
      for (final row in metadata) {
        if (row is! Map || row['name'] is! String || row['length'] is! int) {
          throw const FormatException('草稿附件信息无效');
        }
        final length = row['length'] as int;
        total += length;
        if (length < 0 || length > _maxBytes ~/ 2 || total > _maxBytes) {
          throw const FormatException('草稿附件超出大小限制');
        }
        final bytes = await input.read(length);
        if (bytes.length != length) throw const FormatException('草稿附件不完整');
        attachments
            .add(ChatPickedFile(name: row['name'] as String, bytes: bytes));
      }
      return attachments;
    } finally {
      await input.close();
    }
  }

  Future<void> save(
      String scope, String sessionId, List<ChatPickedFile> files) async {
    final file = await _file(scope, sessionId);
    if (file == null) return;
    final previous = _writes[file.path] ?? Future<void>.value();
    final write = previous.catchError((_) {}).then((_) => _write(file, files));
    _writes[file.path] = write;
    try {
      await write;
    } finally {
      if (identical(_writes[file.path], write)) _writes.remove(file.path);
    }
  }

  Future<void> _write(File file, List<ChatPickedFile> files) async {
    final temporary = File('${file.path}.tmp');
    if (files.isEmpty) {
      if (await temporary.exists()) await temporary.delete();
      if (await file.exists()) await file.delete();
      return;
    }
    final header = utf8.encode(jsonEncode([
      for (final file in files)
        {'name': file.name, 'length': file.bytes.length},
    ]));
    final total = files.fold<int>(0, (sum, file) => sum + file.bytes.length);
    if (files.length > 5 ||
        total > _maxBytes ||
        header.length > _maxHeaderBytes ||
        files.any((file) => file.bytes.length > _maxBytes ~/ 2)) {
      throw const FileSystemException('草稿附件超出大小限制');
    }
    await file.parent.create(recursive: true);
    final output = await temporary.open(mode: FileMode.write);
    try {
      await output.writeFrom(
          (ByteData(4)..setUint32(0, header.length)).buffer.asUint8List());
      await output.writeFrom(header);
      for (final file in files) {
        await output.writeFrom(file.bytes);
      }
      await output.flush();
    } finally {
      await output.close();
    }
    await temporary.rename(file.path);
  }
}
