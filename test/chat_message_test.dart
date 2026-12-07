import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_mobile/models/chat_message.dart';

void main() {
  final sentAt = DateTime.utc(2025, 8, 13, 14, 28, 36, 125);
  final epochMs = sentAt.millisecondsSinceEpoch;

  test('history uses Unix seconds, Unix milliseconds and ISO dates', () {
    for (final timestamp in [
      epochMs / 1000,
      (epochMs / 1000).toString(),
      epochMs,
      epochMs.toString(),
      '2025-08-13T22:28:36.125+08:00',
    ]) {
      final message = ChatMessage.fromRawMap({'timestamp': timestamp});
      expect(message.createdAt?.toUtc(), sentAt, reason: '$timestamp');
      final local = sentAt.toLocal();
      String pad(int value) => value.toString().padLeft(2, '0');
      expect(message.timeFormatted,
          '${pad(local.month)}-${pad(local.day)} ${pad(local.hour)}:${pad(local.minute)}');
    }
  });

  test('invalid or missing history timestamps never display the current time',
      () {
    final message = ChatMessage.fromRawMap({
      'timestamp': 'Infinity',
      'created_at': sentAt.toIso8601String(),
    });
    expect(message.createdAt, sentAt);
    for (final timestamp in [null, 'invalid', double.nan, 1e50]) {
      final message = ChatMessage.fromRawMap({'timestamp': timestamp});
      expect(message.createdAt, isNull);
      expect(message.timeFormatted, isNull);
    }
  });

  test('cache retains verified timestamps and hides legacy timestamps', () {
    final message = ChatMessage.fromRawMap({'timestamp': epochMs});
    expect(ChatMessage.fromJson(message.toJson()).createdAt, sentAt);

    final legacy = ChatMessage.fromJson({
      'content': 'previously cached message',
      'createdAt': DateTime.now().toIso8601String(),
    });
    expect(legacy.content, 'previously cached message');
    expect(legacy.timeFormatted, isNull);
    expect(ChatMessage.fromJson(legacy.toJson()).timeFormatted, isNull);
  });

  test('cached unsent messages retain structured image receipts for retry', () {
    final message = ChatMessage.user('check screenshot')
      ..delivery = ChatDelivery.notSent
      ..retryText = 'check screenshot'
      ..retryImages = const [
        ChatImageAttachment(path: '/gateway/uploads/test.jpg', mime: 'image/jpeg'),
      ];
    final restored = ChatMessage.fromJson(message.toJson());
    expect(restored.retryText, 'check screenshot');
    expect(restored.retryImages.single.toJson(), message.retryImages.single.toJson());
    expect(ChatMessage.fromJson({
      'delivery': 'notSent',
      'retryText': 'old message',
    }).retryImages, isEmpty);
  });

}
