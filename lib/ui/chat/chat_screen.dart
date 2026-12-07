import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:scroll_to_index/scroll_to_index.dart';
import '../../core/storage.dart';
import '../../core/theme.dart';
import '../../models/chat_message.dart';
import '../../models/session.dart';
import '../../services/hermes_gateway_service.dart';
import '../settings/model_picker_sheet.dart';
import '../sessions/session_drawer.dart';
import '../hermes_sheet.dart';
import 'chat_reply_reader.dart';
import 'chat_search_sheet.dart';
import 'chat_conversation_layout.dart';
import 'chat_stream_buffer.dart';
import 'chat_input_bar.dart';
import 'thinking_bubble.dart';
import 'tool_card.dart';
import 'active_tasks_banner.dart';
import 'context_meter_chip.dart';
import 'session_tab_strip.dart';
import 'workspace_rail_drawer.dart';
import 'markdown_code_builder.dart';
import '../settings/system_settings_screen.dart';
import 'live_voice_screen.dart';
import '../projects/projects_kanban_screen.dart';
import '../settings/usage_spend_screen.dart';


class ChatScreen extends StatefulWidget {
  final HermesGatewayService gatewayService;

  const ChatScreen({super.key, required this.gatewayService});

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  final List<ChatMessage> _messages = [];
  final _localDelivery = <String, List<ChatMessage>>{};
  bool _recoverAfterDisconnect = false;
  var _scrollController = AutoScrollController(keepScrollOffset: false);
  AutoScrollController? _searchJumpController;
  final HermesStorage _storage = HermesStorage();

  late String _storageScope = _currentGatewayScope;

  String get _currentGatewayScope => gatewayStorageScope(
        widget.gatewayService.serverUrl, widget.gatewayService.token);

  void _resetForGatewayChange() {
    final newScope = _currentGatewayScope;
    if (_storageScope == newScope || !mounted) return;
    _streamBuffer.clear();
    setState(() {
      _storageScope = newScope;
      _historyRequest++;
      _activeSession = null;
      _openTabs.clear();
      _messages.clear();
      _localDelivery.clear();
      _recoverAfterDisconnect = false;
      _readingPositions.clear();
      _loadedDrafts.clear();
      _drafts.clear();
      _draftAttachments.clear();
      _draftWrites.clear();
      _replyQuotes.clear();
      _imageAttachmentBytes.clear();
      _approvals.clear();
      _receivedApprovalIds.clear();
      _activeTasks.clear();
      _taskHistory.clear();
      _currentModel = '';
      _loadingHistory = true;
      _loadHistoryError = null;
      _historyOffset = 0;
      _hasOlder = false;
      _followLatest = true;
    });
  }

  HermesSession? _activeSession;
  final List<HermesSession> _openTabs = [];
  bool _tabStripEnabled = true;
  bool _showHistoryPanel = true;
  ConnectionStatus _connectionStatus = ConnectionStatus.disconnected;
  bool _loadingHistory = false;
  String? _loadHistoryError;
  bool _loadingOlder = false;
  bool _hasOlder = false;
  bool _followLatest = true;
  bool _sessionSearchOpen = false;
  ChatMessage? _searchTarget;
  int _historyRequest = 0;
  int _historyOffset = 0;
  bool _refreshWhenFollowing = false;
  final _readingPositions = <String, ({
    double offset,
    List<ChatMessage> messages,
    int historyOffset,
    bool hasOlder,
  })>{};

  String _currentModel = '';
  final List<Map<String, dynamic>> _approvals = [];
  final Set<String> _receivedApprovalIds = {};
  final List<InflightTaskInfo> _activeTasks = [];
  final List<InflightTaskInfo> _taskHistory = [];
  int _lastSentPromptChars = 0;

  final Set<String> _loadedDrafts = {};
  final Map<String, String> _drafts = {};
  final Map<String, List<ChatPickedFile>> _draftAttachments = {};
  final Map<String, Future<void>> _draftWrites = {};
  final Map<String, String> _replyQuotes = {};
  final Map<String, Uint8List> _imageAttachmentBytes = {};

  late final _streamBuffer = ChatStreamBuffer(_applyStreamChunks);

  StreamSubscription? _statusSub;
  StreamSubscription? _streamSub;

  bool get _isCurrentlyStreaming {
    return _messages.isNotEmpty &&
        _messages.last.role == MessageRole.assistant &&
        _messages.last.isStreaming;
  }

  @override
  void initState() {
    super.initState();
    _initConnectionAndSession();
  }

  void _initConnectionAndSession() {
    _statusSub = widget.gatewayService.statusStream.listen((status) {
      if (!mounted) return;
      if (status == ConnectionStatus.reconnecting) _streamBuffer.flush();
      setState(() {
        _connectionStatus = status;
        if (status == ConnectionStatus.reconnecting) {
          _recoverAfterDisconnect = true;
          for (final message in _messages.where((message) => message.isStreaming)) {
            message.isStreaming = false;
          }
          _messages.removeWhere((message) => message.role == MessageRole.assistant &&
              message.content.isEmpty && message.thinking.isEmpty && message.toolCalls.isEmpty);
        }
      });
      final session = _activeSession;
      if (_recoverAfterDisconnect && status == ConnectionStatus.connected && session != null) {
        _recoverAfterDisconnect = false;
        unawaited(_loadSessionHistory(session.id));
      }
    });

    _streamSub = widget.gatewayService.streamEvents.listen(_handleStreamEvent);

    _loadOrRestoreSession();
    _loadCurrentModel();
    _storage.getTabStripEnabled().then((v) {
      if (mounted) setState(() => _tabStripEnabled = v);
    });
    _checkNotificationPermissionOnStart();
  }

