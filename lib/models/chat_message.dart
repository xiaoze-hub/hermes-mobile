import 'dart:convert';

import 'hermes_timestamp.dart';

enum MessageRole { user, assistant, system }

enum ChatDelivery { sending, sent, notSent, unconfirmed }

enum ToolCategory { bash, python, web, io, subagent, cron, daemon, system }

class ToolCallInfo {
  final String id;
  final String name;
  final String arguments;
  final String? result;
  final bool isRunning;
  final bool hasFailed;
  final DateTime startedAt;

  ToolCallInfo({
    required this.id,
    required this.name,
    required this.arguments,
    this.result,
    this.isRunning = false,
    this.hasFailed = false,
    DateTime? startedAt,
  }) : startedAt = startedAt ?? DateTime.now();

  ToolCallInfo copyWith({
    String? result,
    bool? isRunning,
    bool? hasFailed,
    DateTime? startedAt,
  }) {
    return ToolCallInfo(
      id: id,
      name: name,
      arguments: arguments,
      result: result ?? this.result,
      isRunning: isRunning ?? this.isRunning,
      hasFailed: hasFailed ?? this.hasFailed,
      startedAt: startedAt ?? this.startedAt,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'arguments': arguments,
        'result': result,
        'isRunning': false,
        if (hasFailed) 'hasFailed': true,
        'startedAt': startedAt.toIso8601String(),
      };

  factory ToolCallInfo.fromJson(Map<String, dynamic> map) => ToolCallInfo(
        id: map['id']?.toString() ?? '',
        name: map['name']?.toString() ?? 'tool',
        arguments: map['arguments']?.toString() ?? '',
        result: map['result']?.toString(),
        isRunning: false,
        hasFailed: map['hasFailed'] == true,
        startedAt: map['startedAt'] != null
            ? DateTime.tryParse(map['startedAt'].toString())
            : null,
      );

  ToolCategory get category {
    final lower = name.toLowerCase();
    if (lower.contains('subagent') ||
        lower.contains('delegate') ||
        lower.contains('spawn') ||
        lower.contains('child_agent')) {
      return ToolCategory.subagent;
    }
    if (lower.contains('cron') ||
        lower.contains('schedule') ||
        lower.contains('timer')) {
      return ToolCategory.cron;
    }
    if (lower.contains('daemon') ||
        lower.contains('background') ||
        _isBackgroundCommand(arguments)) {
      return ToolCategory.daemon;
    }
    if (lower.contains('bash') ||
        lower.contains('shell') ||
        lower.contains('exec') ||
        lower.contains('cmd')) {
      return ToolCategory.bash;
    }
    if (lower.contains('python') || lower.contains('code')) {
      return ToolCategory.python;
    }
    if (lower.contains('search') || lower.contains('web')) {
      return ToolCategory.web;
    }
    if (lower.contains('file') ||
        lower.contains('read') ||
        lower.contains('write')) {
      return ToolCategory.io;
    }
    return ToolCategory.system;
  }

  static bool _isBackgroundCommand(String args) {
    if (args.isEmpty) return false;
    final trimmed = args.trim();
    if (trimmed.endsWith('&') || trimmed.contains('& ') || trimmed.contains('nohup ') || trimmed.contains('disown') || trimmed.contains('tmux') || trimmed.contains('screen')) {
      return true;
    }
    try {
      final decoded = jsonDecode(args);
      if (decoded is Map) {
        final cmd = (decoded['command'] ?? decoded['cmd'] ?? decoded['script'] ?? '').toString();
        if (cmd.trim().endsWith('&') || cmd.contains('& ') || cmd.contains('nohup') || cmd.contains('tmux') || cmd.contains('screen')) {
          return true;
        }
      }
    } catch (_) {}
    return false;
  }

  bool get isDiff {
    final text = (result ?? '').isNotEmpty ? result! : arguments;
    return text.contains('diff --git') ||
        text.contains('--- a/') ||
        text.contains('+++ b/') ||
        RegExp(r'@@ -\d+,\d+ \+\d+,\d+ @@').hasMatch(text);
  }

  String get subagentRole {
    try {
      final decoded = jsonDecode(arguments);
      if (decoded is Map) {
        return (decoded['role'] ??
                decoded['name'] ??
                decoded['agent'] ??
                '子智能体')
            .toString();
      }
    } catch (_) {}
    return '协同子智能体';
  }

  String get subagentPrompt {
    try {
      final decoded = jsonDecode(arguments);
      if (decoded is Map) {
        return (decoded['prompt'] ??
                decoded['instruction'] ??
                decoded['task'] ??
                '')
            .toString();
      }
    } catch (_) {}
    return arguments;
  }

  String get cronSchedule {
    try {
      final decoded = jsonDecode(arguments);
      if (decoded is Map) {
        return (decoded['schedule'] ?? decoded['cron'] ?? '').toString();
      }
    } catch (_) {}
    return '';
  }

  String get elapsedFormatted {
    final diff = DateTime.now().difference(startedAt);
    final m = diff.inMinutes.toString().padLeft(2, '0');
    final s = (diff.inSeconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  String get humanCategoryName {
    switch (category) {
      case ToolCategory.bash:
        return '终端命令';
      case ToolCategory.daemon:
        return '后台进程';
      case ToolCategory.python:
        return 'Python';
      case ToolCategory.web:
        return '网络检索';
      case ToolCategory.io:
        return '文件读写';
      case ToolCategory.subagent:
        return '子特工';
      case ToolCategory.cron:
        return '定时任务';
      case ToolCategory.system:
        return '系统服务';
    }
  }

  String get humanActionSummary {
    if (category == ToolCategory.subagent) {
      return '协同特工: $subagentRole';
    }
    if (category == ToolCategory.cron && cronSchedule.isNotEmpty) {
      return '定时巡检: $cronSchedule';
    }
    if (arguments.trim().isEmpty) {
      return name;
    }
    try {
      final decoded = jsonDecode(arguments);
      if (decoded is Map) {
        if (decoded.containsKey('command') && decoded['command'] != null) {
          final cmd = decoded['command'].toString().trim();
          return cmd.startsWith('\$') ? cmd : '\$ $cmd';
        }
        if (decoded.containsKey('cmd') && decoded['cmd'] != null) {
          final cmd = decoded['cmd'].toString().trim();
          return cmd.startsWith('\$') ? cmd : '\$ $cmd';
        }
        if (decoded.containsKey('query') && decoded['query'] != null) {
          return '检索: "${decoded['query']}"';
        }
        if (decoded.containsKey('path') && decoded['path'] != null) {
          return '路径: ${decoded['path']}';
        }
        if (decoded.containsKey('file') && decoded['file'] != null) {
          return '文件: ${decoded['file']}';
        }
        if (decoded.containsKey('prompt') && decoded['prompt'] != null) {
          return decoded['prompt'].toString();
        }
      }
    } catch (_) {}
    final trimmed = arguments.trim();
    if (trimmed.startsWith('{') && trimmed.endsWith('}')) {
      return name;
    }
    return trimmed;
  }
}

class InflightTaskInfo {
  final String id;
  final String name;
  final ToolCategory category;
  final String detail;
  final DateTime startedAt;
  final List<String> logs;
  bool isCompleted;

  InflightTaskInfo({
    required this.id,
    required this.name,
    required this.category,
    required this.detail,
    DateTime? startedAt,
    List<String>? logs,
    this.isCompleted = false,
  })  : startedAt = startedAt ?? DateTime.now(),
        logs = logs ?? [];

  String get elapsedFormatted {
    final diff = DateTime.now().difference(startedAt);
    final m = diff.inMinutes.toString().padLeft(2, '0');
    final s = (diff.inSeconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }
}

class ChatImageAttachment {
  const ChatImageAttachment({required this.path, required this.mime});

  final String path;
  final String mime;

  static ChatImageAttachment? tryParse(Object? receipt, {String? fallbackMime}) {
    if (receipt is! Map) return null;
    final path = receipt['path'];
    final mime = receipt['mime'] ?? fallbackMime;
    if (path is! String || path.trim().isEmpty ||
        mime is! String || !mime.startsWith('image/') || mime.length <= 6) {
      return null;
    }
    return ChatImageAttachment(path: path, mime: mime);
  }

  Map<String, String> toJson() => {'path': path, 'mime': mime};
}

class ChatMessage {
  final String id;
  final MessageRole role;
  String content;
  String thinking;
  final List<String> attachments;
  List<ToolCallInfo> toolCalls;
  bool isStreaming;
  final DateTime? createdAt;
  ChatDelivery? delivery;
  String? retryText;
  String? deliveryDiagnostic;
  List<ChatImageAttachment> retryImages;

  ChatMessage({
    required this.id,
    required this.role,
    this.content = '',
    this.thinking = '',
    List<String> attachments = const [],
    List<ToolCallInfo>? toolCalls,
    this.isStreaming = false,
    this.createdAt,
    this.delivery,
    this.retryText,
    this.deliveryDiagnostic,
    this.retryImages = const [],
  })  : attachments = List.unmodifiable(attachments),
        toolCalls = toolCalls ?? [];

  factory ChatMessage.user(String content,
      {List<String> attachments = const []}) {
    return ChatMessage(
      id: DateTime.now().millisecondsSinceEpoch.toString(),
      role: MessageRole.user,
      content: content,
      attachments: attachments,
      createdAt: DateTime.now(),
    );
  }

  factory ChatMessage.assistant({
    String id = '',
    bool isStreaming = true,
    DateTime? createdAt,
  }) {
    return ChatMessage(
      id: id.isNotEmpty ? id : DateTime.now().millisecondsSinceEpoch.toString(),
      role: MessageRole.assistant,
      isStreaming: isStreaming,
      createdAt: createdAt,
    );
  }

  static ChatMessage fromRawMap(Map<String, dynamic> raw) {
    final rawRole = (raw['role'] ?? 'assistant').toString().toLowerCase();
    MessageRole role = MessageRole.assistant;
    if (rawRole == 'user') {
      role = MessageRole.user;
    } else if (rawRole == 'system') {
      role = MessageRole.system;
    }

    // 提取正文内容
    String content = '';
    final rawContent =
        raw['content'] ?? raw['text'] ?? raw['message'] ?? raw['body'];
    if (rawContent is String) {
      content = rawContent;
    } else if (rawContent is List) {
      for (final item in rawContent) {
        if (item is Map) {
          if (item['type'] == 'text' && item['text'] != null) {
            content += item['text'].toString();
          } else if (item['text'] != null) {
            content += item['text'].toString();
          }
        } else if (item is String) {
          content += item;
        }
      }
    } else if (rawContent != null) {
      content = rawContent.toString();
    }

    // 提取思考推导过程 (thinking / thought / reasoning_content / XML tags)
    String thinking = (raw['thinking'] ??
            raw['thought'] ??
            raw['reasoning_content'] ??
            '')
        .toString();
    final thoughtRegex = RegExp(
        r'<(?:thought|thinking)>([\s\S]*?)<\/(?:thought|thinking)>',
        caseSensitive: false);
    final match = thoughtRegex.firstMatch(content);
    if (match != null) {
      if (thinking.isEmpty) {
        thinking = match.group(1)?.trim() ?? '';
      }
      content = content.replaceFirst(match.group(0)!, '').trim();
    }

    // 提取工具调用
    List<ToolCallInfo> toolCalls = [];
    if (raw['tool_calls'] is List) {
      for (final tc in raw['tool_calls']) {
        if (tc is Map) {
          final rawId = tc['id']?.toString().trim() ?? '';
          final id = rawId.isNotEmpty
              ? rawId
              : 'tool-${raw['id'] ?? DateTime.now().microsecondsSinceEpoch}-${toolCalls.length}';
          String name = '';
          String args = '';
          if (tc['function'] is Map) {
            name = tc['function']['name']?.toString() ?? '';
            final rawArgs = tc['function']['arguments'];
            args = rawArgs is String ? rawArgs : jsonEncode(rawArgs ?? {});
          } else {
            name = tc['name']?.toString() ?? '';
            final rawArgs = tc['arguments'] ?? tc['params'];
            args = rawArgs is String ? rawArgs : jsonEncode(rawArgs ?? {});
          }
          final result = tc['result'] ?? tc['output'];
          toolCalls.add(ToolCallInfo(
            id: id,
            name: name.isNotEmpty ? name : 'tool',
            arguments: args,
            result: result?.toString(),
            isRunning: false,
            hasFailed: tc['is_error'] == true,
          ));
        }
      }
    }

    // 若当前条目本身是 tool 角色
    if (rawRole == 'tool') {
      toolCalls.add(ToolCallInfo(
        id: raw['tool_call_id']?.toString() ??
            raw['id']?.toString() ??
            'tool-result-${DateTime.now().microsecondsSinceEpoch}',
        name: raw['name']?.toString() ?? 'tool_output',
        arguments: '',
        result: content,
        isRunning: false,
        hasFailed: raw['is_error'] == true,
      ));
      content = '';
    }

    return ChatMessage(
      id: raw['id']?.toString() ??
          DateTime.now().millisecondsSinceEpoch.toString(),
      role: role,
      content: content,
      thinking: thinking,
      toolCalls: toolCalls,
      isStreaming: false,
      createdAt: parseHermesTimestamp(raw['timestamp']) ??
          parseHermesTimestamp(raw['created_at']),
    );
  }

  String? get timeFormatted {
    final local = createdAt?.toLocal();
    if (local == null) return null;
    final now = DateTime.now();
    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');
    if (local.year == now.year &&
        local.month == now.month &&
        local.day == now.day) {
      return '$hh:$mm';
    }
    final mo = local.month.toString().padLeft(2, '0');
    final dd = local.day.toString().padLeft(2, '0');
    return '$mo-$dd $hh:$mm';
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'role': role.name,
        'content': content,
        'thinking': thinking,
        'attachments': attachments,
        'toolCalls': toolCalls.map((t) => t.toJson()).toList(),
        'timestamp': createdAt?.toUtc().toIso8601String(),
        if (delivery != null) 'delivery': delivery!.name,
        if (deliveryDiagnostic != null) 'deliveryDiagnostic': deliveryDiagnostic,
        if (delivery == ChatDelivery.notSent) 'retryText': retryText,
        if (delivery == ChatDelivery.notSent && retryImages.isNotEmpty)
          'retryImages': retryImages.map((image) => image.toJson()).toList(),
      };

  factory ChatMessage.fromJson(Map<String, dynamic> map) {
    final roleName = map['role']?.toString() ?? 'assistant';
    final role = MessageRole.values.firstWhere(
      (r) => r.name == roleName,
      orElse: () => MessageRole.assistant,
    );
    final rawAttachments = map['attachments'];
    final attachments = rawAttachments is List
        ? rawAttachments.map((e) => e.toString()).toList()
        : const <String>[];
    final rawTools = map['toolCalls'];
    final tools = rawTools is List
        ? rawTools
            .whereType<Map>()
            .map((e) => ToolCallInfo.fromJson(Map<String, dynamic>.from(e)))
            .toList()
        : <ToolCallInfo>[];
    final delivery = ChatDelivery.values.asNameMap()[map['delivery']];
    final retryImages = map['retryImages'];
    return ChatMessage(
      id: map['id']?.toString() ??
          DateTime.now().millisecondsSinceEpoch.toString(),
      role: role,
      content: map['content']?.toString() ?? '',
      thinking: map['thinking']?.toString() ?? '',
      attachments: attachments,
      toolCalls: tools,
      isStreaming: false,
      // Older cached createdAt values could be the time the chat was opened.
      createdAt: parseHermesTimestamp(map['timestamp']),
      delivery: delivery == ChatDelivery.sending ? ChatDelivery.unconfirmed : delivery,
      retryText: delivery == ChatDelivery.notSent ? map['retryText']?.toString() : null,
      deliveryDiagnostic: map['deliveryDiagnostic'] as String?,
      retryImages: delivery == ChatDelivery.notSent && retryImages is List
          ? retryImages
              .map(ChatImageAttachment.tryParse)
              .whereType<ChatImageAttachment>()
              .toList()
          : const [],
    );
  }
}
