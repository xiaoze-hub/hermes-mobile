import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_mobile/models/chat_message.dart';
import 'package:hermes_mobile/services/hermes_gateway_service.dart';

void main() {
  late HttpServer server;
  late HermesGatewayService service;

  setUp(() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    service = HermesGatewayService(
        serverUrl: 'http://127.0.0.1:${server.port}', token: '');
  });

  tearDown(() async {
    service.dispose();
    await server.close(force: true);
  });

  test('a disconnected send can be retried without duplicating a prompt', () async {
    await expectLater(
      service.sendMessage(sessionId: 'session-1', text: 'hello'),
      throwsA(isA<ChatSendException>().having((e) => e.safeToRetry, 'safeToRetry', true)),
    );
  });

  test('disconnect after submission reports uncertain delivery and does not resend', () async {
    var submissions = 0;
    server.listen((request) async {
      final socket = await WebSocketTransformer.upgrade(request);
      socket.add(jsonEncode({
        'jsonrpc': '2.0', 'method': 'event',
        'params': {'type': 'gateway.ready', 'payload': {}}
      }));
      socket.listen((data) {
        final request = jsonDecode(data as String) as Map;
        if (request['method'] == 'session.resume') {
          socket.add(jsonEncode({
            'jsonrpc': '2.0', 'id': request['id'], 'result': {'running': false},
          }));
        } else if (request['method'] == 'prompt.submit') {
          submissions++;
          socket.close();
        }
      });
    });
    await service.connectWebSocket('session-1');
    await expectLater(
      service.sendMessage(sessionId: 'session-1', text: 'hello'),
      throwsA(isA<ChatSendException>().having((e) => e.safeToRetry, 'safeToRetry', false)),
    );
    await service.statusStream.firstWhere((status) => status == ConnectionStatus.connected)
        .timeout(const Duration(seconds: 4));
    expect(submissions, 1);
  });

  test('refreshes the model catalog only when explicitly requested', () async {
    final requests = <Uri>[];
    server.listen((request) async {
      requests.add(request.uri);
      request.response.headers.contentType = ContentType.json;
      request.response.write(jsonEncode({'providers': []}));
      await request.response.close();
    });

    await service.getModelOptions();
    await service.getModelOptions(refresh: true);

    expect(requests.map((uri) => uri.path),
        ['/api/model/options', '/api/model/options']);
    expect(requests.first.queryParameters, {'include_unconfigured': '1'});
    expect(requests.last.queryParameters,
        {'include_unconfigured': '1', 'refresh': '1'});
  });

  test('reads wrapped history and requests the latest page', () async {
    final requestDone = Completer<void>();
    server.listen((request) async {
      expect(request.uri.path, '/api/sessions/session-1/messages');
      expect(request.uri.queryParameters['order'], 'latest');
      expect(request.uri.queryParameters['limit'], '100');
      expect(request.uri.queryParameters['offset'], '0');
      request.response.headers.contentType = ContentType.json;
      request.response.write(jsonEncode({
        'session_id': 'session-1',
        'messages': [
          {'role': 'user', 'content': 'hello'}
        ]
      }));
      await request.response.close();
      requestDone.complete();
    });
    final messages = await service.getSessionMessages('session-1');
    await requestDone.future;
    expect(messages.single['content'], 'hello');
  });

  test('rejects an unrecognised history response', () async {
    server.listen((request) async {
      request.response.headers.contentType = ContentType.json;
      request.response.write(jsonEncode({'unexpected': []}));
      await request.response.close();
    });
    await expectLater(
        service.getSessionMessages('session-1'), throwsFormatException);
  });

  test('resumes and submits using JSON-RPC when gateway announces it',
      () async {
    final resumed = Completer<Map<String, dynamic>>();
    final submitted = Completer<Map<String, dynamic>>();
    final snapshot = service.streamEvents
        .firstWhere((event) => event['type'] == 'resume_snapshot');
    server.listen((request) async {
      final socket = await WebSocketTransformer.upgrade(request);
      socket.add(jsonEncode({
        'jsonrpc': '2.0',
        'method': 'event',
        'params': {'type': 'gateway.ready', 'payload': {}}
      }));
      socket.listen((data) {
        final frame = jsonDecode(data as String) as Map<String, dynamic>;
        if (frame['method'] == 'session.resume') {
          resumed.complete(frame);
          socket.add(jsonEncode({
            'jsonrpc': '2.0',
            'id': frame['id'],
            'result': {
              'running': true,
              'inflight': {'assistant': 'in progress'}
            }
          }));
        }
        if (frame['method'] == 'prompt.submit') {
          submitted.complete(frame);
          socket.add(jsonEncode({
            'jsonrpc': '2.0',
            'id': frame['id'],
            'result': {'accepted': true}
          }));
        }
        if (frame['method'] == 'session.create') {
          socket.add(jsonEncode({
            'jsonrpc': '2.0',
            'id': frame['id'],
            'result': {'session_id': 'created'}
          }));
        }
      });
    });
    await service.connectWebSocket('session-1');
    expect(
        (await resumed.future.timeout(const Duration(seconds: 5)))['params']
            ['session_id'],
        'session-1');
    expect(
        (await snapshot.timeout(const Duration(seconds: 5)))['inflight']
            ['assistant'],
        'in progress');
    final created = await service.createSession(title: 'new');
    expect(created.id, 'created');
    await service.sendMessage(sessionId: 'session-1', text: 'hello');
    expect(
        (await submitted.future.timeout(const Duration(seconds: 5)))['params']
            ['text'],
        'hello');
  });
  test('submits staged images with the required submission ID', () async {
    final uploaded = Completer<Map>();
    final submitted = Completer<Map>();
    server.listen((request) async {
      final socket = await WebSocketTransformer.upgrade(request);
      socket.add(jsonEncode({
        'jsonrpc': '2.0',
        'method': 'event',
        'params': {'type': 'gateway.ready', 'payload': {}},
      }));
      socket.listen((data) {
        final frame = jsonDecode(data as String) as Map;
        final method = frame['method'];
        final params = frame['params'] as Map;
        if (method == 'prompt.submit' && params['submission_id'] == null) {
          socket.add(jsonEncode({
            'jsonrpc': '2.0',
            'id': frame['id'],
            'error': {'code': 4001, 'message': 'invalid_params'},
          }));
          return;
        }
        final result = switch (method) {
          'session.resume' => {'running': false, 'session_id': 'runtime'},
          'image.attach_bytes' => {
              'attached': true,
              'path': '/gateway/uploads/screenshot.jpg',
              'mime': 'image/jpeg',
            },
          'prompt.submit' => {'accepted': true},
          _ => null,
        };
        if (result == null) return;
        if (method == 'image.attach_bytes') uploaded.complete(frame['params'] as Map);
        if (method == 'prompt.submit') submitted.complete(frame['params'] as Map);
        socket.add(jsonEncode({'jsonrpc': '2.0', 'id': frame['id'], 'result': result}));
      });
    });
    await service.connectWebSocket('session-1');

    final receipt = await service.attachImage(
      sessionId: 'session-1',
      name: 'screenshot.jpg',
      base64: '/9g=',
    );
    expect(await uploaded.future, {
      'session_id': 'runtime',
      'filename': 'screenshot.jpg',
      'content_base64': '/9g=',
    });
    final attachment = ChatImageAttachment.tryParse(receipt)!;
    await service.sendMessage(
      sessionId: 'session-1',
      text: 'Check this screenshot',
      images: [attachment],
    );
    final params = await submitted.future;
    expect(params.remove('submission_id'), matches(RegExp(r'^[0-9a-f-]{36}$')));
    expect(params, {
      'session_id': 'runtime',
      'text': 'Check this screenshot',
      'attachments': [
        {'path': '/gateway/uploads/screenshot.jpg', 'mime': 'image/jpeg'},
      ],
    });
  });

  test('a legacy gateway consumes the staged image after one schema downgrade',
      () async {
    final submissions = <Map>[];
    var queued = false;
    var receivedImage = false;
    server.listen((request) async {
      final socket = await WebSocketTransformer.upgrade(request);
      socket.add(jsonEncode({
        'jsonrpc': '2.0',
        'method': 'event',
        'params': {'type': 'gateway.ready', 'payload': {}},
      }));
      socket.listen((data) {
        final frame = jsonDecode(data as String) as Map;
        final params = frame['params'] as Map;
        final response = {'jsonrpc': '2.0', 'id': frame['id']};
        switch (frame['method']) {
          case 'session.resume':
            response['result'] = {'running': false};
          case 'image.attach_bytes':
            queued = true;
            response['result'] = {
              'attached': true,
              'path': '/gateway/uploads/photo.jpg',
              'mime': 'image/jpeg',
            };
          case 'prompt.submit':
            submissions.add(params);
            if (params.containsKey('submission_id') || params.containsKey('attachments')) {
              response['error'] = {
                'code': 4000,
                'message': 'invalid params for prompt.submit: submission_id: '
                    'Extra inputs are not permitted — the client and the Hermes backend are out of sync',
              };
            } else {
              if (queued) receivedImage = true;
              queued = false;
              response['result'] = {'accepted': true};
            }
          default:
            return;
        }
        socket.add(jsonEncode(response));
      });
    });
    await service.connectWebSocket('session-1');
    final receipt = await service.attachImage(
      sessionId: 'session-1', name: 'photo.jpg', base64: '/9g=',
    );
    final image = ChatImageAttachment.tryParse(receipt)!;
    await service.sendMessage(sessionId: 'session-1', text: '发图', images: [image]);
    expect(receivedImage, isTrue);
    expect(submissions, hasLength(2));
    expect(submissions.first['attachments'], [image.toJson()]);
    expect(submissions.last, {'session_id': 'session-1', 'text': '发图'});
    await service.sendMessage(sessionId: 'session-1', text: '再发文字');
    expect(submissions, hasLength(3));
    expect(submissions.last, {'session_id': 'session-1', 'text': '再发文字'});
    await expectLater(
      service.sendMessage(sessionId: 'session-1', text: '旧图片', images: [image]),
      throwsA(isA<ChatSendException>()
          .having((error) => error.safeToRetry, 'safeToRetry', false)
          .having((error) => error.rejection, 'reason', contains('重新添加图片'))),
    );
    expect(submissions, hasLength(3));
  });

  test('a gateway parameter rejection is a confirmed failed send', () async {
    server.listen((request) async {
      final socket = await WebSocketTransformer.upgrade(request);
      socket.add(jsonEncode({
        'jsonrpc': '2.0',
        'method': 'event',
        'params': {'type': 'gateway.ready', 'payload': {}},
      }));
      socket.listen((data) {
        final frame = jsonDecode(data as String) as Map;
        socket.add(jsonEncode({
          'jsonrpc': '2.0',
          'id': frame['id'],
          if (frame['method'] == 'session.resume')
            'result': {'running': false}
          else
            'error': {
              'code': 4001,
              'message': 'invalid_params',
              'data': {'reason': 'invalid_params'},
            },
        }));
      });
    });
    await service.connectWebSocket('session-1');
    await expectLater(
      service.sendMessage(sessionId: 'session-1', text: 'hello'),
      throwsA(isA<ChatSendException>()
          .having((error) => error.safeToRetry, 'safeToRetry', true)
          .having((error) => error.rejection, 'reason', '网关拒绝了消息参数')),
    );
  });

  test('creates a first session through the JSON-RPC gateway', () async {
    server.listen((request) async {
      if (!WebSocketTransformer.isUpgradeRequest(request)) {
        request.response.statusCode = 405;
        await request.response.close();
        return;
      }
      final socket = await WebSocketTransformer.upgrade(request);
      socket.add(jsonEncode({
        'jsonrpc': '2.0',
        'method': 'event',
        'params': {'type': 'gateway.ready', 'payload': {}}
      }));
      socket.listen((data) {
        final frame = jsonDecode(data as String) as Map<String, dynamic>;
        if (frame['method'] == 'session.create') {
          socket.add(jsonEncode({
            'jsonrpc': '2.0',
            'id': frame['id'],
            'result': {'session_id': 'first'}
          }));
        }
      });
    });
    final created = await service.createSession(title: 'first');
    expect(created.id, 'first');
  });
}
