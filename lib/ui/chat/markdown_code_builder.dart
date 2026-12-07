import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import '../../core/theme.dart';

class _MarkdownSegment {
  final bool isCodeBlock;
  final String language;
  final String content;

  const _MarkdownSegment({
    required this.isCodeBlock,
    this.language = '',
    required this.content,
  });
}

/// 增强版 Markdown 渲染组件：
/// - 自动识别围栏代码块（支持流式输出中尚未闭合的代码块）
/// - 为每个代码块提供「语言标签」、「一键复制代码」、「预览」和「填入输入框」操作
/// - 流式输出时底部附带极光呼吸光标
class HermesRichMarkdownView extends StatelessWidget {
  final String data;
  final bool isStreaming;
  final ValueChanged<String>? onStageCommand;

  const HermesRichMarkdownView({
    super.key,
    required this.data,
    this.isStreaming = false,
    this.onStageCommand,
  });

  List<_MarkdownSegment> _parseSegments(String raw) {
    if (raw.isEmpty) return const [];
    final segments = <_MarkdownSegment>[];
    final buffer = StringBuffer();
    final fence = RegExp(r'^ {0,3}(`{3,}|~{3,})(.*)$');
    String? openFence;
    var codeLang = '';

    void addSegment() {
      if (buffer.isNotEmpty) {
        segments.add(_MarkdownSegment(
          isCodeBlock: openFence != null,
          language: codeLang,
          content: buffer.toString().replaceFirst(RegExp(r'\n$'), ''),
        ));
        buffer.clear();
      }
    }

    for (final line in raw.split('\n')) {
      final delimiter = fence.firstMatch(line);
      if (delimiter != null && openFence == null) {
        addSegment();
        openFence = delimiter[1];
        codeLang = delimiter[2]!.trim().split(RegExp(r'\s+')).first;
      } else if (delimiter != null && openFence != null &&
          delimiter[1]!.startsWith(openFence) && delimiter[2]!.trim().isEmpty) {
        addSegment();
        openFence = null;
        codeLang = '';
      } else {
        buffer.writeln(line);
      }
    }

    addSegment();
    return segments;
  }

  @override
  Widget build(BuildContext context) {
    if (data.isEmpty && isStreaming) {
      return const StreamingPulseIndicator();
    }

    final segments = _parseSegments(data);
    final styleSheet = MarkdownStyleSheet.fromTheme(Theme.of(context)).copyWith(
      p: TextStyle(
        fontSize: 15.5,
        color: context.hermes.textMain,
        height: 1.62,
      ),
      blockSpacing: 12,
      tableColumnWidth: const FixedColumnWidth(148),
      tableCellsPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      h1: TextStyle(
        fontSize: 21,
        fontWeight: FontWeight.bold,
        color: context.hermes.textMain,
        height: 1.4,
      ),
      h2: TextStyle(
        fontSize: 18,
        fontWeight: FontWeight.bold,
        color: context.hermes.textMain,
        height: 1.4,
      ),
      h3: TextStyle(
        fontSize: 16,
        fontWeight: FontWeight.bold,
        color: context.hermes.textMain,
        height: 1.4,
      ),
      listBullet: TextStyle(
        fontSize: 14,
        color: context.hermes.accent,
      ),
      blockquoteDecoration: BoxDecoration(
        color: context.hermes.surface.withOpacity(0.6),
        borderRadius: BorderRadius.circular(6),
        border: Border(
          left: BorderSide(color: context.hermes.primaryLight, width: 3),
        ),
      ),
      code: TextStyle(
        fontFamily: 'monospace',
        backgroundColor: context.hermes.surfaceLight,
        fontSize: 12.5,
        color: context.hermes.accent,
      ),
      codeblockDecoration: BoxDecoration(
        color: context.hermes.surface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: context.hermes.borderSubtle),
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < segments.length; i++) ...[
          if (segments[i].isCodeBlock)
            Padding(
              padding: EdgeInsets.only(bottom: i == segments.length - 1 ? 0 : 10, top: i == 0 ? 0 : 4),
              child: _InteractiveCodeBlockCard(
                language: segments[i].language,
                code: segments[i].content,
                onStageCommand: isStreaming ? null : onStageCommand,
              ),
            )
          else if (segments[i].content.trim().isNotEmpty)
            Padding(
              padding: EdgeInsets.only(bottom: i == segments.length - 1 ? 0 : 8),
              child: _ScrollableTableMarkdown(
                data: segments[i].content,
                selectable: true,
                styleSheet: styleSheet,
              ),
            ),
        ],
        if (isStreaming) ...[
          const SizedBox(height: 6),
          const StreamingPulseIndicator(),
        ],
      ],
    );
  }
}

