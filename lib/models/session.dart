import 'hermes_timestamp.dart';

class HermesSession {
  final String id;
  final String title;
  final String preview;
  final DateTime updatedAt;

  HermesSession({
    required this.id,
    required this.title,
    this.preview = '',
    required this.updatedAt,
  });

  factory HermesSession.fromJson(Map<String, dynamic> json) {
    final rawUpdatedAt = json['updated_at'] ??
        json['last_active'] ??
        json['session_started'] ??
        json['started_at'];
    return HermesSession(
      id: (json['id'] ?? json['session_id'])?.toString() ?? '',
      title: json['title']?.toString() ?? '新会话',
      preview: (json['preview'] ?? json['snippet'])?.toString() ?? '',
      updatedAt: parseHermesTimestamp(rawUpdatedAt) ?? DateTime.now(),
    );
  }
}
