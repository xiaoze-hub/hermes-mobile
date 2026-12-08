import 'dart:typed_data';

class ChatPickedFile {
  final String name;
  final Uint8List bytes;
  const ChatPickedFile({required this.name, required this.bytes});
  String get extension =>
      name.contains('.') ? name.split('.').last.toLowerCase() : '';

  String? get imageMime => switch (extension) {
        'jpg' || 'jpeg' => 'image/jpeg',
        'png' => 'image/png',
        'gif' => 'image/gif',
        'webp' => 'image/webp',
        'heic' => 'image/heic',
        _ => null,
      };
}