class _ScrollableTableMarkdown extends MarkdownBody {
  const _ScrollableTableMarkdown({
    required super.data,
    super.selectable,
    super.styleSheet,
  });

  @override
  Widget build(BuildContext context, List<Widget>? children) {
    return super.build(context, [
      for (final child in children ?? const <Widget>[])
        if (child is Table)
          SingleChildScrollView(scrollDirection: Axis.horizontal, child: child)
        else
          child,
    ]);
  }
}

class _InteractiveCodeBlockCard extends StatefulWidget {
  final String language;
  final String code;
  final ValueChanged<String>? onStageCommand;

  const _InteractiveCodeBlockCard({
    required this.language,
    required this.code,
    this.onStageCommand,
  });

  @override
  State<_InteractiveCodeBlockCard> createState() =>
      _InteractiveCodeBlockCardState();
}

class _InteractiveCodeBlockCardState extends State<_InteractiveCodeBlockCard> {
  bool _copied = false;
  bool _wrapCode = false;

  bool get _isShellLike {
    final lang = widget.language.toLowerCase();
    return lang == 'bash' ||
        lang == 'sh' ||
        lang == 'shell' ||
        lang == 'zsh' ||
        lang == 'console';
  }

  void _handleCopy() {
    HapticFeedback.lightImpact();
    Clipboard.setData(ClipboardData(text: widget.code));
    setState(() => _copied = true);
    Future.delayed(const Duration(seconds: 2), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  Widget _code(BuildContext context, {required bool wrap}) {
    final text = SelectableText(
      widget.code,
      style: TextStyle(
        fontFamily: 'monospace',
        fontSize: 13,
        color: context.hermes.textMain,
        height: 1.5,
      ),
    );
    if (wrap) return Padding(padding: const EdgeInsets.all(12), child: text);
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.all(12),
      child: text,
    );
  }

  void _showFullCode(String language) {
    var wrap = _wrapCode;
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => StatefulBuilder(
        builder: (context, setPreviewState) => Scaffold(
          appBar: AppBar(
            title: Text(language),
            actions: [
              IconButton(
                tooltip: wrap ? '关闭自动换行' : '开启自动换行',
                icon: Icon(wrap ? Icons.wrap_text : Icons.notes),
                onPressed: () => setPreviewState(() => wrap = !wrap),
              ),
              IconButton(
                tooltip: '复制代码',
                icon: const Icon(Icons.copy_outlined),
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: widget.code));
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('已复制代码')),
                  );
                },
              ),
            ],
          ),
          body: SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(4),
              child: _code(context, wrap: wrap),
            ),
          ),
        ),
      ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final language = widget.language.isEmpty ? 'code' : widget.language;
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: context.hermes.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: context.hermes.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsetsDirectional.only(start: 12),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    language,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: context.hermes.textMuted, fontSize: 12),
                  ),
                ),
                IconButton(
                  tooltip: _copied ? '已复制' : '复制代码',
                  icon: Icon(_copied ? Icons.check_rounded : Icons.copy_outlined, size: 18),
                  onPressed: _handleCopy,
                ),
                PopupMenuButton<String>(
                  tooltip: '代码操作',
                  onSelected: (action) {
                    if (action == 'preview') {
                      _showFullCode(language);
                    } else if (action == 'wrap') {
                      setState(() => _wrapCode = !_wrapCode);
                    } else {
                      widget.onStageCommand?.call(
                        '请在终端执行以下命令并汇报结果：\n~~~bash\n${widget.code.trim()}\n~~~',
                      );
                    }
                  },
                  itemBuilder: (_) => [
                    const PopupMenuItem(value: 'preview', child: Text('全屏预览')),
                    CheckedPopupMenuItem(
                      value: 'wrap', checked: _wrapCode, child: const Text('自动换行'),
                    ),
                    if (_isShellLike && widget.onStageCommand != null && widget.code.trim().isNotEmpty)
                      const PopupMenuItem(value: 'draft', child: Text('填入输入框')),
                  ],
                ),
              ],
            ),
          ),
          const Divider(),
          _code(context, wrap: _wrapCode),
        ],
      ),
    );
  }
}

