import '../../models/chat_message.dart';

typedef ChatTimelineEntry = ({
  ChatMessage message,
  List<ToolCallInfo> calls,
  String thinking,
  List<ChatMessage> hiddenMessages,
});

/// Keeps reply text in order and shows one activity summary per turn.
List<ChatTimelineEntry> buildChatTimeline(List<ChatMessage> messages) {
  final entries = <ChatTimelineEntry>[];
  final calls = <String, ToolCallInfo>{};
  final thoughts = <String>[];
  final hidden = <ChatMessage>[];
  int? lastVisibleReply;

  void addMessage(ChatMessage message) {
    entries.add((
      message: message,
      calls: const [],
      thinking: '',
      hiddenMessages: const []
    ));
  }

  void finishTurn() {
    if (calls.isNotEmpty || thoughts.isNotEmpty) {
      if (lastVisibleReply == null) {
        addMessage(hidden.last);
        lastVisibleReply = entries.length - 1;
      }
      final index = lastVisibleReply!;
      entries[index] = (
        message: entries[index].message,
        calls: List.of(calls.values),
        thinking: thoughts.join('\n\n'),
        hiddenMessages: List.of(hidden),
      );
    }
    calls.clear();
    thoughts.clear();
    hidden.clear();
    lastVisibleReply = null;
  }

  for (final message in messages) {
    if (message.role != MessageRole.assistant) {
      finishTurn();
      addMessage(message);
      continue;
    }

    if (message.content.trim().isNotEmpty ||
        message.attachments.isNotEmpty ||
        message.isStreaming ||
        message.delivery != null) {
      addMessage(message);
      lastVisibleReply = entries.length - 1;
    } else {
      hidden.add(message);
    }

    final thought = message.thinking.trim();
    if (thought.isNotEmpty && thoughts.lastOrNull != thought) {
      thoughts.add(thought);
    }

    for (final call in message.toolCalls) {
      final previous = calls[call.id];
      if (previous == null) {
        calls[call.id] = call;
      } else {
        final metadata = previous.name == 'tool_output' ? call : previous;
        calls[call.id] = metadata.copyWith(
          result: call.result ?? previous.result,
          isRunning: call.isRunning,
          hasFailed: previous.hasFailed || call.hasFailed,
        );
      }
    }
  }
  finishTurn();
  return entries;
}