  Future<void> _checkNotificationPermissionOnStart() async {
    try {
      final enabled = await _storage.getNotificationsEnabled();
      if (enabled) {
        await const MethodChannel('com.hermes.mobile/files')
            .invokeMethod<void>('requestNotificationPermission');
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    _streamBuffer.clear();
    _statusSub?.cancel();
    _streamSub?.cancel();
    _scrollController.dispose();
    super.dispose();
  }

  // ==========================================
  // 模型与节点切换
  // ==========================================
  Future<void> _loadCurrentModel() async {
    final scope = _storageScope;
    try {
      final info = await widget.gatewayService.getModelInfo();
      if (!mounted || scope != _storageScope) return;
      setState(() {
        _currentModel = [
          info['provider']?.toString(),
          info['model']?.toString(),
        ].where((part) => part != null && part.isNotEmpty).join('/');
      });
    } catch (_) {
      // Model info is optional
    }
  }

  Future<void> _showModelPicker() async {
    final selected = await ModelPickerSheet.show(
      context,
      gateway: widget.gatewayService,
      currentModel: _currentModel,
    );
    if (selected == null || !mounted) return;

    try {
      await widget.gatewayService.setModel(
        provider: selected.provider,
        model: selected.id,
      );
      await _loadCurrentModel();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('已切换执行模型为: ${selected.label}')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('模型切换失败: $e')),
        );
      }
    }
  }

  // ==========================================
  // 会话与草稿管理
  // ==========================================
  Future<void> _loadOrRestoreSession() async {
    _resetForGatewayChange();
    final scope = _storageScope;
    try {
      final sessions = await widget.gatewayService.getSessions();
      final savedTabIds = await _storage.getOpenTabSessionIds(scope);
      if (!mounted || scope != _storageScope) return;

      if (savedTabIds.isNotEmpty && sessions.isNotEmpty) {
        _openTabs.clear();
        for (final id in savedTabIds) {
          for (final s in sessions) {
            if (s.id == id) {
              _openTabs.add(s);
              break;
            }
          }
        }
      }

      if (sessions.isNotEmpty) {
        final lastId = await _storage.getLastSessionId(scope);
        if (!mounted || scope != _storageScope) return;
        final match = sessions.firstWhere((s) => s.id == lastId,
            orElse: () => _openTabs.isNotEmpty ? _openTabs.first : sessions.first);
        if (!_openTabs.any((t) => t.id == match.id)) {
          _openTabs.insert(0, match);
        }
        _switchSession(match);
      } else {
        _createNewSession();
      }
    } catch (_) {
      if (!mounted || scope != _storageScope) return;
      final fallback = HermesSession(id: 'default', title: '主指令会话', updatedAt: DateTime.now());
      _openTabs.clear();
      _openTabs.add(fallback);
      _switchSession(fallback);
    }
  }

  void _switchSession(HermesSession session) {
    final previousId = _activeSession?.id;
    if (previousId != null && previousId != session.id) {
      if (!_followLatest && _scrollController.hasClients) {
        _readingPositions[previousId] = (
          offset: _scrollController.offset,
          messages: List.of(_messages),
          historyOffset: _historyOffset,
          hasOlder: _hasOlder,
        );
      } else {
        _readingPositions.remove(previousId);
      }
    }
    final reading = _readingPositions.remove(session.id);
    if (previousId != session.id && identical(_searchJumpController, _scrollController)) {
      final previousController = _scrollController;
      _scrollController = AutoScrollController(keepScrollOffset: false);
      WidgetsBinding.instance.addPostFrameCallback((_) => previousController.dispose());
    }
    _streamBuffer.clear();
    setState(() {
      _activeSession = session;
      if (!_openTabs.any((t) => t.id == session.id)) {
        _openTabs.add(session);
      }
      _messages.clear();
      if (reading != null) _messages.addAll(reading.messages);
      _approvals.clear();
      _loadHistoryError = null;
      _loadingHistory = reading == null;
      _loadingOlder = false;
      _historyOffset = reading?.historyOffset ?? 0;
      _hasOlder = reading?.hasOlder ?? false;
      _followLatest = reading == null;
      _searchTarget = null;
      _refreshWhenFollowing = false;
    });

    if (reading != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted ||
            _activeSession?.id != session.id ||
            _followLatest ||
            !_scrollController.hasClients) return;
        final position = _scrollController.position;
        position.jumpTo(reading.offset
            .clamp(
              position.minScrollExtent,
              position.maxScrollExtent,
            )
            .toDouble());
      });
    }

    _storage.saveLastSessionId(_storageScope, session.id);
    _storage.saveOpenTabSessionIds(_storageScope, _openTabs.map((t) => t.id).toList());
    widget.gatewayService.connectWebSocket(session.id);
    _loadSessionHistory(session.id);

    // 加载会话草稿
    if (!_loadedDrafts.contains(session.id)) {
      final scope = _storageScope;
      _storage.loadDraft(scope, session.id).then((draft) {
        if (mounted && scope == _storageScope &&
            _activeSession?.id == session.id &&
            !_loadedDrafts.contains(session.id)) {
          setState(() {
            _loadedDrafts.add(session.id);
            if (draft != null && draft.isNotEmpty) {
              _drafts[session.id] = draft;
            }
          });
        }
      });
    }
  }

  void _closeTab(HermesSession session) {
    setState(() {
      _openTabs.removeWhere((t) => t.id == session.id);
      if (_activeSession?.id == session.id) {
        if (_openTabs.isNotEmpty) {
          _switchSession(_openTabs.last);
        } else {
          _createNewSession();
        }
      }
      _readingPositions.remove(session.id);
      _storage.saveOpenTabSessionIds(_storageScope, _openTabs.map((t) => t.id).toList());
    });
  }

  void _onSessionRenamed(HermesSession renamed) {
    setState(() {
      if (_activeSession?.id == renamed.id) {
        _activeSession = renamed;
      }
      final idx = _openTabs.indexWhere((t) => t.id == renamed.id);
      if (idx != -1) {
        _openTabs[idx] = renamed;
      }
    });
  }

  Future<void> _renameCurrentSession() async {
    final session = _activeSession;
    if (session == null) return;
    final controller = TextEditingController(text: session.title);
    final requestedTitle = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: context.hermes.surfaceElevated,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text('重命名当前会话',
            style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.bold,
                color: context.hermes.textMain)),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLength: 80,
          style: TextStyle(color: context.hermes.textMain),
          textInputAction: TextInputAction.done,
          decoration: const InputDecoration(
            labelText: '会话标题',
            hintText: '输入新标题...',
          ),
          onSubmitted: (value) => Navigator.of(dialogContext).pop(value.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.of(dialogContext).pop(controller.text.trim()),
            style: FilledButton.styleFrom(backgroundColor: context.hermes.primary),
            child: const Text('保存修改'),
          ),
        ],
      ),
    );
    controller.dispose();
    final title = requestedTitle?.trim();
    if (title == null || title.isEmpty || title == session.title || !mounted) {
      return;
    }

    try {
      await widget.gatewayService.renameSession(session.id, title);
      final updated = HermesSession(
        id: session.id,
        title: title,
        updatedAt: DateTime.now(),
      );
      if (mounted) {
        setState(() {
          _activeSession = updated;
          final idx = _openTabs.indexWhere((t) => t.id == session.id);
          if (idx != -1) _openTabs[idx] = updated;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('会话已重命名为「$title」'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('重命名失败: $e'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }

  void _exportCurrentSession() {
    final session = _activeSession;
    if (session == null || _messages.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('当前会话暂无消息可导出'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    final buffer = StringBuffer();
    buffer.writeln('# 会话记录: ${session.title}');
    buffer.writeln('导出时间: ${DateTime.now().toString().substring(0, 19)}');
    buffer.writeln('消息总数: ${_messages.length}');
    buffer.writeln('\n---\n');

    for (final msg in _messages) {
      final role = msg.role == MessageRole.user ? '👤 用户' : '🤖 Hermes Agent';
      buffer.writeln('### $role\n');
      if (msg.content.isNotEmpty) {
        buffer.writeln(msg.content);
        buffer.writeln();
      }
      if (msg.toolCalls.isNotEmpty) {
        for (final tc in msg.toolCalls) {
          buffer.writeln('> 🛠️ 工具调用: `${tc.name}`');
          if (tc.arguments.isNotEmpty) {
            buffer.writeln('> 参数: ${tc.arguments}');
          }
          if (tc.result != null && tc.result!.isNotEmpty) {
            buffer.writeln('>\n> 执行结果:');
            buffer.writeln('> ```');
            for (final line in tc.result!.split('\n')) {
              buffer.writeln('> $line');
            }
            buffer.writeln('> ```');
          }
          buffer.writeln();
        }
      }
      buffer.writeln('---\n');
    }

    Clipboard.setData(ClipboardData(text: buffer.toString()));
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('已将完整对话记录复制为 Markdown 格式'),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _clearCurrentMessages() async {
    if (_messages.isEmpty) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: context.hermes.surfaceElevated,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text('清空当前对话',
            style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.bold,
                color: context.hermes.textMain)),
        content: Text(
            '确定清空当前对话中的所有消息吗？\n（此操作只清理当前展示界面，不会删除服务端会话记录）',
            style: TextStyle(fontSize: 13, color: context.hermes.textMuted)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: FilledButton.styleFrom(backgroundColor: context.hermes.danger),
            child: const Text('确认清空'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      setState(() {
        _messages.clear();
        _historyRequest++;
        _historyOffset = 0;
        _hasOlder = false;
        _loadingOlder = false;
        _followLatest = true;
        _refreshWhenFollowing = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('当前对话消息已清空'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Future<void> _createNewSession() async {
    try {
      final newSession = await widget.gatewayService.createSession(title: '新任务指令');
      _switchSession(newSession);
    } catch (e) {
      final fallback = HermesSession(
        id: DateTime.now().millisecondsSinceEpoch.toString(),
        title: '新任务指令',
        updatedAt: DateTime.now(),
      );
      _switchSession(fallback);
    }
  }

  // ==========================================
  // 历史消息与翻页 (支持本地秒开缓存 Stale-While-Revalidate)
  // ==========================================
  List<ChatMessage> _parseHistory(List<Map<String, dynamic>> rows) {
    final messages = <ChatMessage>[];
    for (final row in rows) {
      final message = ChatMessage.fromRawMap(row);
      if (message.role == MessageRole.system &&
          message.content.trim().isEmpty) {
        continue;
      }

      if (row['role'] == 'tool' &&
          messages.isNotEmpty &&
          messages.last.role == MessageRole.assistant) {
        final toolId = row['tool_call_id']?.toString();
        final calls = messages.last.toolCalls;
        final index = calls.indexWhere((tool) => tool.id == toolId);
        if (index != -1) {
          calls[index] = calls[index].copyWith(
            result: row['content']?.toString() ?? '',
            isRunning: false,
            hasFailed: row['is_error'] == true || calls[index].hasFailed,
          );
          continue;
        }
      }
      messages.add(message);
    }
    return messages;
  }

  bool _isCurrentHistory(String sessionId, int request) =>
      mounted && _activeSession?.id == sessionId && _historyRequest == request;

  bool _needsDeliveryAttention(ChatMessage message) =>
      message.delivery == ChatDelivery.notSent ||
      message.delivery == ChatDelivery.unconfirmed ||
      message.delivery == ChatDelivery.sending;

  bool _confirmedInHistory(ChatMessage message, List<ChatMessage> history) {
    final sentAt = message.createdAt;
    if (sentAt == null || message.content.isEmpty) return false;
    return history.where((server) =>
        server.role == MessageRole.user &&
        server.content == message.content &&
        server.createdAt != null &&
        server.createdAt!.difference(sentAt).abs() <= const Duration(seconds: 30)
    ).length == 1;
  }

  Future<bool> _loadSessionHistory(String sessionId) async {
    final request = ++_historyRequest;
    _loadPendingApprovals();

    if (_messages.isEmpty) {
      final cached = await _storage.getCachedSessionMessages(_storageScope, sessionId);
      if (!_isCurrentHistory(sessionId, request)) return false;
      if (cached.isNotEmpty && _messages.isEmpty) {
        setState(() {
          _messages.addAll(cached);
          final local = _localDelivery.putIfAbsent(sessionId, () => []);
          for (final message in cached.where(_needsDeliveryAttention)) {
            if (!local.any((known) => known.id == message.id)) local.add(message);
          }
          _loadingHistory = false;
          _loadHistoryError = null;
        });
      } else if (_messages.isEmpty) {
        setState(() {
          _loadingHistory = true;
          _loadHistoryError = null;
        });
      }
    }

    final lastMessage = _messages.lastOrNull;
    final wasStreaming = _isCurrentlyStreaming;
    try {
      final rows = await widget.gatewayService.getSessionMessages(sessionId);
      if (!_isCurrentHistory(sessionId, request)) return false;

      final hasLiveEdits = wasStreaming || _isCurrentlyStreaming ||
          !identical(lastMessage, _messages.lastOrNull);
      if (_sessionSearchOpen || !_followLatest || (hasLiveEdits && _historyOffset > 0)) {
        setState(() {
          _loadingHistory = false;
          _refreshWhenFollowing = _sessionSearchOpen || !_followLatest;
        });
        return true;
      }

      final messages = _parseHistory(rows);
      final local = _localDelivery[sessionId];
      local?.removeWhere((message) =>
          message.delivery == ChatDelivery.unconfirmed &&
          _confirmedInHistory(message, messages));
      messages.addAll(local?.where(_needsDeliveryAttention) ?? const []);
      if (hasLiveEdits) {
        messages.addAll(_messages.where((message) => message.isStreaming));
      }
      setState(() {
        _messages
          ..clear()
          ..addAll(messages);
        _loadingOlder = false;
        _loadingHistory = false;
        _loadHistoryError = null;
        _historyOffset = rows.length;
        _hasOlder = rows.length >= 100;
      });
      unawaited(_storage
          .saveCachedSessionMessages(_storageScope, sessionId, messages)
          .catchError((_) {}));
      _scrollToBottom();
      return true;
    } catch (e) {
      if (!_isCurrentHistory(sessionId, request)) return false;
      setState(() {
        _loadingHistory = false;
        if (_messages.isEmpty) _loadHistoryError = '获取历史失败: $e';
      });
      return false;
    }
  }

  Future<bool> _loadOlder({bool notifyFailure = true}) async {
    final session = _activeSession;
    if (session == null || _loadingOlder || !_hasOlder || _messages.isEmpty) {
      return false;
    }

    final request = _historyRequest;
    setState(() => _loadingOlder = true);
    try {
      final rows = await widget.gatewayService.getSessionMessages(
        session.id,
        offset: _historyOffset,
      );
      if (!_isCurrentHistory(session.id, request)) return false;
      final messages = _parseHistory(rows);
      setState(() {
        _messages.insertAll(0, messages);
        _historyOffset += rows.length;
        _hasOlder = rows.length >= 100;
      });
      return true;
    } catch (_) {
      if (notifyFailure && mounted && _isCurrentHistory(session.id, request)) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('加载更早的消息失败，请重试')),
        );
      }
      return false;
    } finally {
      if (_isCurrentHistory(session.id, request)) {
        setState(() => _loadingOlder = false);
        _refreshAtLatestIfNeeded();
      }
    }
  }

  Future<void> _showChatSearch() async {
    final session = _activeSession?.id;
    final scope = _storageScope;
    if (_sessionSearchOpen || session == null || _messages.isEmpty) return;

    ChatSearchHistory history() => (
          messages: List.of(_messages),
          hasOlder: _hasOlder,
        );
    _sessionSearchOpen = true;
    final selected = await showHermesSheet<ChatMessage>(
      context,
      (_) => ChatSearchSheet(
        history: history(),
        loadOlder: () async {
          if (scope != _storageScope || _activeSession?.id != session) {
            return null;
          }
          return await _loadOlder(notifyFailure: false) ? history() : null;
        },
      ),
    );
    _sessionSearchOpen = false;
    if (!mounted || scope != _storageScope || _activeSession?.id != session) {
      return;
    }
    if (selected == null) {
      _refreshAtLatestIfNeeded();
      return;
    }

    setState(() {
      _searchTarget = selected;
      _followLatest = false;
    });
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted ||
        scope != _storageScope ||
        _activeSession?.id != session ||
        !_scrollController.hasClients) return;

    final row = _messages.indexOf(selected);
    if (row >= 0) {
      final controller = _scrollController;
      _searchJumpController = controller;
      try {
        await controller.scrollToIndex(
          _messages.length - 1 - row,
          preferPosition: AutoScrollPosition.middle,
        );
      } finally {
        if (identical(_searchJumpController, controller)) {
          _searchJumpController = null;
        }
      }
    }
  }

  // ==========================================
  // 锁屏/后台常驻保活通知 + 自动 Token 记账 + 子特工实时日志抽屉
  // ==========================================
  Future<void> _syncOngoingTaskNotification() async {
    try {
      final notify = await _storage.getNotificationsEnabled();
      if (!notify) return;

      if (_activeTasks.isNotEmpty || _isCurrentlyStreaming) {
        final sessionTitle = _activeSession?.title ?? 'Hermes Agent';
        final primaryTask = _activeTasks.isNotEmpty
            ? '${_activeTasks.first.name}: ${_activeTasks.first.detail}'
            : '正在流式推理与生成回复...';
        await const MethodChannel('com.hermes.mobile/files')
            .invokeMethod<void>('startOngoingTaskNotification', {
          'title': '⚡ $sessionTitle · 后台运行中',
          'content': primaryTask.length > 90
              ? '${primaryTask.substring(0, 90)}...'
              : primaryTask,
        });
      } else {
        await const MethodChannel('com.hermes.mobile/files')
            .invokeMethod<void>('stopOngoingTaskNotification');
      }
    } catch (_) {}
  }

  Future<void> _recordTurnTokenUsage(
    Map<String, dynamic> event,
    String assistantContent,
    String thinkingContent,
  ) async {
    try {
      final modelName =
          _currentModel.isEmpty ? 'hermes-default' : _currentModel;
      int promptTokens = 0;
      int completionTokens = 0;

      final usage = event['usage'];
      if (usage is Map) {
        promptTokens = ((usage['prompt_tokens'] ??
                    usage['input_tokens'] ??
                    0) as num)
            .toInt();
        completionTokens = ((usage['completion_tokens'] ??
                    usage['output_tokens'] ??
                    0) as num)
            .toInt();
      } else {
        if (event['prompt_tokens'] is num) {
          promptTokens = (event['prompt_tokens'] as num).toInt();
        }
        if (event['completion_tokens'] is num) {
          completionTokens = (event['completion_tokens'] as num).toInt();
        }
      }

      if (promptTokens <= 0) {
        promptTokens = (_lastSentPromptChars / 2.4).ceil().clamp(24, 128000);
      }
      if (completionTokens <= 0) {
        final outChars = assistantContent.length + thinkingContent.length;
        completionTokens = (outChars / 2.4).ceil().clamp(16, 128000);
      }

      await _storage.recordTokenUsage(modelName, promptTokens, completionTokens);
    } catch (_) {}
  }

  void _showSubagentSwarmInspector([InflightTaskInfo? focusTask]) {
    HapticFeedback.lightImpact();
    final items = _taskHistory.isNotEmpty
        ? _taskHistory
        : List<InflightTaskInfo>.from(_activeTasks);

    showModalBottomSheet(
      context: context,
      backgroundColor: context.hermes.surfaceElevated,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: SizedBox(
          height: MediaQuery.of(ctx).size.height * 0.72,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  margin: const EdgeInsets.symmetric(vertical: 12),
                  decoration: BoxDecoration(
                    color: context.hermes.borderSubtle,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 4),
                child: Row(
                  children: [
                    Icon(Icons.hub_rounded,
                        color: context.hermes.textMuted, size: 20),
                    const SizedBox(width: 8),
                    Text(
                      '子智能体与后台任务实时监控舱',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                        color: context.hermes.textMain,
                      ),
                    ),
                    const Spacer(),
                    if (_activeTasks.isNotEmpty)
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: context.hermes.danger,
                          side: BorderSide(
                              color: context.hermes.danger, width: 0.8),
                          visualDensity: VisualDensity.compact,
                        ),
                        onPressed: () {
                          Navigator.pop(ctx);
                          _stopGeneration();
                        },
                        icon: const Icon(Icons.stop_rounded, size: 14),
                        label: const Text('全部终止',
                            style: TextStyle(fontSize: 11.5)),
                      ),
                  ],
                ),
              ),
              Divider(color: context.hermes.borderSubtle, height: 16),
              Expanded(
                child: items.isEmpty
                    ? Center(
                        child: Text(
                          '当前会话暂无子智能体或后台进程记录',
                          style: TextStyle(
                              fontSize: 13, color: context.hermes.textDim),
                        ),
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
                        itemCount: items.length,
                        itemBuilder: (ctx, i) {
                          final task = items[i];
                          final isHighlighted =
                              focusTask != null && task.id == focusTask.id;
                          final statusColor = task.isCompleted
                              ? context.hermes.accent
                              : context.hermes.textMuted;

                          return Container(
                            margin: const EdgeInsets.only(bottom: 12),
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                              color: context.hermes.surface,
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: isHighlighted
                                    ? statusColor.withOpacity(0.6)
                                    : context.hermes.borderSubtle,
                                width: isHighlighted ? 1.3 : 1.0,
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 7, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: statusColor.withOpacity(0.14),
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Text(
                                        task.isCompleted ? '已完成' : '运行中',
                                        style: TextStyle(
                                          fontSize: 10.5,
                                          fontWeight: FontWeight.bold,
                                          color: statusColor,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        task.name,
                                        style: TextStyle(
                                          fontSize: 13.5,
                                          fontWeight: FontWeight.bold,
                                          color: context.hermes.textMain,
                                        ),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    Text(
                                      '耗时 ${task.elapsedFormatted}',
                                      style: TextStyle(
                                        fontFamily: 'monospace',
                                        fontSize: 11,
                                        color: context.hermes.textDim,
                                      ),
                                    ),
                                  ],
                                ),
                                if (task.detail.isNotEmpty) ...[
                                  const SizedBox(height: 6),
                                  Text(
                                    task.detail,
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: context.hermes.textMuted,
                                    ),
                                  ),
                                ],
                                if (task.logs.isNotEmpty) ...[
                                  const SizedBox(height: 8),
                                  Container(
                                    width: double.infinity,
                                    padding: const EdgeInsets.all(10),
                                    decoration: BoxDecoration(
                                      color: context.hermes.background,
                                      borderRadius: BorderRadius.circular(8),
                                      border: Border.all(
                                          color: context.hermes.borderSubtle),
                                    ),
                                    child: SelectableText(
                                      task.logs.join('\n'),
                                      style: TextStyle(
                                        fontFamily: 'monospace',
                                        fontSize: 11.5,
                                        color: context.hermes.textMain,
                                        height: 1.4,
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _notifyTaskCompleted([String? summary]) async {
    try {
      final haptic = await _storage.getHapticFeedbackEnabled();
      if (haptic) {
        const MethodChannel('com.hermes.mobile/files')
            .invokeMethod<void>('vibrate', {'durationMs': 120});
      }

      final notify = await _storage.getNotificationsEnabled();
      if (notify) {
        final sessionTitle = _activeSession?.title ?? 'Hermes 特工';
        final contentText = (summary != null && summary.trim().isNotEmpty)
            ? summary.trim()
            : '后台指令与任务已全部执行完毕。';
        const MethodChannel('com.hermes.mobile/files').invokeMethod<void>('showNotification', {
          'title': '✅ $sessionTitle · 任务执行完成',
          'content': contentText,
          'id': DateTime.now().millisecondsSinceEpoch % 100000 + 1000,
        });
      }
    } catch (_) {}
  }

  String _extractSummary(String content) {
    if (content.trim().isEmpty) return '后台指令与协同任务已全部执行完毕。';
    final clean = content
        .replaceAll(RegExp(r'[#*`_~>]'), '')
        .split('\n')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .join(' ');
    if (clean.length > 150) {
      return '${clean.substring(0, 147)}...';
    }
    return clean.isEmpty ? '后台指令与协同任务已全部执行完毕。' : clean;
  }

  void _notifyApprovalRequired(String command) async {
    try {
      final haptic = await _storage.getHapticFeedbackEnabled();
      if (haptic) {
        const MethodChannel('com.hermes.mobile/files')
            .invokeMethod<void>('vibrate', {'durationMs': 200});
      }
      final notify = await _storage.getNotificationsEnabled();
      if (notify) {
        const MethodChannel('com.hermes.mobile/files').invokeMethod<void>('showNotification', {
          'title': '⚠️ Hermes 正在请求特权执行确认',
          'content': command,
          'id': 2001,
        });
      }
    } catch (_) {}
  }

  // 特工指令流式与权限审批
  // ==========================================
  Future<void> _loadPendingApprovals() async {
    final id = _activeSession?.id;
    final scope = _storageScope;
    if (id == null || !widget.gatewayService.supportsJsonRpc) return;
    try {
      final items = await widget.gatewayService.getPendingApprovals(id);
      if (mounted && scope == _storageScope && _activeSession?.id == id) {
        setState(() {
          _approvals.clear();
          _approvals.addAll(items);
        });
        for (final item in items) {
          final requestId = item['request_id']?.toString() ?? '';
          if (requestId.isNotEmpty && _receivedApprovalIds.add(requestId)) {
            widget.gatewayService.callRpc('approval.received', {
              'session_id': id,
              'request_id': requestId,
            }).catchError((_) {});
          }
        }
      }
    } catch (_) {}
  }

  Future<void> _respondApproval(Map<String, dynamic> approval, String choice) async {
    final sessionId = _activeSession?.id;
    if (sessionId == null) return;
    try {
      await widget.gatewayService.respondApproval(
        sessionId,
        approval['request_id']?.toString() ?? '',
        choice,
      );
      if (mounted) {
        setState(() => _approvals.remove(approval));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('审批提交失败: $e')));
      }
    }
  }

  void _handleStreamEvent(Map<String, dynamic> event) {
    final type = event['type']?.toString();
    final sessionId = event['chat_session_id'];
    if (!mounted || (sessionId != null && sessionId != _activeSession?.id)) return;

    // 1. 处理恢复快照 (后台任务运行感知)
    if (type == 'resume_snapshot') {
      final inflight = event['inflight'];
      if (inflight is Map) {
        final taskName = (inflight['name'] ?? inflight['tool'] ?? inflight['task'] ?? '后台运行任务').toString();
        final detail = (inflight['command'] ?? inflight['prompt'] ?? inflight['detail'] ?? '').toString();
        final lower = taskName.toLowerCase() + detail.toLowerCase();
        ToolCategory cat = ToolCategory.system;
        if (lower.contains('subagent') || lower.contains('delegate')) {
          cat = ToolCategory.subagent;
        } else if (lower.contains('cron') || lower.contains('schedule')) {
          cat = ToolCategory.cron;
        } else if (lower.contains('nohup') || lower.contains('&') || lower.contains('daemon')) {
          cat = ToolCategory.daemon;
        }

        setState(() {
          _activeTasks.clear();
          _activeTasks.add(InflightTaskInfo(
            id: inflight['task_id']?.toString() ?? 'resumed_task',
            name: taskName,
            category: cat,
            detail: detail,
          ));

          // 若历史记录未挂起流式占位，新增占位以便增量流式呈现
          if (_messages.isEmpty || !_messages.last.isStreaming) {
            _messages.add(ChatMessage.assistant()
              ..content = inflight['assistant']?.toString() ?? '');
          }
        });
      }
      return;
    }

    // 2. 处理安全审批流式通知与震动提示
    if (type == 'approval.requested') {
      _loadPendingApprovals();
      final cmd = (event['command'] ?? event['description'] ?? 'Hermes 特权命令').toString();
      _notifyApprovalRequired(cmd);
      return;
    } else if (type == 'approval.resolved') {
      final reqId = event['request_id']?.toString();
      if (reqId != null) {
        setState(() => _approvals.removeWhere((a) => a['request_id']?.toString() == reqId));
      }
      return;
    }

    // 3. 处理子智能体独立流式事件 (并记录到子智能体实时日志池)
    if (type != null && type.startsWith('subagent.')) {
      final agentName = (event['agent'] ?? event['name'] ?? '子智能体').toString();
      final content = (event['content'] ?? event['text'] ?? event['prompt'] ?? '').toString();
      final taskId = 'subagent_$agentName';
      if (type == 'subagent.start') {
        final task = InflightTaskInfo(
          id: taskId,
          name: agentName,
          category: ToolCategory.subagent,
          detail: content,
          logs: ['[启动] 委派协同任务: $content'],
        );
        setState(() {
          _activeTasks.removeWhere((t) => t.id == taskId);
          _activeTasks.add(task);
          _taskHistory.removeWhere((t) => t.id == taskId);
          _taskHistory.insert(0, task);
        });
        _syncOngoingTaskNotification();
      } else if (type == 'subagent.complete') {
        setState(() {
          for (final t in _taskHistory.where((t) => t.id == taskId)) {
            if (content.isNotEmpty) t.logs.add('[完成] $content');
            t.isCompleted = true;
          }
          _activeTasks.removeWhere((t) => t.id == taskId);
        });
        _syncOngoingTaskNotification();
        _notifyTaskCompleted('子智能体 [$agentName] 协同任务已顺利完成。');
      } else {
        setState(() {
          for (final t in _taskHistory.where((t) => t.id == taskId)) {
            if (content.isNotEmpty) t.logs.add(content);
          }
        });
      }
      return;
    }

    // 4. 处理定时任务触发事件
    if (type != null && (type.startsWith('cron.') || type.startsWith('job.'))) {
      final jobName = (event['name'] ?? event['job_id'] ?? '定时任务').toString();
      final detail = (event['prompt'] ?? event['schedule'] ?? '').toString();
      final taskId = 'cron_$jobName';
      if (type.contains('trigger') || type.contains('start')) {
        final task = InflightTaskInfo(
          id: taskId,
          name: jobName,
          category: ToolCategory.cron,
          detail: detail,
          logs: ['[触发] 计划任务执行: $detail'],
        );
        setState(() {
          _activeTasks.removeWhere((t) => t.id == taskId);
          _activeTasks.add(task);
          _taskHistory.removeWhere((t) => t.id == taskId);
          _taskHistory.insert(0, task);
        });
        _syncOngoingTaskNotification();
      } else if (type.contains('complete') || type.contains('finish')) {
        setState(() {
          for (final t in _taskHistory.where((t) => t.id == taskId)) {
            t.logs.add('[完成] 计划任务已执行完毕');
            t.isCompleted = true;
          }
          _activeTasks.removeWhere((t) => t.id == taskId);
        });
        _syncOngoingTaskNotification();
        _notifyTaskCompleted('定时任务 [$jobName] 执行完毕。');
      }
      return;
    }

    // 5. 处理后台独立任务与进程完成事件
    if (type == 'task.completed' || type == 'background.completed' || type == 'process.completed') {
      final taskName = (event['name'] ?? event['task_id'] ?? event['command'] ?? '后台任务').toString();
      final resultSummary = (event['output'] ?? event['result'] ?? '已执行完成').toString();
      setState(() {
        for (final t in _taskHistory.where((t) => t.id == event['task_id']?.toString() || t.name == taskName)) {
          t.logs.add('[结果] $resultSummary');
          t.isCompleted = true;
        }
        _activeTasks.removeWhere((t) => t.id == event['task_id']?.toString() || t.name == taskName);
      });
      _syncOngoingTaskNotification();
      _notifyTaskCompleted('[$taskName] ${_extractSummary(resultSummary)}');
      return;
    }

    final isThought = type == 'thought' || type == 'thinking';
    if (isThought || type == 'content' || type == 'chunk') {
      _streamBuffer.add(event['content']?.toString() ?? '', isThought: isThought);
      return;
    }
    _streamBuffer.flush();

    setState(() {
      ChatMessage? currentAssistant;
      if (_messages.isNotEmpty && _messages.last.role == MessageRole.assistant && _messages.last.isStreaming) {
        currentAssistant = _messages.last;
      }

      if (type == 'tool_start') {
        final toolName = event['tool_name']?.toString() ?? '系统工具';
        final toolId = event['tool_id']?.toString() ?? DateTime.now().millisecondsSinceEpoch.toString();
        final args = event['arguments']?.toString() ?? '';
        final toolInfo = ToolCallInfo(
          id: toolId,
          name: toolName,
          arguments: args,
          isRunning: true,
        );
        currentAssistant?.toolCalls.add(toolInfo);

        final task = InflightTaskInfo(
          id: toolId,
          name: toolName,
          category: toolInfo.category,
          detail: toolInfo.humanActionSummary,
          logs: ['[调用] ${toolInfo.humanActionSummary}'],
        );
        _taskHistory.removeWhere((t) => t.id == toolId);
        _taskHistory.insert(0, task);
        if (_taskHistory.length > 20) _taskHistory.removeLast();

        if (toolInfo.category == ToolCategory.daemon ||
            toolInfo.category == ToolCategory.subagent ||
            toolInfo.category == ToolCategory.cron ||
            args.contains('&')) {
          _activeTasks.removeWhere((t) => t.id == toolId);
          _activeTasks.add(task);
        }
        _syncOngoingTaskNotification();
      } else if (type == 'tool_end') {
        final toolId = event['tool_id']?.toString();
        final result = event['result']?.toString() ?? '';
        final idx = currentAssistant?.toolCalls.indexWhere((t) => t.id == toolId) ?? -1;
        if (idx != -1 && currentAssistant != null) {
          currentAssistant.toolCalls[idx] = currentAssistant.toolCalls[idx].copyWith(
            result: result,
            isRunning: false,
            hasFailed: event['is_error'] == true,
          );
        }
        for (final t in _taskHistory.where((t) => t.id == toolId)) {
          if (result.isNotEmpty) {
            t.logs.add(result.length > 600 ? '${result.substring(0, 600)}...' : result);
          }
          t.isCompleted = true;
        }
        _activeTasks.removeWhere((t) => t.id == toolId);
        _syncOngoingTaskNotification();
      } else if (type == 'done' || type == 'message_end') {
        currentAssistant?.isStreaming = false;
        _activeTasks.clear();
        _syncOngoingTaskNotification();
        final rawContent = currentAssistant?.content ?? '';
        final rawThinking = currentAssistant?.thinking ?? '';
        final summary = _extractSummary(rawContent);
        _notifyTaskCompleted(summary);
        _recordTurnTokenUsage(event, rawContent, rawThinking);
        final activeId = _activeSession?.id;
        if (activeId != null) {
          _storage.saveCachedSessionMessages(_storageScope, activeId, _messages).catchError((_) {});
        }
      }
    });

    _scrollToBottom();
  }

  void _applyStreamChunks(String thought, String content) {
    if (!mounted) return;
    setState(() {
      if (_messages.isNotEmpty &&
          _messages.last.role == MessageRole.assistant &&
          _messages.last.isStreaming) {
        if (thought.isNotEmpty) _messages.last.thinking += thought;
        if (content.isNotEmpty) _messages.last.content += content;
      }
    });
    _scrollToBottom();
  }

  // ==========================================
  // 发送指令、附件上传与终止
  // ==========================================
  Future<List<String>> _uploadAttachments(String sessionId, List<ChatPickedFile> files) async {
    final refs = <String>[];
    for (final file in files) {
      final bytes = file.bytes;
      if (bytes.length > 15 * 1024 * 1024) {
        throw StateError('${file.name} 超过 15 MB 上传限制');
      }
      final ext = file.extension;
      if (['png', 'jpg', 'jpeg', 'gif', 'webp', 'heic'].contains(ext)) {
        _imageAttachmentBytes[file.name] = bytes;
      }
      final encoded = await compute(base64Encode, bytes);
      final dynamic result;

      if (ext == 'pdf') {
        result = await widget.gatewayService.attachPdf(
          sessionId: sessionId,
          name: file.name,
          base64: encoded,
        );
      } else if (['png', 'jpg', 'jpeg', 'gif', 'webp', 'heic'].contains(ext)) {
        result = await widget.gatewayService.attachImage(
          sessionId: sessionId,
          name: file.name,
          base64: encoded,
        );
      } else {
        final mime = ext == 'txt' ? 'text/plain' : 'application/octet-stream';
        result = await widget.gatewayService.attachFile(
          sessionId: sessionId,
          name: file.name,
          dataUrl: 'data:$mime;base64,$encoded',
        );
      }
      final reference = result is Map ? result['ref_text']?.toString() : null;
      if (reference == null || reference.trim().isEmpty) {
        throw StateError('网关未确认附件：${file.name}');
      }
      refs.add(reference);
    }
    return refs;
  }

  Future<bool> _sendMessageWithAttachments(String text, List<ChatPickedFile> attachments) async {
    final session = _activeSession;
    final scope = _storageScope;
    if (session == null) return false;

    List<String> refs = [];
    if (attachments.isNotEmpty) {
      try {
        refs = await _uploadAttachments(session.id, attachments);
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('附件上传失败: $e')));
        }
        return false;
      }
    }

    if (!mounted || scope != _storageScope || _activeSession?.id != session.id) return false;

    final names = attachments.map((f) => f.name).toList();
    final quote = _replyQuotes[session.id]?.trim();
    final baseText = text.trim().isEmpty && names.isNotEmpty ? '请查看并分析这些附件。' : text;
    final visibleText = (quote != null && quote.isNotEmpty)
        ? '> ${quote.replaceAll('\n', '\n> ')}\n\n$baseText'
        : baseText;
    final outgoingText = [
      visibleText,
      if (names.isNotEmpty) '附件: ${names.join('、')}',
      ...refs,
    ].where((part) => part.trim().isNotEmpty).join('\n\n');

    final message = ChatMessage.user(visibleText, attachments: names);
    setState(() => _replyQuotes.remove(session.id));
    await _submitMessage(session.id, message, outgoingText);
    return true;
  }

  Future<void> _retryMessage(ChatMessage message) async {
    final sessionId = _activeSession?.id;
    final text = message.retryText;
    final scope = _storageScope;
    if (sessionId == null || text == null ||
        message.delivery != ChatDelivery.notSent ||
        _connectionStatus != ConnectionStatus.connected) return;

    setState(() => message.delivery = ChatDelivery.sending);
    final synced = await _loadSessionHistory(sessionId);
    if (!mounted || scope != _storageScope) return;
    if (_activeSession?.id != sessionId || !synced ||
        _connectionStatus != ConnectionStatus.connected) {
      setState(() => message.delivery = ChatDelivery.notSent);
      if (_activeSession?.id == sessionId) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('同步失败，消息仍可重试')),
        );
      }
      return;
    }
    await _submitMessage(sessionId, message, text);
  }

  Future<void> _submitMessage(String sessionId, ChatMessage message, String text) async {
    final scope = _storageScope;
    final local = _localDelivery.putIfAbsent(sessionId, () => []);
    final placeholder = _isCurrentlyStreaming
        ? null
        : ChatMessage.assistant(createdAt: DateTime.now());

    setState(() {
      message.delivery = ChatDelivery.sending;
      message.retryText = null;
      _lastSentPromptChars = text.length;
      if (!local.contains(message)) local.add(message);
      if (!_messages.contains(message)) _messages.add(message);
      if (placeholder != null) _messages.add(placeholder);
    });
    _syncOngoingTaskNotification();
    _saveDeliveryCache(scope, sessionId);

    try {
      await widget.gatewayService.sendMessage(sessionId: sessionId, text: text);
      message.delivery = ChatDelivery.sent;
      local.remove(message);
    } catch (error) {
      final safe = error is ChatSendException && error.safeToRetry;
      message.delivery = safe ? ChatDelivery.notSent : ChatDelivery.unconfirmed;
      message.retryText = safe ? text : null;
      if (scope == _storageScope && _activeSession?.id == sessionId && placeholder != null) {
        if (placeholder.content.isEmpty && placeholder.thinking.isEmpty &&
            placeholder.toolCalls.isEmpty) {
          _messages.remove(placeholder);
        } else {
          placeholder.isStreaming = false;
        }
      }
    }

    if (mounted && scope == _storageScope && _activeSession?.id == sessionId) {
      setState(() {});
      _syncOngoingTaskNotification();
      _saveDeliveryCache(scope, sessionId);
      _scrollToBottom();
    }
  }

  void _saveDeliveryCache(String scope, String sessionId) {
    unawaited(_storage.saveCachedSessionMessages(scope, sessionId, List.of(_messages))
        .catchError((_) {}));
  }

  Future<void> _stopGeneration() async {
    final sessionId = _activeSession?.id;
    if (sessionId == null) return;
    try {
      await widget.gatewayService.interruptSession(sessionId);
      if (mounted) {
        setState(() {
          for (final msg in _messages.where((m) => m.isStreaming)) {
            msg.isStreaming = false;
          }
          _activeTasks.clear();
        });
        _syncOngoingTaskNotification();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('终止任务失败: $e')));
      }
    }
  }

  Future<void> _regenerateLastReply() async {
    if (_messages.isEmpty || _isCurrentlyStreaming) return;
    final lastAssistantIdx = _messages.lastIndexWhere((m) => m.role == MessageRole.assistant);
    if (lastAssistantIdx == -1) return;

    final lastUserIdx = _messages.lastIndexWhere((m) => m.role == MessageRole.user, lastAssistantIdx);
    if (lastUserIdx == -1) return;

    final lastUserMsg = _messages[lastUserIdx];
    setState(() {
      _messages.removeRange(lastAssistantIdx, _messages.length);
    });

    await _sendMessageWithAttachments(lastUserMsg.content, const []);
  }

  void _setFollowLatest(bool follow) {
    if (_followLatest == follow) return;
    setState(() {
      _followLatest = follow;
      if (follow) _searchTarget = null;
    });
    _refreshAtLatestIfNeeded();
  }

  void _refreshAtLatestIfNeeded() {
    final sessionId = _activeSession?.id;
    if (!_sessionSearchOpen && _followLatest &&
        _refreshWhenFollowing &&
        sessionId != null &&
        !_loadingOlder) {
      _refreshWhenFollowing = false;
      unawaited(_loadSessionHistory(sessionId));
    }
  }

  void _scrollToBottom({bool force = false}) {
    if (!force && !_followLatest) return;
    if (force && !_followLatest) _setFollowLatest(true);
    final sessionId = _activeSession?.id;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          sessionId != _activeSession?.id ||
          !_followLatest ||
          !_scrollController.hasClients) return;
      // 列表为 reverse 布局，offset 0 即最新消息，位置精确且不受懒加载高度估算影响
      final position = _scrollController.position;
      if (position.pixels <= position.minScrollExtent) return;
      if (position.pixels - position.minScrollExtent > 3000) {
        _scrollController.jumpTo(position.minScrollExtent);
      } else {
        _scrollController.animateTo(
          position.minScrollExtent,
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOutCubic,
        );
      }
    });
  }

  void _stageCommand(String command) {
    final sessionId = _activeSession?.id;
    if (sessionId == null) return;
    final draft = (_drafts[sessionId] ?? '').trimRight();
    if (draft.endsWith(command)) return;
    _saveDraft(sessionId, draft.isEmpty ? command : '$draft\n\n$command');
    setState(() => _loadedDrafts.add(sessionId));
  }

  void _saveDraft(String sessionId, String text) {
    _drafts[sessionId] = text;
    final previous = _draftWrites[sessionId] ?? Future<void>.value();
    final scope = _storageScope;
    _draftWrites[sessionId] = previous
        .catchError((_) {})
        .then(
          (_) => _storage.saveDraft(scope, sessionId, text),
        )
        .catchError((_) {});
  }

  List<PopupMenuEntry<String>> _messageMenu(ChatMessage message, bool canRegenerate) => [
        if (message.role == MessageRole.assistant)
          const PopupMenuItem(value: 'read', child: Text('阅读全文')),
        const PopupMenuItem(value: 'quote', child: Text('引用追问')),
        const PopupMenuItem(value: 'share', child: Text('分享')),
        if (canRegenerate)
          const PopupMenuItem(value: 'regenerate', child: Text('重新生成回答')),
      ];

  Future<void> _handleMessageAction(ChatMessage message, String action) async {
    if (action == 'read') {
      await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => ChatReplyReader(content: message.content),
      ));
    } else if (action == 'quote') {
      final id = _activeSession?.id;
      if (id == null) return;
      final snippet = message.content.trim();
      HapticFeedback.selectionClick();
      setState(() {
        _replyQuotes[id] =
            snippet.length > 140 ? '${snippet.substring(0, 140)}…' : snippet;
      });
    } else if (action == 'share') {
      try {
        await const MethodChannel('com.hermes.mobile/files')
            .invokeMethod<void>('shareText', {'text': message.content});
      } catch (_) {
        if (mounted) _copyToClipboard(message.content, '已复制内容至剪贴板');
      }
    } else if (action == 'regenerate' &&
        identical(_messages.lastOrNull, message)) {
      await _regenerateLastReply();
    }
  }

  Future<void> _openMessageMenu(
    ChatMessage message,
    Offset location,
    bool canRegenerate,
  ) async {
    final overlay =
        Overlay.of(context).context.findRenderObject()! as RenderBox;
    final anchor = overlay.globalToLocal(location);
    final sessionId = _activeSession?.id;
    final action = await showMenu<String>(
      context: context,
      items: _messageMenu(message, canRegenerate),
      position: RelativeRect.fromSize(anchor & Size.zero, overlay.size),
    );
    if (mounted && action != null && sessionId == _activeSession?.id) {
      await _handleMessageAction(message, action);
    }
  }

  Widget _buildMessageActions(ChatMessage message,
      {required bool canRegenerate}) {
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (message.delivery case final ChatDelivery delivery)
          Text(
            switch (delivery) {
              ChatDelivery.sending => '发送中',
              ChatDelivery.sent => '已发送',
              ChatDelivery.notSent => '未送达',
              ChatDelivery.unconfirmed => '送达待确认',
            },
            style: TextStyle(
              fontSize: 12,
              color: delivery == ChatDelivery.notSent
                  ? context.hermes.danger : context.hermes.textMuted,
            ),
          ),
        if (message.delivery == ChatDelivery.notSent && message.retryText != null)
          TextButton(
            onPressed: _connectionStatus == ConnectionStatus.connected ? () => _retryMessage(message) : null,
            child: const Text('重试'),
          ),
        if (message.timeFormatted case final String time)
          Padding(
            padding: const EdgeInsetsDirectional.only(start: 6),
            child: Text(time,
              style: TextStyle(fontSize: 12, color: context.hermes.textDim)),
          ),
        if (message.content.trim().isNotEmpty) ...[
          IconButton(
            icon: const Icon(Icons.copy_rounded, size: 17),
            tooltip: '复制消息',
            onPressed: () => _copyToClipboard(message.content, '已复制消息'),
          ),
          PopupMenuButton<String>(
            tooltip: '消息操作',
            icon: const Icon(Icons.more_horiz_rounded, size: 20),
            itemBuilder: (_) => _messageMenu(message, canRegenerate),
            onSelected: (action) => _handleMessageAction(message, action),
          ),
        ],
      ],
    );
  }

  void _copyToClipboard(String text, String tip) {
    Clipboard.setData(ClipboardData(text: text));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(tip),
        duration: const Duration(seconds: 1),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  // ==========================================
  // UI 构件
  // ==========================================
  Widget _buildTelemetryBadge() {
    Color dotColor;
    String statusText;

    switch (_connectionStatus) {
      case ConnectionStatus.connected:
        dotColor = context.hermes.accent;
        statusText = _currentModel.isEmpty ? "在线 · 就绪" : _currentModel.split('/').last;
        break;
      case ConnectionStatus.connecting:
      case ConnectionStatus.reconnecting:
        dotColor = context.hermes.warning;
        statusText = "网关重连中...";
        break;
      case ConnectionStatus.disconnected:
      case ConnectionStatus.error:
      default:
        dotColor = context.hermes.danger;
        statusText = "网关未就绪";
        break;
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.circle, size: 7, color: dotColor),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            statusText,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 12, color: context.hermes.textMuted),
          ),
        ),
      ],
    );
  }

  Widget _buildApprovalCard(Map<String, dynamic> approval) {
    final requestId = approval['request_id']?.toString() ?? '';
    final command = approval['command']?.toString() ??
        approval['description']?.toString() ??
        'Hermes 正在请求执行高权限操作';
    final choices = approval['choices'] is List
        ? List<String>.from(approval['choices'])
        : const ['once', 'deny'];

    return Container(
      margin: const EdgeInsets.fromLTRB(14, 6, 14, 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: context.hermes.surfaceElevated,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: context.hermes.warning.withOpacity(0.5), width: 1.2),
        boxShadow: [
          BoxShadow(
            color: context.hermes.warning.withOpacity(0.08),
            blurRadius: 10,
            spreadRadius: 1,
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.shield_outlined, color: context.hermes.warning, size: 18),
              const SizedBox(width: 8),
              Text(
                '特工操作权限授权确认',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: context.hermes.textMain),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: context.hermes.surface,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: context.hermes.borderSubtle),
            ),
            child: SelectableText(
              command,
              style: TextStyle(
                fontFamily: 'monospace',
                fontSize: 12,
                color: context.hermes.textMain,
                height: 1.4,
              ),
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              if (choices.contains('once'))
                FilledButton.tonal(
                  style: FilledButton.styleFrom(
                    backgroundColor: context.hermes.accent.withOpacity(0.15),
                    foregroundColor: context.hermes.accent,
                    visualDensity: VisualDensity.compact,
                  ),
                  onPressed: () => _respondApproval(approval, 'once'),
                  child: const Text('仅本次允许', style: TextStyle(fontSize: 12)),
                ),
              if (choices.contains('session'))
                FilledButton.tonal(
                  style: FilledButton.styleFrom(
                    backgroundColor: context.hermes.primary.withOpacity(0.2),
                    foregroundColor: context.hermes.primaryLight,
                    visualDensity: VisualDensity.compact,
                  ),
                  onPressed: () => _respondApproval(approval, 'session'),
                  child: const Text('本会话允许', style: TextStyle(fontSize: 12)),
                ),
              if (choices.contains('always') && approval['allow_permanent'] == true)
                FilledButton.tonal(
                  style: FilledButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                  onPressed: () => _respondApproval(approval, 'always'),
                  child: const Text('始终允许', style: TextStyle(fontSize: 12)),
                ),
              OutlinedButton(
                style: OutlinedButton.styleFrom(
                  foregroundColor: context.hermes.danger,
                  side: BorderSide(color: context.hermes.danger, width: 0.8),
                  visualDensity: VisualDensity.compact,
                ),
                onPressed: () => _respondApproval(approval, 'deny'),
                child: const Text('拒绝执行', style: TextStyle(fontSize: 12)),
              ),
            ],
          ),
          if (requestId.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                '请求 ID: ${requestId.length > 12 ? requestId.substring(0, 12) : requestId}',
                style: TextStyle(color: context.hermes.textDim, fontSize: 10),
              ),
            ),
        ],
      ),
    );
  }

  void _openLiveVoice() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => LiveVoiceScreen(
          gateway: widget.gatewayService,
          sessionId: _activeSession?.id ?? '',
          currentModel: _currentModel,
          onUserSpoke: (text) => _sendMessageWithAttachments(text, const []),
        ),
      ),
    );
  }

  void _openProjectsKanban() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ProjectsKanbanScreen(
          gateway: widget.gatewayService,
          onOpenSession: (sessionId) {
            _loadOrRestoreSession();
          },
        ),
      ),
    );
  }

  void _openUsageSpend() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => const UsageSpendScreen(),
      ),
    );
  }

  Future<void> _showSessionInfoAndModelSheet() async {
    final openModelPicker = await showHermesSheet<bool>(
      context,
      (ctx) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _activeSession?.title ?? 'Hermes 对话',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                            color: context.hermes.textMain,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '会话 ID: ${_activeSession?.id ?? "未绑定"}',
                          style: TextStyle(fontSize: 11, color: context.hermes.textDim),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: '重命名',
                    icon: Icon(Icons.edit_outlined, size: 18, color: context.hermes.textMuted),
                    onPressed: () {
                      Navigator.pop(ctx);
                      _renameCurrentSession();
                    },
                  ),
                ],
              ),
              const SizedBox(height: 16),

              // 模型卡片
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: context.hermes.surface,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: context.hermes.borderSubtle),
                ),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: context.hermes.accent.withOpacity(0.12),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(Icons.auto_awesome_rounded, color: context.hermes.accent, size: 20),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('当前驱动模型', style: TextStyle(fontSize: 11, color: context.hermes.textMuted)),
                          const SizedBox(height: 2),
                          Text(
                            _currentModel.isEmpty ? '默认模型' : _currentModel,
                            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: context.hermes.textMain),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                    FilledButton.tonal(
                      style: FilledButton.styleFrom(
                        backgroundColor: context.hermes.surfaceLight,
                        visualDensity: VisualDensity.compact,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                      onPressed: () => Navigator.pop(ctx, true),
                      child: Text('切换', style: TextStyle(fontSize: 12, color: context.hermes.accent)),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),

              // 上下文容量透视
              if (widget.gatewayService.supportsJsonRpc) ...[
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: context.hermes.surface,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: context.hermes.borderSubtle),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Row(
                            children: [
                              Icon(Icons.pie_chart_outline_rounded, size: 16, color: context.hermes.primaryLight),
                              const SizedBox(width: 6),
                              Text('上下文容量深度透视',
                                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: context.hermes.textMain)),
                            ],
                          ),
                          TextButton(
                            style: TextButton.styleFrom(visualDensity: VisualDensity.compact, padding: EdgeInsets.zero),
                            onPressed: () {
                              Navigator.pop(ctx);
                              _sendMessageWithAttachments(
                                '请将我们之前的关键决策、重要参数与系统状态总结提炼为一份精简备忘录，帮助压缩上下文，以便后续高效协作。',
                                const [],
                              );
                            },
                            child: Text('✨ 智能压缩', style: TextStyle(fontSize: 12, color: context.hermes.accent)),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      ContextMeterChip(
                        gateway: widget.gatewayService,
                        sessionId: _activeSession?.id ?? '',
                        onSendCompactionPrompt: (p) => _sendMessageWithAttachments(p, const []),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
              ],

              // 企业级进阶功能矩阵 (Live Mode, Kanban, Usage)
              Row(
                children: [
                  Expanded(
                    child: InkWell(
                      onTap: () {
                        Navigator.pop(ctx);
                        _openLiveVoice();
                      },
                      borderRadius: BorderRadius.circular(12),
                      child: Container(
                        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
                        decoration: BoxDecoration(
                          color: context.hermes.surface,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: context.hermes.borderSubtle),
                        ),
                        child: Column(
                          children: [
                            Icon(Icons.graphic_eq_rounded, color: context.hermes.textMuted, size: 20),
                            const SizedBox(height: 4),
                            Text('Live 实时语音', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: context.hermes.textMain)),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: InkWell(
                      onTap: () {
                        Navigator.pop(ctx);
                        _openProjectsKanban();
                      },
                      borderRadius: BorderRadius.circular(12),
                      child: Container(
                        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
                        decoration: BoxDecoration(
                          color: context.hermes.surface,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: context.hermes.borderSubtle),
                        ),
                        child: Column(
                          children: [
                            Icon(Icons.dashboard_customize_outlined, color: context.hermes.accent, size: 20),
                            const SizedBox(height: 4),
                            Text('项目任务看板', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: context.hermes.textMain)),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: InkWell(
                      onTap: () {
                        Navigator.pop(ctx);
                        _openUsageSpend();
                      },
                      borderRadius: BorderRadius.circular(12),
                      child: Container(
                        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
                        decoration: BoxDecoration(
                          color: context.hermes.surface,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: context.hermes.borderSubtle),
                        ),
                        child: Column(
                          children: [
                            Icon(Icons.query_stats_rounded, color: context.hermes.textMuted, size: 20),
                            const SizedBox(height: 4),
                            Text('算力开销大盘', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: context.hermes.textMain)),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),

              // 控制台与清理动作
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        side: BorderSide(color: context.hermes.borderSubtle),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                      icon: Icon(Icons.developer_board_rounded, size: 18, color: context.hermes.accent),
                      label: Text('工作区控制台', style: TextStyle(fontSize: 13, color: context.hermes.textMain)),
                      onPressed: () {
                        Navigator.pop(ctx);
                        _scaffoldKey.currentState?.openEndDrawer();
                      },
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        side: BorderSide(color: context.hermes.borderSubtle),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                      icon: Icon(Icons.cleaning_services_outlined, size: 18, color: context.hermes.warning),
                      label: Text('清空历史消息', style: TextStyle(fontSize: 13, color: context.hermes.textMain)),
                      onPressed: () {
                        Navigator.pop(ctx);
                        _clearCurrentMessages();
                      },
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (mounted && openModelPicker == true) await _showModelPicker();
  }

  Widget _buildEmptyWelcomeState() {
    final quickCards = <({IconData icon, Color color, String title, String subtitle, VoidCallback onTap})>[
      (
        icon: Icons.monitor_heart_rounded,
        color: context.hermes.accent,
        title: '服务器健康巡检',
        subtitle: 'CPU / 内存 / 磁盘 / 负载全景扫描',
        onTap: () => _sendMessageWithAttachments(
              '请执行一次全面的 Linux 服务器健康巡检，检查 CPU 负载、内存余量、磁盘占用以及异常系统服务，并给出简明诊断报告。',
              const [],
            ),
      ),
      (
        icon: Icons.layers_rounded,
        color: context.hermes.textMuted,
        title: '容器与服务诊断',
        subtitle: '排查 Docker 容器状态与异常日志',
        onTap: () => _sendMessageWithAttachments(
              '请检查当前服务器 Docker 容器与核心 systemd 服务运行状态，若有异常重启或错误日志请标出原因。',
              const [],
            ),
      ),
      (
        icon: Icons.developer_board_rounded,
        color: context.hermes.primaryLight,
        title: '工作区控制台',
        subtitle: '浏览远程文件树、终端与产出工件',
        onTap: () => _scaffoldKey.currentState?.openEndDrawer(),
      ),
      (
        icon: Icons.graphic_eq_rounded,
        color: context.hermes.textMuted,
        title: 'Live 实时语音',
        subtitle: '开启全双工拟人语音特工对话',
        onTap: _openLiveVoice,
      ),
    ];

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 60,
              height: 60,
              decoration: BoxDecoration(
                gradient: context.hermes.assistantBubbleGradient,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: context.hermes.border),
                boxShadow: [context.hermes.primaryGlow],
              ),
              child: Icon(Icons.auto_awesome_rounded,
                  size: 28, color: context.hermes.accent),
            ),
            const SizedBox(height: 14),
            Text(
              "Hermes Agent 已就绪",
              style: TextStyle(
                color: context.hermes.textMain,
                fontSize: 17,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              "点击下方场景卡片即刻启动，或直接输入指令",
              style: TextStyle(color: context.hermes.textDim, fontSize: 12.5),
            ),
            const SizedBox(height: 20),
            LayoutBuilder(
              builder: (context, constraints) {
                final twoColumns = constraints.maxWidth >=
                    MediaQuery.textScalerOf(context).scale(200);
                final cardWidth = twoColumns
                    ? (constraints.maxWidth - 10) / 2
                    : constraints.maxWidth;
                return Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    for (final card in quickCards)
                      SizedBox(
                        width: cardWidth,
                        child: Card(
                          margin: EdgeInsets.zero,
                          child: InkWell(
                            borderRadius: BorderRadius.circular(16),
                            onTap: () {
                              HapticFeedback.lightImpact();
                              card.onTap();
                            },
                            child: Padding(
                              padding: const EdgeInsets.all(12),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Icon(card.icon, size: 20, color: card.color),
                                  const SizedBox(height: 8),
                                  Text(
                                    card.title,
                                    style: const TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    card.subtitle,
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: context.hermes.textMuted,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHistory({bool embedded = false}) => SessionDrawer(
        gatewayService: widget.gatewayService,
        activeSessionId: _activeSession?.id,
        onSelectSession: (session) {
          if (_activeSession?.id != session.id) _switchSession(session);
        },
        onSessionRenamed: _onSessionRenamed,
        onNewSession: _createNewSession,
        embedded: embedded,
      );

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final wide = width >= 900;
    final compact = width < 390;
    return Scaffold(
      key: _scaffoldKey,
      backgroundColor: context.hermes.background,
      appBar: AppBar(
        toolbarHeight: 62,
        leading: IconButton(
          tooltip: '会话历史',
          icon: const Icon(Icons.history_rounded),
          onPressed: () {
            FocusManager.instance.primaryFocus?.unfocus();
            if (wide) {
              setState(() => _showHistoryPanel = !_showHistoryPanel);
            } else {
              _scaffoldKey.currentState?.openDrawer();
            }
          },
        ),
        titleSpacing: 0,
        title: InkWell(
          onTap: _showSessionInfoAndModelSheet,
          borderRadius: BorderRadius.circular(8),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: Text(
                        _activeSession?.title ?? "Hermes Agent",
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: context.hermes.textMain),
                      ),
                    ),
                    const SizedBox(width: 4),
                    Icon(Icons.keyboard_arrow_down_rounded, size: 16, color: context.hermes.textDim),
                  ],
                ),
                const SizedBox(height: 2),
                _buildTelemetryBadge(),
              ],
            ),
          ),
        ),
        actions: [
          // 新建会话按钮
          IconButton(
            icon: Icon(Icons.edit_square, size: 19, color: context.hermes.textMain),
            tooltip: "新建对话",
            onPressed: _createNewSession,
          ),

          IconButton(
            tooltip: '会话内搜索',
            icon: const Icon(Icons.search_rounded, size: 21),
            onPressed: _messages.isEmpty ? null : _showChatSearch,
          ),
          if (!compact)
            IconButton(
            tooltip: '工作区',
            icon: const Icon(Icons.developer_board_outlined, size: 21),
            onPressed: _activeSession == null ? null : () {
              FocusManager.instance.primaryFocus?.unfocus();
              _scaffoldKey.currentState?.openEndDrawer();
            },
          ),
          // 会话与控制菜单
          PopupMenuButton<String>(
            icon: Icon(Icons.more_horiz_rounded, size: 21, color: context.hermes.textMain),
            color: context.hermes.surfaceElevated,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            onSelected: (val) {
              if (val == 'live') {
                _openLiveVoice();
              } else if (val == 'kanban') {
                _openProjectsKanban();
              } else if (val == 'usage') {
                _openUsageSpend();
              } else if (val == 'workspace') {
                _scaffoldKey.currentState?.openEndDrawer();
              } else if (val == 'model') {
                _showModelPicker();
              } else if (val == 'rename') {
                _renameCurrentSession();
              } else if (val == 'export') {
                _exportCurrentSession();
              } else if (val == 'clear') {
                _clearCurrentMessages();
              } else if (val == 'system_settings') {
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => SystemSettingsScreen(
                      gatewayService: widget.gatewayService,
                      onConfigChanged: () {
                        _loadOrRestoreSession();
                        _loadCurrentModel();
                        _storage.getTabStripEnabled().then((v) {
                          if (mounted) setState(() => _tabStripEnabled = v);
                        });
                      },
                    ),
                  ),
                );
              }
            },
            itemBuilder: (context) => [
              if (compact && _activeSession != null)
                const PopupMenuItem(value: 'workspace', child: Text('工作区')),
              ...[
              PopupMenuItem(
                value: 'live',
                height: 38,
                child: Row(
                  children: [
                    Icon(Icons.graphic_eq_rounded, size: 16, color: context.hermes.textMuted),
                    const SizedBox(width: 10),
                    Text('Live Mode 实时拟人语音', style: TextStyle(fontSize: 13, color: context.hermes.textMain)),
                  ],
                ),
              ),
              PopupMenuItem(
                value: 'kanban',
                height: 38,
                child: Row(
                  children: [
                    Icon(Icons.dashboard_customize_outlined, size: 16, color: context.hermes.accent),
                    const SizedBox(width: 10),
                    Text('项目与特工任务看板', style: TextStyle(fontSize: 13, color: context.hermes.textMain)),
                  ],
                ),
              ),
              PopupMenuItem(
                value: 'usage',
                height: 38,
                child: Row(
                  children: [
                    Icon(Icons.query_stats_rounded, size: 16, color: context.hermes.textMuted),
                    const SizedBox(width: 10),
                    Text('Token 用量与开销大盘', style: TextStyle(fontSize: 13, color: context.hermes.textMain)),
                  ],
                ),
              ),
              PopupMenuItem<String>(
                enabled: false,
                height: 1,
                child: Divider(color: context.hermes.borderSubtle, height: 1),
              ),
              PopupMenuItem(
                value: 'model',
                height: 38,
                child: Row(
                  children: [
                    Icon(Icons.auto_awesome_rounded, size: 16, color: context.hermes.accent),
                    const SizedBox(width: 10),
                    Text('切换 AI 模型', style: TextStyle(fontSize: 13, color: context.hermes.textMain)),
                  ],
                ),
              ),
              PopupMenuItem(
                value: 'rename',
                height: 38,
                child: Row(
                  children: [
                    Icon(Icons.edit_outlined, size: 16, color: context.hermes.textMuted),
                    const SizedBox(width: 10),
                    Text('重命名当前会话', style: TextStyle(fontSize: 13, color: context.hermes.textMain)),
                  ],
                ),
              ),
              PopupMenuItem(
                value: 'export',
                height: 38,
                child: Row(
                  children: [
                    Icon(Icons.file_download_outlined, size: 16, color: context.hermes.primaryLight),
                    const SizedBox(width: 10),
                    Text('导出对话 (Markdown)', style: TextStyle(fontSize: 13, color: context.hermes.textMain)),
                  ],
                ),
              ),
              PopupMenuItem(
                value: 'clear',
                height: 38,
                child: Row(
                  children: [
                    Icon(Icons.cleaning_services_outlined, size: 16, color: context.hermes.warning),
                    const SizedBox(width: 10),
                    Text('清空当前对话消息', style: TextStyle(fontSize: 13, color: context.hermes.textMain)),
                  ],
                ),
              ),
              PopupMenuItem<String>(
                enabled: false,
                height: 1,
                child: Divider(color: context.hermes.borderSubtle, height: 1),
              ),
              PopupMenuItem(
                value: 'system_settings',
                height: 38,
                child: Row(
                  children: [
                    Icon(Icons.settings_rounded, size: 16, color: context.hermes.textMuted),
                    const SizedBox(width: 10),
                    Text('系统设置与控制中枢',
                        style: TextStyle(
                            fontSize: 13,
                            color: context.hermes.textMain)),
                  ],
                ),
              ),
              ],
            ],
          ),
          const SizedBox(width: 4),
        ],
        bottom: _tabStripEnabled && _openTabs.length > 1
            ? PreferredSize(
                preferredSize: const Size.fromHeight(SessionTabStrip.height),
                child: SessionTabStrip(
                  tabs: _openTabs,
                  activeSessionId: _activeSession?.id ?? '',
                  onSelectTab: _switchSession,
                  onCloseTab: _closeTab,
                ),
              )
            : null,
      ),
      drawer: wide ? null : _buildHistory(),
      endDrawer: _activeSession == null
          ? null
          : WorkspaceRailDrawer(
              gateway: widget.gatewayService,
              sessionId: _activeSession!.id,
              messages: _messages,
              onSendCommand: (cmd) => _sendMessageWithAttachments(cmd, const []),
            ),
      body: Row(
        children: [
          if (wide && _showHistoryPanel) ...[
            SizedBox(width: 292, child: _buildHistory(embedded: true)),
            const VerticalDivider(width: 1),
          ],
          Expanded(
            child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 820),
                child: _buildConversation(),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMessage(BuildContext context, ChatMessage msg,
      {required bool isLatest}) {
    final isUser = msg.role == MessageRole.user;
    final canRegenerate = !isUser && isLatest;
    return RepaintBoundary(
      key: ObjectKey(msg),
      child: Padding(
        padding: const EdgeInsets.only(bottom: 18),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment:
              isUser ? MainAxisAlignment.end : MainAxisAlignment.start,
          children: [
            // Assistant 头像
            if (!isUser) ...[
              Container(
                width: 30,
                height: 30,
                margin: const EdgeInsets.only(right: 10, top: 2),
                decoration: BoxDecoration(
                  gradient: context.hermes.assistantBubbleGradient,
                  borderRadius: BorderRadius.circular(9),
                  border: Border.all(color: context.hermes.borderSubtle),
                ),
                child: Icon(Icons.smart_toy_rounded,
                    size: 17, color: context.hermes.primaryLight),
              ),
            ],

            // 气泡主体
            Flexible(
              child: Column(
                crossAxisAlignment:
                    isUser ? CrossAxisAlignment.end : CrossAxisAlignment.start,
                children: [
                  // 气泡卡片
                  if (msg.content.isNotEmpty ||
                      msg.attachments.isNotEmpty ||
                      (msg.isStreaming && !isUser))
                    GestureDetector(
                      behavior: HitTestBehavior.translucent,
                      onLongPressStart:
                          msg.isStreaming || msg.content.trim().isEmpty
                              ? null
                              : (details) => _openMessageMenu(
                                  msg, details.globalPosition, canRegenerate),
                      child: Container(
                        padding: EdgeInsets.symmetric(
                          horizontal: isUser ? 14 : 0,
                          vertical: 8,
                        ),
                        decoration: isUser
                            ? BoxDecoration(
                                color: context.hermes.userMessageBackground,
                                borderRadius: BorderRadius.circular(16),
                              )
                            : null,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            // 用户上传的附件胶囊 / 缩略图预览
                            if (isUser && msg.attachments.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 8),
                                child: Wrap(
                                  spacing: 6,
                                  runSpacing: 6,
                                  children: msg.attachments.map((name) {
                                    final imgBytes =
                                        _imageAttachmentBytes[name];
                                    if (imgBytes != null) {
                                      return GestureDetector(
                                        onTap: () => FullScreenImageViewer.show(
                                          context,
                                          title: name,
                                          bytes: imgBytes,
                                        ),
                                        child: ClipRRect(
                                          borderRadius:
                                              BorderRadius.circular(8),
                                          child: Image.memory(
                                            imgBytes,
                                            width: 110,
                                            height: 110,
                                            fit: BoxFit.cover,
                                          ),
                                        ),
                                      );
                                    }
                                    return Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 8, vertical: 3),
                                      decoration: BoxDecoration(
                                        color: context.hermes.textMain.withOpacity(0.08),
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(Icons.attach_file_rounded,
                                              size: 13, color: context.hermes.textMain),
                                          const SizedBox(width: 4),
                                          ConstrainedBox(
                                            constraints: const BoxConstraints(
                                                maxWidth: 160),
                                            child: Text(
                                              name,
                                              style: TextStyle(
                                                  fontSize: 11.5,
                                                  color: context.hermes.textMain),
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ),
                                        ],
                                      ),
                                    );
                                  }).toList(),
                                ),
                              ),

                            // 正文内容 (增强代码块一键复制/执行与流式极光指示器)
                            if (isUser)
                              SelectableText(
                                msg.content,
                                style: TextStyle(
                                    color: context.hermes.textMain,
                                    fontSize: 15,
                                    height: 1.55),
                              )
                            else
                              HermesRichMarkdownView(
                                data: msg.content,
                                isStreaming: msg.isStreaming,
                                onStageCommand: _stageCommand,
                              ),
                          ],
                        ),
                      ),
                    ),
                  if (!isUser && msg.toolCalls.isNotEmpty)
                    ToolActivitySummary(calls: msg.toolCalls),
                  if (!isUser && msg.thinking.isNotEmpty)
                    ThinkingBubble(
                      thinking: msg.thinking,
                      isStreaming: msg.isStreaming,
                    ),
                  if (!msg.isStreaming)
                    _buildMessageActions(msg, canRegenerate: canRegenerate),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  String? _dateLabel(ChatMessage message, ChatMessage? previous) {
    final time = message.createdAt?.toLocal();
    if (time == null) return null;
    final previousTime = previous?.createdAt?.toLocal();
    if (DateUtils.isSameDay(time, previousTime)) return null;
    final now = DateTime.now();
    if (DateUtils.isSameDay(time, now)) return '今天';
    if (DateUtils.isSameDay(time, DateTime(now.year, now.month, now.day - 1))) {
      return '昨天';
    }
    final year = time.year == now.year ? '' : '${time.year}年';
    return '$year${time.month}月${time.day}日';
  }

  Widget _buildMessages() {
    if (_loadingHistory) return const ChatShimmerSkeleton();
    if (_loadHistoryError case final String error) {
      final sessionId = _activeSession?.id;
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.wifi_off_rounded,
                  size: 36, color: context.hermes.danger),
              const SizedBox(height: 12),
              Text(error, textAlign: TextAlign.center),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: sessionId == null
                    ? null
                    : () => _loadSessionHistory(sessionId),
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: const Text('重新尝试同步'),
              ),
            ],
          ),
        ),
      );
    }
    if (_messages.isEmpty && !_hasOlder) return _buildEmptyWelcomeState();
    return NotificationListener<UserScrollNotification>(
      onNotification: (notification) {
        if (!identical(_searchJumpController, _scrollController) &&
            notification.depth == 0 &&
            notification.metrics.axis == Axis.vertical) {
          _setFollowLatest(notification.metrics.extentBefore < 120);
        }
        return false;
      },
      child: ListView.builder(
        key: ValueKey(_activeSession?.id),
        controller: _scrollController,
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        reverse: true,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        itemCount: _messages.length + (_hasOlder ? 1 : 0),
        findChildIndexCallback: (key) {
          if (key is! ObjectKey || key.value is! ChatMessage) return null;
          final row = _messages.indexOf(key.value as ChatMessage);
          return row < 0 ? null : _messages.length - 1 - row;
        },
        itemBuilder: (context, index) {
          if (index == _messages.length) {
            return Center(
              child: TextButton.icon(
                onPressed: _loadingOlder ? null : _loadOlder,
                icon: _loadingOlder
                    ? const SizedBox.square(
                        dimension: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.history_rounded, size: 18),
                label: Text(_loadingOlder ? '正在加载' : '加载更早的消息'),
              ),
            );
          }
          final messageIndex = _messages.length - 1 - index;
          final message = _messages[messageIndex];
          final previous =
              messageIndex == 0 ? null : _messages[messageIndex - 1];
          final dateLabel = _dateLabel(message, previous);
          return AutoScrollTag(
            key: ObjectKey(message),
            controller: _scrollController,
            index: index,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (dateLabel != null)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Center(
                      child: Text(dateLabel,
                          style: TextStyle(
                            color: context.hermes.textDim,
                            fontSize: 12,
                          )),
                    ),
                  ),
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: identical(message, _searchTarget)
                        ? context.hermes.primary.withOpacity(.14)
                        : null,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: _buildMessage(context, message, isLatest: index == 0),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildConversation() {
    final sessionId = _activeSession?.id;
    return ChatConversationLayout(
      messages: _buildMessages(),
      activity: _activeTasks.isEmpty && _approvals.isEmpty
          ? null
          : SafeArea(
              bottom: false,
              child: Column(
                children: [
                  ..._approvals.map(_buildApprovalCard),
                  if (_activeTasks.isNotEmpty)
                    ActiveTasksBanner(
                      tasks: _activeTasks,
                      onStopAll: _stopGeneration,
                      onInspectTask: _showSubagentSwarmInspector,
                    ),
                ],
              ),
            ),
      onJumpToLatest: _followLatest ? null : () => _scrollToBottom(force: true),
      composer: ChatInputBar(
        key: ValueKey(
            'chat-input-${_activeSession?.id ?? 'none'}-${_loadedDrafts.contains(_activeSession?.id)}'),
        isConnected: _connectionStatus == ConnectionStatus.connected,
        draftReady: _loadedDrafts.contains(_activeSession?.id),
        draftText: _drafts[_activeSession?.id] ?? '',
        draftAttachments: _draftAttachments[_activeSession?.id] ?? const [],
        onDraftTextChanged: (value) {
          if (sessionId != null) _saveDraft(sessionId, value);
        },
        onDraftAttachmentsChanged: (files) {
          final id = _activeSession?.id;
          if (id != null) {
            _draftAttachments[id] = files;
          }
        },
        onSend: _sendMessageWithAttachments,
        isStreaming: _isCurrentlyStreaming,
        onStop: _stopGeneration,
        onOpenLiveVoice: _openLiveVoice,
        replyQuote: _replyQuotes[_activeSession?.id],
        onClearReplyQuote: () {
          final id = _activeSession?.id;
          if (id != null) {
            setState(() => _replyQuotes.remove(id));
          }
        },
      ),
    );
  }


}