/// 流式生成时的极光呼吸指示器
class StreamingPulseIndicator extends StatefulWidget {
  const StreamingPulseIndicator({super.key});

  @override
  State<StreamingPulseIndicator> createState() =>
      _StreamingPulseIndicatorState();
}

class _StreamingPulseIndicatorState extends State<StreamingPulseIndicator>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: Tween<double>(begin: 0.35, end: 1.0).animate(
        CurvedAnimation(parent: _controller, curve: Curves.easeInOut),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: context.hermes.accent,
              boxShadow: [
                BoxShadow(
                  color: context.hermes.accent.withOpacity(0.5),
                  blurRadius: 6,
                  spreadRadius: 1,
                ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          Text(
            'Hermes 正在实时生成...',
            style: TextStyle(
              fontSize: 11,
              color: context.hermes.accent,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}

/// 会话首次同步时的微光骨架屏（替代单调的转圈等待）
class ChatShimmerSkeleton extends StatefulWidget {
  const ChatShimmerSkeleton({super.key});

  @override
  State<ChatShimmerSkeleton> createState() => _ChatShimmerSkeletonState();
}

class _ChatShimmerSkeletonState extends State<ChatShimmerSkeleton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1100),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Widget _buildBubbleSkeleton({
    required bool isUser,
    required double widthFactor,
    required double height,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Row(
        mainAxisAlignment:
            isUser ? MainAxisAlignment.end : MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!isUser) ...[
            Container(
              width: 30,
              height: 30,
              margin: const EdgeInsets.only(right: 10),
              decoration: BoxDecoration(
                color: context.hermes.surfaceLight,
                borderRadius: BorderRadius.circular(9),
              ),
            ),
          ],
          Flexible(
            child: FractionallySizedBox(
              widthFactor: widthFactor,
              child: Container(
                height: height,
                decoration: BoxDecoration(
                  color: isUser
                      ? context.hermes.primary.withOpacity(0.18)
                      : context.hermes.surfaceElevated,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: context.hermes.borderSubtle),
                ),
              ),
            ),
          ),
          if (isUser) ...[
            Container(
              width: 30,
              height: 30,
              margin: const EdgeInsets.only(left: 10),
              decoration: BoxDecoration(
                color: context.hermes.surfaceLight,
                borderRadius: BorderRadius.circular(9),
              ),
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: Tween<double>(begin: 0.45, end: 0.9).animate(
        CurvedAnimation(parent: _controller, curve: Curves.easeInOut),
      ),
      child: ListView(
        reverse: true,
        padding: const EdgeInsets.fromLTRB(14, 20, 14, 150),
        children: [
          _buildBubbleSkeleton(isUser: false, widthFactor: 0.84, height: 110),
          _buildBubbleSkeleton(isUser: true, widthFactor: 0.56, height: 46),
          _buildBubbleSkeleton(isUser: false, widthFactor: 0.76, height: 82),
          _buildBubbleSkeleton(isUser: true, widthFactor: 0.62, height: 46),
        ],
      ),
    );
  }
}

/// 全屏图片缩放预览器（支持双指缩放与平移查看细节）
class FullScreenImageViewer extends StatelessWidget {
  final String title;
  final Uint8List bytes;

  const FullScreenImageViewer({
    super.key,
    required this.title,
    required this.bytes,
  });

  static void show(BuildContext context, {required String title, required Uint8List bytes}) {
    Navigator.of(context).push(
      PageRouteBuilder(
        opaque: false,
        barrierDismissible: true,
        barrierColor: Colors.black.withOpacity(0.92),
        pageBuilder: (ctx, anim, _) => FadeTransition(
          opacity: anim,
          child: FullScreenImageViewer(title: title, bytes: bytes),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        backgroundColor: Colors.black54,
        title: Text(
          title,
          style: const TextStyle(fontSize: 14, color: Colors.white),
        ),
        leading: IconButton(
          icon: const Icon(Icons.close_rounded, color: Colors.white),
          onPressed: () => Navigator.of(context).pop(),
        ),
      ),
      body: Center(
        child: InteractiveViewer(
          minScale: 0.6,
          maxScale: 4.5,
          child: Image.memory(
            bytes,
            fit: BoxFit.contain,
          ),
        ),
      ),
    );
  }
}
