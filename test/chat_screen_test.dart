import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_mobile/models/session.dart';
import 'package:hermes_mobile/services/hermes_gateway_service.dart';
import 'package:hermes_mobile/ui/chat/chat_screen.dart';
import 'package:hermes_mobile/ui/chat/markdown_code_builder.dart';
import 'package:hermes_mobile/ui/chat/session_tab_strip.dart';
import 'package:hermes_mobile/ui/chat/tool_card.dart';
import 'package:hermes_mobile/ui/sessions/session_drawer.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _ChatGateway extends HermesGatewayService {
  _ChatGateway() : super(serverUrl: 'https://example.test', token: '');

  final _status = StreamController<ConnectionStatus>.broadcast();
  final events = StreamController<Map<String, dynamic>>.broadcast();
  var sentCount = 0;
  var historyReads = 0;
  ChatSendException? nextSendError;
  bool failAttachment = false;

  @override
  Stream<ConnectionStatus> get statusStream => _status.stream;

  @override
  Stream<Map<String, dynamic>> get streamEvents => events.stream;

  @override
  Future<void> connectWebSocket(String sessionId) async {
    _status.add(ConnectionStatus.connected);
  }

  @override
  Future<List<HermesSession>> getSessions() async => [
        HermesSession(id: 'one', title: '会话一', updatedAt: DateTime.utc(2025)),
        HermesSession(id: 'two', title: '会话二', updatedAt: DateTime.utc(2025)),
      ];

  @override
  Future<Map<String, dynamic>> getModelInfo() async => {};

  @override
  Future<List<Map<String, dynamic>>> getPendingApprovals(
          String sessionId) async =>
      [];

  @override
  Future<List<Map<String, dynamic>>> getSessionMessages(
    String sessionId, {
    int limit = 100,
    int offset = 0,
  }) async {
    historyReads++;
    return List.generate(38, (index) {
      final latest = index == 37 && sessionId == 'one';
      return {
        'id': '$sessionId-$index',
        'role': 'assistant',
        'timestamp': 1760200000 + index,
        'content': latest
            ? '最新回复\n\n```bash\necho hello\n```'
            : '历史记录 $sessionId $index\n\n${'一段用于验证滚动定位的正文。' * 7}',
        if (latest)
          'tool_calls': List.generate(
              10,
              (i) => {
                    'id': 'tool-$i',
                    'name': 'tool-$i',
                    'result': '输出 $i',
                    'is_error': i == 3,
                  }),
      };
    });
  }

  @override
  Future<void> sendMessage(
      {required String sessionId, required String text}) async {
    sentCount++;
    final error = nextSendError;
    nextSendError = null;
    if (error != null) throw error;
  }

  @override
  Future<dynamic> attachFile({
    required String sessionId,
    required String name,
    required String dataUrl,
  }) async {
    if (failAttachment) throw StateError('upload failed');
    return {'ref_text': 'attachment'};
  }

  @override
  void dispose() {
    _status.close();
    events.close();
    super.dispose();
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });

  final messages =
      find.byWidgetPredicate((widget) => widget is ListView && widget.reverse);

  Future<_ChatGateway> openChat(WidgetTester tester,
      {double width = 400, double textScale = 1}) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(width, 840);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetViewInsets);
    final gateway = _ChatGateway();
    addTearDown(gateway.dispose);
    await tester.pumpWidget(MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: ChatScreen(gatewayService: gateway),
    ));
    await tester.pumpAndSettle();
    return gateway;
  }

  testWidgets(
      'keyboard and a growing draft leave the message list above the composer',
      (tester) async {
    await openChat(tester, width: 360, textScale: 1.5);
    final input = find.byType(TextField);
    await tester.enterText(input, 'line\n' * 5);
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pumpAndSettle();
    expect(tester.getBottomLeft(messages).dy,
        lessThan(tester.getTopLeft(input).dy));
    expect(tester.getBottomLeft(input).dy, lessThanOrEqualTo(540));
    expect(tester.getSize(messages).height, greaterThan(100));
    expect(tester.takeException(), isNull);
  });

  testWidgets('switching tabs preserves a scrolled conversation',
      (tester) async {
    await openChat(tester);
    await tester.drag(messages, const Offset(0, 530));
    await tester.pumpAndSettle();
    expect(find.text('返回最新'), findsOneWidget);
    final previousOffset = tester.widget<ListView>(messages).controller!.offset;
    expect(previousOffset, greaterThan(120));

    final tabs = find.byType(SessionTabStrip);
    expect(find.descendant(of: tabs, matching: find.text('会话二')), findsNothing);
    await tester.tap(find.byTooltip('会话历史'));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(
        of: find.byType(SessionDrawer), matching: find.text('会话二')));
    await tester.pumpAndSettle();
    expect(
        find.descendant(of: tabs, matching: find.text('会话二')), findsOneWidget);
    expect(tester.widget<ListView>(messages).controller!.offset, 0);
    await tester.tap(find.descendant(of: tabs, matching: find.text('会话一')));
    await tester.pumpAndSettle();
    expect(tester.widget<ListView>(messages).controller!.offset,
        closeTo(previousOffset, 1));
    expect(find.text('返回最新'), findsOneWidget);
    await tester.tap(find.text('返回最新'));
    await tester.pumpAndSettle();
    expect(tester.widget<ListView>(messages).controller!.offset, 0);
  });

  testWidgets('answer precedes tool summary and code actions stage a draft',
      (tester) async {
    final gateway = await openChat(tester);
    final answer = find.text('最新回复', findRichText: true);
    final summary = find.text('10 项工具调用 · 1 项失败');
    expect(
        tester.getTopLeft(answer).dy, lessThan(tester.getTopLeft(summary).dy));
    expect(find.byType(ToolCard), findsNothing);
    await tester.tap(find.byTooltip('代码操作'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('填入输入框'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text,
        contains('echo hello'));
    expect(gateway.sentCount, 0);
    await tester.tap(find.byTooltip('发送指令'));
    await tester.pump();
    expect(gateway.sentCount, 1);
  });

  testWidgets('wide layouts keep history beside the open conversation',
      (tester) async {
    await openChat(tester, width: 1040);
    expect(find.text('搜索历史指令与会话...'), findsOneWidget);
    expect(tester.getTopLeft(messages).dx, greaterThanOrEqualTo(292));
    await tester.tap(find.byTooltip('会话历史'));
    await tester.pumpAndSettle();
    expect(find.text('搜索历史指令与会话...'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('wide Markdown tables scroll within the message', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: 280,
            child: HermesRichMarkdownView(
              data: 'Summary\n\n| One | Two | Three | Four |\n'
                  '| --- | --- | --- | --- |\n| A | B | C | D |',
              isStreaming: false,
            ),
          ),
        ),
      ),
    ));
    expect(
        find.byWidgetPredicate((widget) =>
            widget is SingleChildScrollView &&
            widget.scrollDirection == Axis.horizontal &&
            widget.child is Table),
        findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('only a known unsent message can be retried after syncing',
      (tester) async {
    final gateway = await openChat(tester);
    gateway.nextSendError = const ChatSendException(safeToRetry: true);
    await tester.enterText(find.byType(TextField), 'retry sample');
    await tester.pump();
    await tester.tap(find.byTooltip('发送指令'));
    await tester.pumpAndSettle();
    expect(find.text('未送达'), findsOneWidget);
    final reads = gateway.historyReads;
    gateway.nextSendError = const ChatSendException(safeToRetry: false);
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(gateway.sentCount, 2);
    expect(gateway.historyReads, greaterThan(reads));
    expect(find.text('送达待确认'), findsOneWidget);
    expect(find.text('重试'), findsNothing);
  });

  testWidgets(
      'resumed replies recover partial text and ignore another tab’s events',
      (tester) async {
    final gateway = await openChat(tester);
    gateway.events.add({
      'type': 'resume_snapshot',
      'chat_session_id': 'one',
      'inflight': {'assistant': '已恢复的正文'},
    });
    gateway.events.add({
      'type': 'content',
      'chat_session_id': 'two',
      'content': '其他会话的正文',
    });
    gateway.events.add({'type': 'done', 'chat_session_id': 'one'});
    await tester.pumpAndSettle();
    expect(find.text('已恢复的正文', findRichText: true), findsOneWidget);
    expect(find.text('其他会话的正文', findRichText: true), findsNothing);
  });

  testWidgets('an attachment failure keeps the text and file ready to retry',
      (tester) async {
    const files = MethodChannel('com.hermes.mobile/files');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(files, (call) async {
      if (call.method == 'pickFiles') {
        return [
          {
            'name': 'notes.txt',
            'bytes': Uint8List.fromList([65])
          }
        ];
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(files, null));
    final gateway = await openChat(tester);
    gateway.failAttachment = true;
    await tester.enterText(find.byType(TextField), 'keep this draft');
    await tester.tap(find.byTooltip('功能菜单与附件'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('从相册或设备选择文件'));
    await tester.pumpAndSettle();
    expect(find.text('notes.txt'), findsOneWidget);
    await tester.tap(find.byTooltip('发送指令'));
    await tester.pump();
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text,
        'keep this draft');
    expect(find.text('notes.txt'), findsOneWidget);
    expect(gateway.sentCount, 0);
  });
}
