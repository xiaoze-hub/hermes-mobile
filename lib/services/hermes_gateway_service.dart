import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:dio/dio.dart';
import 'package:uuid/uuid.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import 'package:web_socket_channel/status.dart' as status;
import '../models/chat_message.dart';
import '../models/session.dart';

enum ConnectionStatus {
  disconnected,
  connecting,
  connected,
  reconnecting,
  error
}

class ChatSendException implements Exception {
  const ChatSendException({
    required this.safeToRetry,
    this.rejection,
    this.diagnostic,
  });

  final bool safeToRetry;
  final String? rejection;
  final String? diagnostic;

  @override
  String toString() =>
      rejection ?? diagnostic ?? (safeToRetry ? '消息未送达' : '送达状态待确认');
}

class _GatewayRpcError implements Exception {
  const _GatewayRpcError(this.payload);

  final Object? payload;

  bool get rejectsModernSubmitFields {
    final error = payload;
    if (error is! Map || error['code'] != 4000) return false;
    final message = error['message'];
    return message is String && RegExp(
      r'^invalid params for prompt\.submit: (submission_id|attachments)(?:\.\d+)?: Extra inputs are not permitted',
      caseSensitive: false,
    ).hasMatch(message);
  }

  String get submissionDiagnostic {
    final error = payload;
    final code = error is Map ? error['code'] : null;
    final data = error is Map ? error['data'] : null;
    final reason = data is Map ? data['reason'] : null;
    final safeReason = reason is String && RegExp(r'^[a-z_]{1,48}$').hasMatch(reason)
        ? ' · $reason'
        : '';
    return code is int
        ? '网关返回错误 $code$safeReason'
        : '网关返回了无法识别的错误';
  }

  String? get submissionRejection {
    final error = payload;
    if (error is! Map) return null;
    final data = error['data'];
    final reason = (data is Map ? data['reason'] : null) ?? error['message'];
    return switch (reason) {
      'invalid_params' || 'submission_id_required' => '网关拒绝了消息参数',
      'permission_denied' => '当前会话没有发送权限',
      'session_not_found' => '网关找不到当前会话',
      _ when error['code'] == -32602 || error['code'] == 4000 =>
        '网关拒绝了消息参数',
      _ => null,
    };
  }

  @override
  String toString() => 'Exception: $payload';
}

class HermesGatewayService {
  String serverUrl;
  String token;

  late Dio _dio;
  WebSocketChannel? _wsChannel;
  StreamSubscription? _wsSubscription;
  Timer? _reconnectTimer;
  Timer? _pingTimer;
  int _reconnectAttempts = 0;
  DateTime? _connectedAt;
  final _retryJitter = math.Random();
  int _connectionGeneration = 0;
  bool _jsonRpc = false;
  Completer<void>? _rpcReady;
  Completer<void>? _sessionReady;
  String _resumingSessionId = '';
  final Map<String, String> _runtimeSessionIds = {};
  Object? _sessionResumeError;
  final Set<String> _freshSessionIds = {};
  int _rpcId = 0;
  final Map<int, String> _rpcMethods = {};
  final Map<int, Completer<dynamic>> _rpcPending = {};
  final _stagedImagePaths = <String, Set<String>>{};
  bool _usesLegacySubmit = false;

  ConnectionStatus _connectionStatus = ConnectionStatus.disconnected;
  final _statusController = StreamController<ConnectionStatus>.broadcast();
  final _streamEventController =
      StreamController<Map<String, dynamic>>.broadcast();

  ConnectionStatus get connectionStatus => _connectionStatus;
  Stream<ConnectionStatus> get statusStream => _statusController.stream;
  Stream<Map<String, dynamic>> get streamEvents =>
      _streamEventController.stream;

  bool get supportsJsonRpc => _jsonRpc;

  Future<dynamic> callRpc(String method, Map<String, dynamic> params) async {
    try {
      await _rpcReady?.future.timeout(const Duration(seconds: 6));
    } catch (_) {}
    if (!_jsonRpc ||
        _wsChannel == null ||
        _connectionStatus != ConnectionStatus.connected) {
      throw StateError('当前网关未建立 JSON-RPC 连接');
    }
    return _requestRpc(method, _withRuntimeSessionId(method, params));
  }

