import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_mobile/core/storage.dart';
import 'package:hermes_mobile/core/draft_attachment_store.dart';
import 'package:hermes_mobile/core/theme.dart';
import 'package:hermes_mobile/main.dart';
import 'package:hermes_mobile/models/chat_message.dart';
import 'package:hermes_mobile/models/chat_picked_file.dart';
import 'package:hermes_mobile/models/session.dart';
import 'package:hermes_mobile/services/hermes_gateway_service.dart';
import 'package:hermes_mobile/ui/chat/chat_screen.dart';
import 'package:hermes_mobile/ui/chat/chat_reply_reader.dart';
import 'package:hermes_mobile/ui/chat/markdown_code_builder.dart';
import 'package:hermes_mobile/ui/chat/session_tab_strip.dart';
import 'package:hermes_mobile/ui/chat/tool_card.dart';
import 'package:hermes_mobile/ui/sessions/session_drawer.dart';
import 'package:hermes_mobile/ui/settings/agent_workspace_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _ChatGateway extends HermesGatewayService {
  _ChatGateway(this.historySize, {this.history})
      : super(serverUrl: 'https://example.test', token: '');

  final int historySize;
  final List<Map<String, dynamic>>? history;

  final _status = StreamController<ConnectionStatus>.broadcast();
  final events = StreamController<Map<String, dynamic>>.broadcast();
  var sentCount = 0;
  var connectCount = 0;
  var historyReads = 0;
  ChatSendException? nextSendError;
  bool failAttachment = false;
  Completer<void>? submitted;
  final sentImages = <List<ChatImageAttachment>>[];

  @override
  Stream<ConnectionStatus> get statusStream => _status.stream;

  @override
  Stream<Map<String, dynamic>> get streamEvents => events.stream;

  @override
  Future<void> connectWebSocket(String sessionId) async {
    connectCount++;
    reportConnection(ConnectionStatus.connected);
  }

  void reportConnection(ConnectionStatus status) => _status.add(status);

  @override
  Future<List<HermesSession>> getSessions() async => [
        HermesSession(id: 'one', title: '会话一', updatedAt: DateTime.utc(2025)),
        HermesSession(id: 'two', title: '会话二', updatedAt: DateTime.utc(2025)),
      ];

  @override
  Future<Map<String, dynamic>> getModelInfo() async => {};

  @override
  Future<Map<String, dynamic>> getModelOptions({bool refresh = false}) async =>
      {
        'providers': [
          {
            'slug': 'test',
            'models': ['test-model']
          },
        ],
      };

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
    if (history case final List<Map<String, dynamic>> rows) {
      final end = (rows.length - offset).clamp(0, rows.length);
      return rows.sublist((end - limit).clamp(0, end), end);
    }
    final end = (historySize - offset).clamp(0, historySize);
    final start = (end - limit).clamp(0, end);
    return List.generate(end - start, (row) {
      final index = start + row;
      final latest = index == historySize - 1 && sessionId == 'one';
      return {
        'id': '$sessionId-$index',
        'role': 'assistant',
        'timestamp': 1760200000 + index,
        'content': latest
            ? '最新回复\n\n```bash\necho hello\n```'
            : '历史记录 $sessionId $index\n\n${'一段用于验证滚动定位的正文。' * 7}',
        if (latest) 'thinking': '正在检查示例数据',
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
  Future<void> sendMessage({
    required String sessionId,
    required String text,
    List<ChatImageAttachment> images = const [],
  }) async {
    sentCount++;
    sentImages.add(images);
    submitted?.complete();
    submitted = null;
    final error = nextSendError;
    nextSendError = null;
    if (error != null) throw error;
  }

  @override
  Future<dynamic> attachImage({
    required String sessionId,
    required String name,
    required String base64,
  }) async => {
        'attached': true,
        'path': '/gateway/images/upload.png',
        'mime': 'image/png',
      };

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
  TestWidgetsFlutterBinding.ensureInitialized();
  const filesChannel = MethodChannel('com.hermes.mobile/files');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  setUp(() {
    messenger.setMockMethodCallHandler(filesChannel, (_) async => null);
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });

  final messages =
      find.byWidgetPredicate((widget) => widget is ListView && widget.reverse);

  Future<_ChatGateway> openChat(WidgetTester tester,
      {double width = 400, double textScale = 1, int historySize = 38,
        List<Map<String, dynamic>>? history}) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(width, 840);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetViewInsets);
    final gateway = _ChatGateway(historySize, history: history);
    addTearDown(gateway.dispose);
    await tester.pumpWidget(MaterialApp(
      theme: HermesTheme.darkTheme,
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

  testWidgets('appearance follows the system and preserves the open draft',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 840);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final platform = tester.binding.platformDispatcher;
    platform.platformBrightnessTestValue = Brightness.light;
    addTearDown(platform.clearPlatformBrightnessTestValue);
    final gateway = _ChatGateway(2);
    addTearDown(gateway.dispose);
    final storage = HermesStorage();
    const filesChannel = MethodChannel('com.hermes.mobile/files');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(filesChannel, (_) async => null);
    addTearDown(() => messenger.setMockMethodCallHandler(filesChannel, null));

    await tester.pumpWidget(HermesMobileApp(gatewayService: gateway));
    await tester.pumpAndSettle();
    final chat = find.byType(ChatScreen);
    final draft = find.byType(TextField);
    expect(await storage.loadThemeMode(), ThemeMode.dark);
    expect(Theme.of(tester.element(chat)).brightness, Brightness.dark);
    await tester.enterText(draft, '保留这条草稿');
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('更多'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('设置'));
    await tester.pumpAndSettle();

    final update = find.widgetWithText(ListTile, '检查更新');
    expect(update.hitTestable(), findsOneWidget);
    expect(find.widgetWithText(SwitchListTile, '通知'), findsOneWidget);
    await tester.tap(find.widgetWithText(ListTile, '网关'));
    await tester.pumpAndSettle();
    expect(find.text('切换节点'), findsOneWidget);
    expect(find.text('编辑网关'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    Future<void> chooseAppearance(String label) async {
      await tester.tap(find.text('外观'));
      await tester.pumpAndSettle();
      final option = find.descendant(
          of: find.byType(SimpleDialog), matching: find.text(label));
      await tester.tap(option);
      await tester.pumpAndSettle();
    }

    await chooseAppearance('暖白浅色');
    expect(await storage.loadThemeMode(), ThemeMode.light);
    final setting = find.widgetWithText(ListTile, '外观');
    expect(tester.element(setting).hermes.background,
        HermesTheme.warmWhite.background);

    platform.platformBrightnessTestValue = Brightness.dark;
    await tester.pumpAndSettle();
    expect(Theme.of(tester.element(setting)).brightness, Brightness.light);
    await chooseAppearance('跟随系统');
    expect(await storage.loadThemeMode(), ThemeMode.system);
    expect(Theme.of(tester.element(setting)).brightness, Brightness.dark);

    platform.platformBrightnessTestValue = Brightness.light;
    await tester.pumpAndSettle();
    expect(Theme.of(tester.element(setting)).brightness, Brightness.light);
    expect(await storage.loadThemeMode(), ThemeMode.system);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(tester.element(chat).hermes.background,
        HermesTheme.warmWhite.background);
    expect(tester.widget<TextField>(draft).controller!.text, '保留这条草稿');

    final code = find.widgetWithText(SelectableText, 'echo hello');
    await tester.tap(find.byTooltip('代码操作'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('全屏预览'));
    await tester.pumpAndSettle();
    expect(tester.widget<SelectableText>(code).style?.color,
        HermesTheme.warmWhite.textMain);

    platform.platformBrightnessTestValue = Brightness.dark;
    await tester.pumpAndSettle();
    expect(tester.widget<SelectableText>(code).style?.color,
        HermesTheme.warmStone.textMain);
  });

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

  testWidgets('empty-chat examples add an editable draft without sending',
      (tester) async {
    final gateway = await openChat(tester, width: 320, historySize: 0);
    final input = find.byType(TextField);
    await tester.enterText(input, '我的问题');
    await tester.tap(find.text('检查服务器状态'));
    await tester.pumpAndSettle();
    final draft = tester.widget<TextField>(input).controller!.text;
    expect(draft, startsWith('我的问题\n\n'));
    expect(draft, contains('CPU、内存、磁盘'));
    expect(gateway.sentCount, 0);
    expect(tester.takeException(), isNull);

    await tester.tap(find.byTooltip('添加附件'));
    await tester.pumpAndSettle();
    final tiles = find.descendant(
      of: find.byType(BottomSheet),
      matching: find.byType(ListTile),
    );
    expect(tiles, findsNWidgets(2));
    expect(find.text('拍照'), findsOneWidget);
    expect(find.text('选择文件'), findsOneWidget);
  });

  testWidgets('retrying a lost connection keeps the current draft',
      (tester) async {
    final gateway = await openChat(tester, width: 320, historySize: 2);
    final input = find.byType(TextField);
    await tester.enterText(input, '保留这条消息');
    final connections = gateway.connectCount;
    gateway.reportConnection(ConnectionStatus.reconnecting);
    await tester.pumpAndSettle();
    expect(find.text('连接中断，正在重连'), findsOneWidget);

    await tester.tap(find.widgetWithText(TextButton, '重试'));
    await tester.pumpAndSettle();
    expect(gateway.connectCount, connections + 1);
    expect(find.text('连接中断，正在重连'), findsNothing);
    expect(tester.widget<TextField>(input).controller!.text, '保留这条消息');
  });

  testWidgets('opening a session restores its attachment draft in the composer',
      (tester) async {
    final scope = gatewayStorageScope('https://example.test', '');
    final root = (await tester.runAsync(() async {
      final directory = await Directory.systemTemp.createTemp('hermes-chat-');
      await DraftAttachmentStore(directory: directory).save(scope, 'one', [
        ChatPickedFile(name: '草稿.txt', bytes: Uint8List.fromList([65])),
      ]);
      return directory;
    }))!;
    addTearDown(() => root.delete(recursive: true));
    messenger.setMockMethodCallHandler(filesChannel,
        (call) async => call.method == 'getDraftDirectory' ? root.path : null);
    await HermesStorage().saveDraft(scope, 'one', '继续编辑');
    await openChat(tester, historySize: 2);
    final attachment = find.text('草稿.txt');
    for (var i = 0; i < 20 && attachment.evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 15)));
      await tester.pump();
    }
    expect(attachment, findsOneWidget);
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, '继续编辑');
  });

  testWidgets('reopening the app restores the last reading position',
      (tester) async {
    await openChat(tester);
    await tester.drag(messages, const Offset(0, 1020));
    await tester.pumpAndSettle();
    expect(find.text('返回最新'), findsOneWidget);
    final offset = tester.widget<ListView>(messages).controller!.offset;
    final scope = gatewayStorageScope('https://example.test', '');
    expect(await HermesStorage().loadReadingAnchor(scope, 'one'), isNotNull);

    await tester.pumpWidget(const SizedBox());
    await openChat(tester);
    expect(find.text('返回最新'), findsOneWidget);
    expect(tester.widget<ListView>(messages).controller!.offset,
        closeTo(offset, 190));

    await tester.tap(find.text('返回最新'));
    await tester.pumpAndSettle();
    expect(await HermesStorage().loadReadingAnchor(scope, 'one'), isNull);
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
    expect(tabs, findsNothing);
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

  testWidgets('search can fetch older messages and jump to an off-screen match',
      (tester) async {
    final gateway = await openChat(tester, historySize: 105);
    expect(find.text('历史记录 one 2', findRichText: true), findsNothing);
    await tester.tap(find.byTooltip('更多'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('搜索当前对话'));
    await tester.pumpAndSettle();
    final query = find.widgetWithText(TextField, '搜索当前会话');
    await tester.enterText(query, 'one 2\u0020一段');
    await tester.pumpAndSettle();
    expect(find.text('已加载的消息中没有匹配项'), findsOneWidget);
    await tester.tap(find.text('搜索更早消息'));
    await tester.pumpAndSettle();
    expect(gateway.historyReads, 2);
    await tester.tap(find.textContaining('历史记录 one 2 一段'));
    await tester.pumpAndSettle();
    expect(query, findsNothing);
    expect(find.text('历史记录 one 2', findRichText: true).hitTestable(),
        findsOneWidget);
    expect(find.text('返回最新'), findsOneWidget);
  });

  testWidgets(
      'reply outline jumps to a section and ignores headings inside code',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: HermesTheme.darkTheme,
      home: ChatReplyReader(
          content:
              '# 第一节\n\n${'段落内容\n\n' * 40}```bash\n# 代码注释\n```\n\n## 第二节\n\n${'第二节内容\n\n' * 20}'),
    ));
    await tester.tap(find.byTooltip('回复目录'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(PopupMenuItem<int>, '代码注释'), findsNothing);
    await tester.tap(find.widgetWithText(PopupMenuItem<int>, '第二节'));
    await tester.pumpAndSettle();
    expect(find.text('第二节', findRichText: true).hitTestable(), findsOneWidget);
  });

  testWidgets('inline code can switch from horizontal scrolling to wrapping',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: HermesTheme.darkTheme,
      home: Scaffold(
          body: Center(
              child: SizedBox(
        width: 300,
        child: HermesRichMarkdownView(
            data: '~~~bash\n${'long_code ' * 30}\n~~~', isStreaming: false),
      ))),
    ));
    final horizontal = find.byWidgetPredicate((widget) =>
        widget is SingleChildScrollView &&
        widget.scrollDirection == Axis.horizontal);
    expect(horizontal, findsOneWidget);
    await tester.tap(find.byTooltip('代码操作'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(CheckedPopupMenuItem<String>, '自动换行'));
    await tester.pumpAndSettle();
    expect(horizontal, findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('closing the model picker returns to the same reading position',
      (tester) async {
    await openChat(tester);
    await tester.drag(messages, const Offset(0, 530));
    await tester.pumpAndSettle();
    final offset = tester.widget<ListView>(messages).controller!.offset;
    await tester.tap(find.byTooltip('切换模型'));
    await tester.pumpAndSettle();
    expect(find.text('切换执行模型'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('切换执行模型'), findsNothing);
    expect(tester.widget<ListView>(messages).controller!.offset,
        closeTo(offset, 1));
  });

  testWidgets('tool-only history rows share one summary and no timestamp rows',
      (tester) async {
    final gateway = await openChat(tester, history: [
      {'id': 'user', 'role': 'user', 'content': '帮我检查'},
      {
        'id': 'call-a', 'role': 'assistant', 'timestamp': 1760200001,
        'tool_calls': [{'id': 'a', 'name': 'read_first'}],
      },
      {
        'id': 'result-a', 'role': 'tool', 'tool_call_id': 'a',
        'content': 'first result',
      },
      {
        'id': 'call-b', 'role': 'assistant', 'timestamp': 1760200005,
        'thinking': '还有一次检查',
        'tool_calls': [{'id': 'b', 'name': 'read_second'}],
      },
      {
        'id': 'result-b', 'role': 'tool', 'tool_call_id': 'b',
        'content': 'second result', 'is_error': true,
      },
    ]);
    final notice = find.text('执行过程 · 2 项工具调用');
    expect(notice, findsOneWidget);
    expect(find.byType(ReplyActivity), findsOneWidget);
    expect(find.text('执行过程 · 1 项工具调用'), findsNothing);
    expect(find.byWidgetPredicate((widget) => widget is Text &&
        (widget.data ?? '').startsWith('10-11 ')), findsNothing);
    expect(find.text('1 项工具执行失败'), findsOneWidget);
    await tester.tap(notice);
    await tester.pumpAndSettle();
    final details = tester.widgetList<ToolCard>(find.byType(ToolCard)).toList();
    expect(details.map((card) => card.toolCall.result), ['first result', 'second result']);
    expect(find.text('还有一次检查'), findsOneWidget);
    await tester.tap(find.byTooltip('关闭执行过程'));
    await tester.pumpAndSettle();

    gateway.events.add({
      'type': 'resume_snapshot', 'chat_session_id': 'one',
      'inflight': {'assistant': '检查结果'},
    });
    await tester.pump();
    gateway.events.add({'type': 'done', 'chat_session_id': 'one'});
    await tester.pumpAndSettle();
    expect(find.text('检查结果', findRichText: true), findsOneWidget);
    expect(notice, findsOneWidget);
    expect(find.byType(ReplyActivity), findsOneWidget);
  });

  testWidgets('answer precedes tool summary and code actions stage a draft',
      (tester) async {
    final gateway = await openChat(tester);
    final answer = find.text('最新回复', findRichText: true);
    final summary = find.text('执行过程 · 10 项工具调用');
    expect(
        tester.getTopLeft(answer).dy, lessThan(tester.getTopLeft(summary).dy));
    expect(find.byType(ToolCard), findsNothing);
    expect(find.text('1 项工具执行失败'), findsOneWidget);
    expect(find.text('正在检查示例数据'), findsNothing);
    final readingOffset = tester.widget<ListView>(messages).controller!.offset;
    await tester.tap(summary);
    await tester.pumpAndSettle();
    expect(find.byType(ToolCard), findsWidgets);
    expect(find.text('正在检查示例数据'), findsOneWidget);
    await tester.tap(find.byTooltip('关闭执行过程'));
    await tester.pumpAndSettle();
    expect(find.byType(ToolCard), findsNothing);
    expect(tester.widget<ListView>(messages).controller!.offset,
        closeTo(readingOffset, 1));
    final copy = find.byTooltip('复制消息，长按查看更多操作').hitTestable().first;
    await tester.longPress(copy);
    await tester.pumpAndSettle();
    expect(find.text('阅读全文'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('代码操作'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('填入输入框'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text,
        contains('echo hello'));
    expect(gateway.sentCount, 0);
    await tester.tap(find.byTooltip('发送消息'));
    await tester.pump();
    expect(gateway.sentCount, 1);
  });

  testWidgets('workspace links open the scheduled tasks tab', (tester) async {
    await openChat(tester, width: 320, historySize: 2);
    await tester.tap(find.byTooltip('更多'));
    await tester.pumpAndSettle();
    expect(find.text('项目看板'), findsNothing);
    await tester.tap(find.text('工作区'));
    await tester.pumpAndSettle();
    expect(find.text('项目看板'), findsOneWidget);
    expect(find.text('用量与费用'), findsOneWidget);
    await tester.tap(find.text('计划任务'));
    await tester.pumpAndSettle();

    expect(find.byType(AgentWorkspaceScreen), findsOneWidget);
    final tabs = tester.widget<TabBar>(find.byType(TabBar));
    expect((tabs.tabs[tabs.controller!.index] as Tab).text, '定时任务 (Cron)');
  });

  testWidgets('wide layouts keep history beside the open conversation',
      (tester) async {
    await openChat(tester, width: 1040);
    expect(find.text('搜索会话历史'), findsOneWidget);
    expect(tester.getTopLeft(messages).dx, greaterThanOrEqualTo(292));
    await tester.tap(find.byTooltip('会话历史'));
    await tester.pumpAndSettle();
    expect(find.text('搜索会话历史'), findsNothing);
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
    await tester.tap(find.byTooltip('发送消息'));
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
    final readsBeforeSync = gateway.historyReads;
    await tester.tap(find.text('同步状态'));
    await tester.pumpAndSettle();
    expect(gateway.historyReads, greaterThan(readsBeforeSync));
    expect(gateway.sentCount, 2);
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

  testWidgets('an image receipt without a text reference is sent and retried',
      (tester) async {
    const files = MethodChannel('com.hermes.mobile/files');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(files, (call) async {
      if (call.method != 'pickFiles') return null;
      return [
        {
          'name': 'Screenshot_2026-12-06.jpg',
          'bytes': base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGNgYGAAAAAEAAH2FzhVAAAAAElFTkSuQmCC'),
        },
      ];
    });
    addTearDown(() => messenger.setMockMethodCallHandler(files, null));
    final gateway = await openChat(tester, historySize: 2);
    gateway.nextSendError = const ChatSendException(safeToRetry: true);
    await tester.tap(find.byTooltip('添加附件'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('选择文件'));
    await tester.pumpAndSettle();

    await tester.runAsync(() async {
      final submitted = gateway.submitted = Completer<void>();
      await tester.tap(find.byTooltip('发送消息'));
      await submitted.future.timeout(const Duration(seconds: 5));
    });
    await tester.pumpAndSettle();

    expect(gateway.sentImages.single.single.toJson(), {
      'path': '/gateway/images/upload.png',
      'mime': 'image/png',
    });
    await tester.tap(find.widgetWithText(TextButton, '重试'));
    await tester.pump();
    expect(gateway.sentCount, 2);
    expect(gateway.sentImages.last.single.toJson(),
        gateway.sentImages.first.single.toJson());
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
    await tester.tap(find.byTooltip('添加附件'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('选择文件'));
    await tester.pumpAndSettle();
    expect(find.text('notes.txt'), findsOneWidget);
    await tester.tap(find.byTooltip('发送消息'));
    await tester.pump();
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text,
        'keep this draft');
    expect(find.text('notes.txt'), findsOneWidget);
    expect(gateway.sentCount, 0);
  });
}
