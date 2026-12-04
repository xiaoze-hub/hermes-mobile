import 'dart:async';

class ChatStreamBuffer {
  ChatStreamBuffer(this.onFlush);

  final void Function(String thought, String content) onFlush;
  final _thought = StringBuffer();
  final _content = StringBuffer();
  Timer? _timer;

  void add(String chunk, {required bool isThought}) {
    (isThought ? _thought : _content).write(chunk);
    _timer ??= Timer(const Duration(milliseconds: 24), flush);
  }

  void flush() {
    final thought = _thought.toString();
    final content = _content.toString();
    clear();
    if (thought.isNotEmpty || content.isNotEmpty) onFlush(thought, content);
  }

  void clear() {
    _timer?.cancel();
    _timer = null;
    _thought.clear();
    _content.clear();
  }
}
