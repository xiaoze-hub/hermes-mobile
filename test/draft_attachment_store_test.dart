import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_mobile/core/draft_attachment_store.dart';
import 'package:hermes_mobile/models/chat_picked_file.dart';

void main() {
  test('attachment drafts restore privately and ordered saves remove old files',
      () async {
    final root = await Directory.systemTemp.createTemp('hermes-draft-');
    addTearDown(() => root.delete(recursive: true));
    final store = DraftAttachmentStore(directory: root);
    final image =
        ChatPickedFile(name: '截图.jpg', bytes: Uint8List.fromList([1, 2, 3]));
    await store.save('a', 'one', [image]);
    final restored =
        await DraftAttachmentStore(directory: root).load('a', 'one');
    expect(restored.single.name, image.name);
    expect(restored.single.bytes, image.bytes);
    expect(await store.load('a', 'two'), isEmpty);
    expect(await store.load('b', 'one'), isEmpty);
    await Future.wait([
      store.save('a', 'one', [image]),
      store.save('a', 'one', []),
    ]);
    expect(await store.load('a', 'one'), isEmpty);
  });
}