  Map<String, dynamic> _withRuntimeSessionId(
      String method, Map<String, dynamic> params) {
    if (method == 'session.resume' || params['session_id'] == null) {
      return params;
    }
    final storedId = params['session_id'].toString();
    final runtimeId = _runtimeSessionIds[storedId];
    return runtimeId == null ? params : {...params, 'session_id': runtimeId};
  }

  void _captureRuntimeSessionId(String storedId, dynamic result) {
    if (result is! Map) return;
    final runtimeId = result['session_id']?.toString();
    if (runtimeId != null && runtimeId.isNotEmpty) {
      _runtimeSessionIds[storedId] = runtimeId;
    }
  }

  Future<dynamic> interruptSession(String sessionId) =>
      callRpc('session.interrupt', {'session_id': sessionId});

  Future<List<Map<String, dynamic>>> getPendingApprovals(
      String sessionId) async {
    final result = await callRpc('approval.pending', {'session_id': sessionId});
    final approvals = result is Map ? result['approvals'] : null;
    return approvals is List
        ? approvals
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList()
        : <Map<String, dynamic>>[];
  }

  Future<dynamic> respondApproval(
          String sessionId, String requestId, String choice) =>
      callRpc('approval.respond', {
        'session_id': sessionId,
        'request_id': requestId,
        'choice': choice,
      });

  Future<dynamic> attachFile(
          {required String sessionId,
          required String name,
          required String dataUrl}) =>
      _attach('file.attach', sessionId, {'name': name, 'data_url': dataUrl});

  Future<dynamic> attachImage(
          {required String sessionId,
          required String name,
          required String base64}) =>
      _attach('image.attach_bytes', sessionId, {
        'filename': name,
        'content_base64': base64
      });

  Future<dynamic> attachPdf(
          {required String sessionId,
          required String name,
          required String base64}) =>
      _attach('pdf.attach', sessionId, {
        'filename': name,
        'content_base64': base64
      });

  Future<dynamic> _attach(
    String method,
    String sessionId,
    Map<String, dynamic> params,
  ) async {
    final generation = _connectionGeneration;
    await _rpcReady?.future.timeout(const Duration(seconds: 6));
    if (!_jsonRpc || _wsChannel == null || _resumingSessionId != sessionId) {
      throw StateError('当前会话未连接到支持附件的网关');
    }
    await _sessionReady?.future.timeout(const Duration(seconds: 18));
    if (generation != _connectionGeneration ||
        _resumingSessionId != sessionId ||
        _sessionResumeError != null ||
        _connectionStatus != ConnectionStatus.connected) {
      throw StateError('会话连接已变化，请重试');
    }
    final runtimeId = _runtimeSessionIds[sessionId] ?? sessionId;
    final result = await _requestRpc(method, {'session_id': runtimeId, ...params});
    if (generation != _connectionGeneration || _resumingSessionId != sessionId) {
      throw StateError('会话连接已变化，请重试');
    }
    if (method != 'file.attach' && result is Map && result['attached'] == true) {
      final paths = _stagedImagePaths.putIfAbsent(sessionId, () => <String>{});
      if (method == 'image.attach_bytes' && result['path'] is String) {
        paths.add(result['path'] as String);
      } else if (method == 'pdf.attach' && result['pages'] is List) {
        for (final page in result['pages'] as List) {
          if (page is Map && page['path'] is String) paths.add(page['path'] as String);
        }
      }
    }
    return result;
  }

  Future<Map<String, dynamic>> sessionContext(String sessionId) async {
    final result =
        await callRpc('session.context_breakdown', {'session_id': sessionId});
    return result is Map
        ? Map<String, dynamic>.from(result)
        : <String, dynamic>{};
  }

  HermesGatewayService({
    required this.serverUrl,
    required this.token,
  }) {
    _initDio();
  }

  void updateConfig(String newServerUrl, String newToken) {
    serverUrl = newServerUrl;
    token = newToken;
    _dio.close(force: true);
    _initDio();
    disconnect();
  }

  void _initDio() {
    _dio = Dio(BaseOptions(
      baseUrl: serverUrl.endsWith('/')
          ? serverUrl.substring(0, serverUrl.length - 1)
          : serverUrl,
      headers: {
        if (token.isNotEmpty) 'Authorization': 'Bearer $token',
        'Content-Type': 'application/json',
      },
      connectTimeout: const Duration(seconds: 8),
      receiveTimeout: const Duration(seconds: 15),
    ));
  }

