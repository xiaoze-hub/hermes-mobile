import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/theme.dart';
import '../../models/chat_message.dart';
import '../hermes_sheet.dart';
import 'ansi_terminal_view.dart';
import 'diff_card_view.dart';
import 'thinking_bubble.dart';

class ReplyActivity extends StatelessWidget {
  const ReplyActivity({
    super.key,
    required this.calls,
    required this.thinking,
  });

  final List<ToolCallInfo> calls;
  final String thinking;

  @override
  Widget build(BuildContext context) {
    final failures = calls.where((call) => call.hasFailed).length;
    final running = calls.any((call) => call.isRunning);
    final label = running
        ? '执行过程 · 正在调用工具'
        : calls.isEmpty
            ? '执行过程 · 思考'
            : '执行过程 · ${calls.length} 项工具调用';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (failures > 0)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              children: [
                Icon(Icons.error_outline, size: 16, color: context.hermes.danger),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    '$failures 项工具执行失败',
                    style: TextStyle(color: context.hermes.danger, fontSize: 13),
                  ),
                ),
              ],
            ),
          ),
        ListTile(
          leading: const Icon(Icons.terminal_rounded, size: 18),
          title: Text(
            label,
            style: TextStyle(color: context.hermes.textMuted, fontSize: 13),
          ),
          dense: true,
          minLeadingWidth: 16,
          contentPadding: EdgeInsets.zero,
          trailing: const Icon(Icons.expand_more_rounded, size: 18),
          onTap: () => _showDetails(context),
        ),
      ],
    );
  }

  void _showDetails(BuildContext context) {
    showHermesSheet<void>(
      context,
      (sheetContext) => FractionallySizedBox(
        heightFactor: .76,
        child: SafeArea(
          top: false,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Text('执行过程',
                          style: Theme.of(sheetContext).textTheme.titleLarge),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close),
                      tooltip: '关闭执行过程',
                      onPressed: () => Navigator.pop(sheetContext),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                  children: [
                    if (thinking.isNotEmpty) ThinkingBubble(thinking: thinking),
                    for (final call in calls)
                      ToolCard(key: ValueKey(call.id), toolCall: call),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class ToolCard extends StatefulWidget {
  final ToolCallInfo toolCall;

  const ToolCard({super.key, required this.toolCall});

  @override
  State<ToolCard> createState() => _ToolCardState();
}

class _ToolCardState extends State<ToolCard> {
  bool _expanded = false;
  bool _showRawJson = false;

  void _copyText(String text, String label) {
    if (text.isNotEmpty) {
      Clipboard.setData(ClipboardData(text: text));
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('已复制 $label'),
          duration: const Duration(seconds: 1),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Widget _buildLogPreview(String output) {
    final lines = const LineSplitter().convert(output);
    final preview = lines.take(6).join('\n');
    final truncated = lines.length > 6 || preview.length > 1000;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AnsiTerminalView(
          text: truncated ? '${preview.substring(0, preview.length.clamp(0, 1000))}…' : preview,
          maxLines: 6,
        ),
        if (truncated)
          TextButton(
            onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
              builder: (_) => Scaffold(
                appBar: AppBar(title: const Text('执行日志')),
                body: SafeArea(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(16),
                    child: AnsiTerminalView(text: output),
                  ),
                ),
              ),
            )),
            child: const Text('查看完整日志'),
          ),
      ],
    );
  }

  (IconData, Color) _getCategoryMeta(ToolCategory category) {
    switch (category) {
      case ToolCategory.subagent:
        return (Icons.smart_toy_rounded, context.hermes.textMuted);
      case ToolCategory.cron:
        return (Icons.schedule_rounded, context.hermes.warning);
      case ToolCategory.daemon:
        return (Icons.memory_rounded, context.hermes.textMuted);
      case ToolCategory.bash:
        return (Icons.terminal_rounded, context.hermes.accent);
      case ToolCategory.python:
        return (Icons.code_rounded, context.hermes.primaryLight);
      case ToolCategory.web:
        return (Icons.travel_explore_rounded, context.hermes.textMuted);
      case ToolCategory.io:
        return (Icons.folder_open_rounded, context.hermes.accent);
      case ToolCategory.system:
        return (Icons.settings_suggest_rounded, context.hermes.textMuted);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tool = widget.toolCall;
    final isRunning = tool.isRunning;
    final (icon, accentColor) = _getCategoryMeta(tool.category);
    final completedColor = tool.hasFailed ? context.hermes.danger : context.hermes.accent;
    final categoryName = tool.humanCategoryName;
    final summary = tool.humanActionSummary;
    final hasResult = tool.result != null && tool.result!.trim().isNotEmpty;

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: context.hermes.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isRunning
              ? accentColor.withOpacity(0.45)
              : context.hermes.borderSubtle,
          width: 1,
        ),
        boxShadow: isRunning
            ? [
                BoxShadow(
                  color: accentColor.withOpacity(0.08),
                  blurRadius: 10,
                  spreadRadius: 1,
                )
              ]
            : null,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 1. 顶部极简状态条 (Collapsed Header - 始终展示，轻量优雅)
          InkWell(
            onTap: () {
              HapticFeedback.selectionClick();
              setState(() => _expanded = !_expanded);
            },
            borderRadius: BorderRadius.circular(13),
            splashColor: accentColor.withOpacity(0.08),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Row(
                children: [
                  // 类别微图标
                  Container(
                    width: 30,
                    height: 30,
                    decoration: BoxDecoration(
                      color: accentColor.withOpacity(0.12),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: accentColor.withOpacity(0.25),
                        width: 0.8,
                      ),
                    ),
                    child: Icon(icon, size: 16, color: accentColor),
                  ),
                  const SizedBox(width: 10),

                  // 动作概要与分类名
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          summary,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: context.hermes.textMain,
                            letterSpacing: 0.1,
                          ),
                        ),
                        const SizedBox(height: 1.5),
                        Text(
                          categoryName,
                          style: TextStyle(
                            fontSize: 10.5,
                            color: context.hermes.textDim,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),

                  // 状态胶囊 (运行中 / 已完成)
                  if (isRunning) ...[
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 7, vertical: 3),
                      decoration: BoxDecoration(
                        color: accentColor.withOpacity(0.12),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SizedBox(
                            width: 9,
                            height: 9,
                            child: CircularProgressIndicator(
                              strokeWidth: 1.5,
                              color: accentColor,
                            ),
                          ),
                          const SizedBox(width: 4),
                          Text(
                            tool.category == ToolCategory.daemon
                                ? '后台运行'
                                : '执行中',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w500,
                              color: accentColor,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ] else ...[
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 7, vertical: 3),
                      decoration: BoxDecoration(
                        color: completedColor.withOpacity(0.1),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(tool.hasFailed ? Icons.error_outline : Icons.check_rounded,
                              size: 11, color: completedColor),
                          const SizedBox(width: 3),
                          Text(
                            tool.hasFailed ? '失败' : '完成',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w500,
                              color: completedColor,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],

                  const SizedBox(width: 6),
                  AnimatedRotation(
                    turns: _expanded ? 0.5 : 0.0,
                    duration: const Duration(milliseconds: 200),
                    child: Icon(
                      Icons.keyboard_arrow_down_rounded,
                      size: 18,
                      color: context.hermes.textMuted,
                    ),
                  ),
                ],
              ),
            ),
          ),

          // 2. 展开后的技术详情 (惰性按需渲染：未展开时零构建开销，保证长列表 60fps 滑动)
          AnimatedSize(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: !_expanded
                ? const SizedBox(width: double.infinity, height: 0)
                : Container(
                    width: double.infinity,
                    decoration: BoxDecoration(
                      border: Border(
                        top: BorderSide(
                          color: context.hermes.borderSubtle,
                          width: 0.8,
                        ),
                      ),
                    ),
                    padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // 指令内容呈现 (人性化终端栏)
                        if (tool.arguments.isNotEmpty) ...[
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                '执行指令与参数',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: context.hermes.textMuted,
                                ),
                              ),
                              IconButton(
                                icon: Icon(Icons.copy_rounded,
                                    size: 13, color: context.hermes.textDim),
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(),
                                tooltip: '复制指令',
                                onPressed: () =>
                                    _copyText(tool.humanActionSummary, '指令'),
                              ),
                            ],
                          ),
                          const SizedBox(height: 5),
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.symmetric(
                                horizontal: 10, vertical: 8),
                            decoration: BoxDecoration(
                              color: context.hermes.background,
                              borderRadius: BorderRadius.circular(9),
                              border:
                                  Border.all(color: context.hermes.borderSubtle),
                            ),
                            child: SelectableText(
                              tool.humanActionSummary,
                              style: TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 11.5,
                                color: context.hermes.textMain,
                                height: 1.4,
                              ),
                            ),
                          ),
                        ],

                        // 产出展示：Diff 差异卡片 或 ANSI 终端日志
                        if (hasResult) ...[
                          const SizedBox(height: 10),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                tool.isDiff ? '代码变更对比 (Diff)' : '执行日志与输出',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: context.hermes.textMuted,
                                ),
                              ),
                              IconButton(
                                icon: Icon(Icons.copy_rounded,
                                    size: 13, color: context.hermes.textDim),
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(),
                                tooltip: '复制输出结果',
                                onPressed: () =>
                                    _copyText(tool.result!, '输出日志'),
                              ),
                            ],
                          ),
                          const SizedBox(height: 5),
                          if (tool.isDiff)
                            DiffCardView(diffText: tool.result!)
                          else
                            _buildLogPreview(tool.result!),
                        ],

                        // 3. 底层 Raw JSON 调试参数 (渐进折叠收纳)
                        const SizedBox(height: 8),
                        InkWell(
                          onTap: () =>
                              setState(() => _showRawJson = !_showRawJson),
                          borderRadius: BorderRadius.circular(6),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 3),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  _showRawJson
                                      ? Icons.arrow_drop_down_rounded
                                      : Icons.arrow_right_rounded,
                                  size: 16,
                                  color: context.hermes.textDim,
                                ),
                                Text(
                                  _showRawJson
                                      ? '收起底层参数 (JSON)'
                                      : '查看底层参数 (JSON)',
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    color: context.hermes.textDim,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),

                        if (_showRawJson) ...[
                          const SizedBox(height: 4),
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: context.hermes.background,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                  color: context.hermes.borderSubtle
                                      .withOpacity(0.5)),
                            ),
                            child: SelectableText(
                              _prettifyJson(tool.arguments),
                              style: TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 10,
                                color: context.hermes.textMuted,
                                height: 1.35,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  String _prettifyJson(String raw) {
    try {
      final decoded = jsonDecode(raw);
      const encoder = JsonEncoder.withIndent('  ');
      return encoder.convert(decoded);
    } catch (_) {
      return raw;
    }
  }
}