  // --- 1. REST API: 会话操作 ---

  Future<List<HermesSession>> getSessions() async {
    try {
      final res = await _dio.get('/api/sessions');
      final data = res.data;
      List rawList = [];
      if (data is List) {
        rawList = data;
      } else if (data is Map && data['sessions'] is List) {
        rawList = data['sessions'];
      }
      return rawList
          .map((e) => HermesSession.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (e) {
      rethrow;
    }
  }

  /// Searches conversation titles and message contents on gateways that expose
  /// the Hermes session search endpoint. `null` means an older gateway does
  /// not implement this endpoint; callers can fall back to title-only search.
  Future<List<HermesSession>?> searchSessions(String query) async {
    try {
      final response =
          await _dio.get('/api/sessions/search', queryParameters: {'q': query});
      final data = response.data;
      final results = data is Map ? data['results'] : null;
      if (results is! List) {
        throw const FormatException('会话搜索结果格式无法识别');
      }
      return results
          .whereType<Map>()
          .map(
              (item) => HermesSession.fromJson(Map<String, dynamic>.from(item)))
          .where((session) => session.id.isNotEmpty)
          .toList();
    } on DioException catch (error) {
      if (error.response?.statusCode == 404 ||
          error.response?.statusCode == 405) {
        return null;
      }
      rethrow;
    }
  }

  Future<Map<String, dynamic>> getModelInfo() async =>
      Map<String, dynamic>.from(
          (await _dio.get('/api/model/info')).data as Map);

  Future<Map<String, dynamic>> getModelOptions({bool refresh = false}) async {
    final response = await _dio.get(
      '/api/model/options',
      queryParameters: {
        'include_unconfigured': 1,
        if (refresh) 'refresh': 1,
      },
      options: refresh
          ? Options(receiveTimeout: const Duration(seconds: 60))
          : null,
    );
    return Map<String, dynamic>.from(response.data as Map);
  }

  Future<Map<String, dynamic>> setModel(
          {required String provider,
          required String model,
          String? baseUrl}) async =>
      Map<String, dynamic>.from((await _dio.post('/api/model/set', data: {
        'scope': 'main',
        'provider': provider,
        'model': model,
        if (baseUrl != null && baseUrl.isNotEmpty) 'base_url': baseUrl,
      }))
          .data as Map);

  Future<Map<String, dynamic>> checkForUpdate() async =>
      Map<String, dynamic>.from(
          (await _dio.get('/api/hermes/update/check')).data as Map);

  Future<Map<String, dynamic>> restartGateway() async =>
      Map<String, dynamic>.from(
          (await _dio.post('/api/gateway/restart')).data as Map);

  Future<Map<String, dynamic>> updateHermes() async =>
      Map<String, dynamic>.from(
          (await _dio.post('/api/hermes/update')).data as Map);

  Future<Map<String, dynamic>> getActionStatus(String name) async =>
      Map<String, dynamic>.from((await _dio.get(
              '/api/actions/${Uri.encodeComponent(name)}/status',
              queryParameters: {'lines': 50}))
          .data as Map);

  Future<HermesSession> createSession({String title = '新会话'}) async {
    if (!_jsonRpc) {
      try {
        final res = await _dio.post('/api/sessions', data: {'title': title});
        final session = HermesSession.fromJson(res.data);
        _freshSessionIds.add(session.id);
        return session;
      } catch (restError) {
        if (_connectionStatus != ConnectionStatus.connected) {
          await connectWebSocket('');
        }
        try {
          await _rpcReady?.future.timeout(const Duration(seconds: 5));
        } catch (_) {
          throw restError;
        }
        if (!_jsonRpc) rethrow;
      }
    }
    final result = await _requestRpc('session.create', {'title': title});
    if (result is! Map || result['session_id'] == null) {
      throw const FormatException('网关未返回会话 ID');
    }
    final runtimeId = result['session_id'].toString();
    final storedId = result['stored_session_id']?.toString();
    final sessionId =
        storedId == null || storedId.isEmpty ? runtimeId : storedId;
    _runtimeSessionIds[sessionId] = runtimeId;
    final session =
        HermesSession(id: sessionId, title: title, updatedAt: DateTime.now());
    _freshSessionIds.add(session.id);
    return session;
  }

  Future<bool> deleteSession(String sessionId) async {
    final res = await _dio.delete('/api/sessions/$sessionId');
    return res.statusCode == 200 || res.statusCode == 204;
  }

  Future<void> renameSession(String sessionId, String title) async {
    final normalizedTitle = title.trim();
    if (normalizedTitle.isEmpty) {
      throw ArgumentError('对话名称不能为空');
    }
    await _mutateStoredSession(sessionId, {'title': normalizedTitle});
  }

  Future<Map<String, dynamic>> _mutateStoredSession(
      String sessionId, Map<String, dynamic> changes) async {
    final path = '/api/sessions/${Uri.encodeComponent(sessionId)}';
    final snapshotResponse = await _dio.get('$path/mutation-snapshot');
    final snapshot = snapshotResponse.data;
    if (snapshot is! Map || snapshot['exists'] != true) {
      throw const FormatException('网关未返回会话修改凭据');
    }
    final revision = snapshot['runtime_revision'];
    final generation = snapshot['runtime_generation'];
    if (revision is! num || generation is! num) {
      throw const FormatException('网关返回的会话修改凭据不完整');
    }
    final response = await _dio.patch(path, data: {
      ...changes,
      'request_id': const Uuid().v4(),
      'expected_revision': revision.toInt(),
      'expected_generation': generation.toInt(),
    });
    if (response.data is! Map) {
      throw const FormatException('网关未确认会话修改结果');
    }
    return Map<String, dynamic>.from(response.data as Map);
  }

  Future<List<Map<String, dynamic>>> getSessionMessages(String sessionId,
      {int offset = 0}) async {
    Response<dynamic> res;
    try {
      res = await _dio.get(
          '/api/sessions/${Uri.encodeComponent(sessionId)}/messages',
          queryParameters: {
            'limit': 100,
            'offset': offset,
            'order': 'latest',
            'include_compacted': true,
            'inline_images': false
          });
    } on DioException catch (error) {
      if (error.response?.statusCode == 404 &&
          offset == 0 &&
          _freshSessionIds.contains(sessionId)) {
        return <Map<String, dynamic>>[];
      }
      rethrow;
    }
    final data = res.data;
    final dynamic messages = data is List
        ? data
        : data is Map
            ? (data['messages'] ??
                (data['data'] is Map ? data['data']['messages'] : data['data']))
            : null;
    if (messages is! List) {
      throw const FormatException('历史消息格式无法识别');
    }
    return messages
        .map((item) => Map<String, dynamic>.from(item as Map))
        .toList();
  }

  // --- 2. WebSocket: 实时流式通信 ---

  Future<void> connectWebSocket(String currentSessionId) {
    _reconnectAttempts = 0;
    return _connectWebSocket(currentSessionId);
  }

  Future<void> _connectWebSocket(String currentSessionId) async {
    _reconnectTimer?.cancel();
    _invalidateConnection();
    final generation = _connectionGeneration;
    _jsonRpc = false;
    _rpcReady = Completer<void>();
    _sessionReady = Completer<void>();
    _resumingSessionId = currentSessionId;
    _runtimeSessionIds.clear();
    _sessionResumeError = null;
    _rpcMethods.clear();

    _updateStatus(ConnectionStatus.connecting);
    final base = Uri.parse(serverUrl);
    final uri = base.replace(
      scheme: base.scheme == 'https' ? 'wss' : 'ws',
      path: '${base.path.replaceFirst(RegExp(r'/+$'), '')}/api/ws',
      queryParameters: {
        'session_id': currentSessionId,
        if (token.isNotEmpty) 'token': token
      },
    );

    try {
      final channel = WebSocketChannel.connect(uri);
      _wsChannel = channel;
      await channel.ready.timeout(const Duration(seconds: 10));
      if (generation != _connectionGeneration) return;
      _connectedAt = DateTime.now();
      _updateStatus(ConnectionStatus.connected);
      _startHeartbeat();
      _wsSubscription = channel.stream.listen(
        (data) {
          if (generation != _connectionGeneration) return;
          if (_connectionStatus != ConnectionStatus.connected) {
            _updateStatus(ConnectionStatus.connected);
            _startHeartbeat();
          }
          try {
            final decoded = jsonDecode(data as String) as Map<String, dynamic>;
            _handleFrame(decoded, currentSessionId);
          } catch (e) {
            // Ignore malformed frames without terminating the connection.
          }
        },
        onError: (err) {
          if (generation == _connectionGeneration) {
            _scheduleReconnect(currentSessionId);
          }
        },
        onDone: () {
          if (generation == _connectionGeneration) {
            _scheduleReconnect(currentSessionId);
          }
        },
      );
    } catch (e) {
      if (generation == _connectionGeneration) {
        _scheduleReconnect(currentSessionId);
      }
    }
  }

  Future<dynamic> _requestRpc(
      String method, Map<String, dynamic> params) async {
    final id = _rpcId + 1;
    final completer = Completer<dynamic>();
    _rpcPending[id] = completer;
    try {
      _sendRpc(method, params);
      return await completer.future.timeout(const Duration(seconds: 15));
    } finally {
      _rpcPending.remove(id);
      _rpcMethods.remove(id);
    }
  }

  void _sendRpc(String method, Map<String, dynamic> params) {
    final id = ++_rpcId;
    _rpcMethods[id] = method;
    _wsChannel!.sink.add(jsonEncode(
        {'jsonrpc': '2.0', 'id': id, 'method': method, 'params': params}));
  }

  void _handleFrame(Map<String, dynamic> frame, String sessionId) {
    void emit(Map<String, dynamic> event) {
      _streamEventController.add({'chat_session_id': sessionId, ...event});
    }

    if (frame['jsonrpc'] == '2.0') {
      final id = frame['id'];
      if (id is int && _rpcMethods.containsKey(id)) {
        final method = _rpcMethods.remove(id);
        final pending = _rpcPending.remove(id);
        if (pending != null) {
          if (frame['error'] != null) {
            pending.completeError(_GatewayRpcError(frame['error']));
          } else {
            if (method == 'session.resume' && frame['result'] is Map) {
              final result = Map<String, dynamic>.from(frame['result'] as Map);
              _captureRuntimeSessionId(_resumingSessionId, result);
              if (result['running'] == true && result['inflight'] is Map) {
                emit({
                  'type': 'resume_snapshot',
                  'session_id': _resumingSessionId,
                  'chat_session_id': _resumingSessionId,
                  'running': true,
                  'inflight': result['inflight']
                });
              }
            }
            pending.complete(frame['result']);
          }
          return;
        }
        if (frame['error'] != null) {
          emit({'type': 'error', 'content': '$method: ${frame['error']}'});
        } else if (method == 'session.resume' && frame['result'] is Map) {
          final result = Map<String, dynamic>.from(frame['result'] as Map);
          _captureRuntimeSessionId(_resumingSessionId, result);
          if (result['running'] == true && result['inflight'] is Map) {
            emit({
              'type': 'resume_snapshot',
              'session_id': _resumingSessionId,
                  'chat_session_id': _resumingSessionId,
              'running': true,
              'inflight': result['inflight']
            });
          }
        }
        return;
      }
      if (frame['method'] != 'event' || frame['params'] is! Map) return;
      final event = Map<String, dynamic>.from(frame['params'] as Map);
      final type = event['type'];
      if (type == 'gateway.ready') {
        _jsonRpc = true;
        if (!(_rpcReady?.isCompleted ?? true)) _rpcReady!.complete();
        if (sessionId.isNotEmpty) {
          unawaited(_resumeForSubmit(sessionId, _connectionGeneration));
        } else if (!(_sessionReady?.isCompleted ?? true)) {
          _sessionReady!.complete();
        }
        return;
      }
      final expectedRuntimeId = _runtimeSessionIds[sessionId] ?? sessionId;
      if (event['session_id'] != null &&
          event['session_id'] != expectedRuntimeId &&
          event['session_id'] != sessionId) {
        return;
      }
      final payload = event['payload'] is Map
          ? Map<String, dynamic>.from(event['payload'] as Map)
          : <String, dynamic>{};
      final mapped = <String, dynamic>{};
      if (type is String &&
          (type.startsWith('approval.') ||
              type.startsWith('task.') ||
              type.startsWith('subagent.') ||
              type.startsWith('cron.') ||
              type.startsWith('job.') ||
              type.startsWith('background.'))) {
        emit({
          'type': type,
          ...event,
          if (event['payload'] is Map)
            ...Map<String, dynamic>.from(event['payload'] as Map),
        });
        return;
      }
      if (type == 'voice.transcript') {
        emit({
          'type': type,
          ...event,
          if (event['payload'] is Map)
            ...Map<String, dynamic>.from(event['payload'] as Map),
        });
        return;
      }
      switch (type) {
        case 'message.start':
          mapped.addAll({'type': 'start'});
          break;
        case 'message.delta':
          mapped.addAll({'type': 'content', 'content': payload['text'] ?? ''});
          break;
        case 'reasoning.delta':
        case 'thinking.delta':
          mapped.addAll({'type': 'thinking', 'content': payload['text'] ?? ''});
          break;
        case 'tool.start':
          mapped.addAll({
            'type': 'tool_start',
            'tool_id': payload['tool_id'],
            'tool_name': payload['name'],
            'arguments': payload['args_text'] ?? payload['args']
          });
          break;
        case 'tool.complete':
          mapped.addAll({
            'type': 'tool_end',
            'tool_id': payload['tool_id'],
            'result': payload['result_text'] ?? payload['result'],
            'is_error': payload['is_error'] == true,
          });
          break;
        case 'message.complete':
          mapped.addAll({
            'type': 'done',
            'content': payload['text'],
            'error': payload['error'],
            'usage': payload['usage'],
            'prompt_tokens': payload['prompt_tokens'] ?? payload['input_tokens'],
            'completion_tokens':
                payload['completion_tokens'] ?? payload['output_tokens'],
          });
          break;
        case 'error':
          mapped.addAll({
            'type': 'error',
            'content': payload['message'] ?? payload.toString()
          });
          break;
      }
      if (mapped.isNotEmpty) {
        emit(mapped);
      } else {
        emit({
          'type': type,
          ...event,
          if (event['payload'] is Map)
            ...Map<String, dynamic>.from(event['payload'] as Map),
        });
      }
      return;
    }
    emit(frame);
  }

  Future<void> _resumeForSubmit(String sessionId, int generation) async {
    try {
      final result = await _requestRpc('session.resume', {
        'session_id': sessionId,
        'omit_messages': true,
        'inline_images': false
      });
      _captureRuntimeSessionId(sessionId, result);
      if (generation == _connectionGeneration &&
          !(_sessionReady?.isCompleted ?? true)) {
        _sessionReady!.complete();
      }
    } catch (error) {
      if (generation == _connectionGeneration &&
          !(_sessionReady?.isCompleted ?? true)) {
        _sessionResumeError = error;
        _sessionReady!.complete();
      }
    }
  }

  Future<void> sendMessage({
    required String sessionId,
    required String text,
    List<ChatImageAttachment> images = const [],
  }) async {
    final generation = _connectionGeneration;
    var submitted = false;
    bool isConnected() => generation == _connectionGeneration &&
        _wsChannel != null && _connectionStatus == ConnectionStatus.connected;

    try {
      if (!isConnected()) throw StateError('网关未连接');

      // Older gateways do not announce JSON-RPC support.
      try {
        await _rpcReady?.future.timeout(const Duration(seconds: 6));
      } on TimeoutException {
        // Fall back to the legacy frame only if this connection is still active.
      }
      if (!isConnected()) throw StateError('连接已变化');

      if (_jsonRpc) {
        if (_resumingSessionId != sessionId) {
          _resumingSessionId = sessionId;
          _sessionReady = Completer<void>();
          _sessionResumeError = null;
          await _resumeForSubmit(sessionId, generation);
        }
        await _sessionReady?.future.timeout(const Duration(seconds: 18));
        if (!isConnected() || _sessionResumeError != null) {
          throw StateError('无法恢复会话');
        }
        final runtimeId = _runtimeSessionIds[sessionId] ?? sessionId;
        final baseParams = {'session_id': runtimeId, 'text': text};
        final queued = _stagedImagePaths[sessionId] ?? const <String>{};
        final expected = images.map((image) => image.path).toSet();
        final canUseLegacy = queued.length == expected.length &&
            queued.containsAll(expected);
        const restage = '图片上传状态已变化，请重新添加图片后发送';

        if (_usesLegacySubmit) {
          if (!canUseLegacy) {
            throw const ChatSendException(safeToRetry: false, rejection: restage);
          }
          submitted = true;
          await _requestRpc('prompt.submit', baseParams);
        } else {
          submitted = true;
          try {
            await _requestRpc('prompt.submit', {
              ...baseParams,
              'submission_id': const Uuid().v4(),
              if (images.isNotEmpty)
                'attachments': images.map((image) => image.toJson()).toList(),
            });
          } on _GatewayRpcError catch (error) {
            if (!error.rejectsModernSubmitFields) rethrow;
            if (!canUseLegacy || !isConnected() || _resumingSessionId != sessionId) {
              throw const ChatSendException(safeToRetry: false, rejection: restage);
            }
            _usesLegacySubmit = true;
            await _requestRpc('prompt.submit', baseParams);
          }
        }
        _stagedImagePaths.remove(sessionId);
      } else {
        if (images.isNotEmpty) throw StateError('当前网关不支持图片附件');
        final payload = {
          'type': 'chat_message',
          'session_id': sessionId,
          'message': text,
          'timestamp': DateTime.now().millisecondsSinceEpoch,
        };
        submitted = true;
        _wsChannel!.sink.add(jsonEncode(payload));
      }
      _freshSessionIds.remove(sessionId);
    } on ChatSendException {
      rethrow;
    } catch (error) {
      final rpcError = error is _GatewayRpcError ? error : null;
      final rejection = rpcError?.submissionRejection;
      throw ChatSendException(
        safeToRetry: !submitted || rejection != null,
        rejection: rejection,
        diagnostic: rpcError?.submissionDiagnostic ??
            (error is TimeoutException && submitted ? '网关未在规定时间内确认' : null),
      );
    }
  }

  void _scheduleReconnect(String currentSessionId) {
    final connectedAt = _connectedAt;
    if (connectedAt != null &&
        DateTime.now().difference(connectedAt) >= const Duration(seconds: 30)) {
      _reconnectAttempts = 0;
    }
    _invalidateConnection();
    _updateStatus(ConnectionStatus.reconnecting);
    _reconnectTimer?.cancel();
    final seconds = math.min(30, 1 << math.min(_reconnectAttempts++, 5));
    _reconnectTimer = Timer(
      Duration(seconds: seconds, milliseconds: _retryJitter.nextInt(400)),
      () => _connectWebSocket(currentSessionId),
    );
  }

  void _startHeartbeat() {
    _pingTimer?.cancel();
    _pingTimer = Timer.periodic(const Duration(seconds: 25), (_) {
      if (_connectionStatus == ConnectionStatus.connected &&
          _wsChannel != null &&
          !_jsonRpc) {
        _wsChannel!.sink.add(jsonEncode({"type": "ping"}));
      }
    });
  }

  void _updateStatus(ConnectionStatus newStatus) {
    _connectionStatus = newStatus;
    _statusController.add(newStatus);
  }

  void _cleanupWs() {
    _pingTimer?.cancel();
    _wsSubscription?.cancel();
    _wsChannel?.sink.close(status.goingAway);
    _wsChannel = null;
  }

  void _invalidateConnection() {
    _connectionGeneration++;
    _usesLegacySubmit = false;
    _stagedImagePaths.clear();
    _connectedAt = null;
    for (final pending in _rpcPending.values) {
      if (!pending.isCompleted) pending.completeError(StateError('连接已关闭'));
    }
    _rpcPending.clear();
    _rpcMethods.clear();
    final rpcReady = _rpcReady;
    final sessionReady = _sessionReady;
    if (rpcReady != null && !rpcReady.isCompleted) rpcReady.complete();
    if (sessionReady != null && !sessionReady.isCompleted) sessionReady.complete();
    _cleanupWs();
  }

  void disconnect() {
    _reconnectTimer?.cancel();
    _reconnectAttempts = 0;
    _invalidateConnection();
    _updateStatus(ConnectionStatus.disconnected);
  }

  void dispose() {
    disconnect();
    _dio.close(force: true);
    _statusController.close();
    _streamEventController.close();
  }
}
