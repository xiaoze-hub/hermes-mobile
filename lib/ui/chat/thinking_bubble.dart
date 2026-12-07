import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/theme.dart';

class ThinkingBubble extends StatefulWidget {
  final String thinking;
  final bool isStreaming;

  const ThinkingBubble({
    super.key,
    required this.thinking,
    this.isStreaming = false,
  });

  @override
  State<ThinkingBubble> createState() => _ThinkingBubbleState();
}

class _ThinkingBubbleState extends State<ThinkingBubble>
    with SingleTickerProviderStateMixin {
  bool _expanded = false;
  late AnimationController _pulseController;
  late Animation<double> _pulseAnimation;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    )..repeat(reverse: true);

    _pulseAnimation = Tween<double>(begin: 0.35, end: 1.0).animate(
      CurvedAnimation(parent: _pulseController, curve: Curves.easeInOut),
    );
  }

  @override
  void dispose() {
    _pulseController.dispose();
    super.dispose();
  }

  void _copyThinking() {
    if (widget.thinking.isNotEmpty) {
      Clipboard.setData(ClipboardData(text: widget.thinking));
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('已复制思考推导过程到剪贴板'),
          duration: Duration(seconds: 1),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.thinking.isEmpty && !widget.isStreaming) {
      return const SizedBox.shrink();
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: context.hermes.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: widget.isStreaming
              ? context.hermes.warning.withOpacity(0.4)
              : context.hermes.borderSubtle,
          width: 1,
        ),
        boxShadow:
            widget.isStreaming ? [context.hermes.thinkingGlow] : null,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 头部交互胶囊条
          InkWell(
            onTap: () => setState(() => _expanded = !_expanded),
            borderRadius: BorderRadius.circular(13),
            splashColor: context.hermes.warning.withOpacity(0.08),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Row(
                children: [
                  // 呼吸式琥珀微光圆点
                  if (widget.isStreaming)
                    AnimatedBuilder(
                      animation: _pulseAnimation,
                      builder: (context, child) {
                        return Container(
                          width: 8,
                          height: 8,
                          margin: const EdgeInsets.only(right: 8),
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: context.hermes.warning
                                .withOpacity(_pulseAnimation.value),
                            boxShadow: [
                              BoxShadow(
                                color: context.hermes.warning
                                    .withOpacity(_pulseAnimation.value * 0.6),
                                blurRadius: 6,
                                spreadRadius: 1,
                              ),
                            ],
                          ),
                        );
                      },
                    )
                  else
                    Container(
                      width: 8,
                      height: 8,
                      margin: const EdgeInsets.only(right: 8),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: context.hermes.warning,
                      ),
                    ),

                  Text(
                    widget.isStreaming ? "正在深度推导思考..." : "已完成推导思考",
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 0.1,
                      color: context.hermes.warning,
                    ),
                  ),

                  if (widget.thinking.isNotEmpty && !_expanded) ...[
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 6, vertical: 1.5),
                      decoration: BoxDecoration(
                        color: context.hermes.surfaceLight,
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(
                            color: context.hermes.borderSubtle, width: 0.8),
                      ),
                      child: Text(
                        '${widget.thinking.length} 字',
                        style: TextStyle(
                          fontSize: 10,
                          color: context.hermes.textDim,
                        ),
                      ),
                    ),
                  ],

                  const Spacer(),

                  AnimatedRotation(
                    turns: _expanded ? 0.5 : 0.0,
                    duration: const Duration(milliseconds: 200),
                    curve: Curves.easeInOut,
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

          // 展开的思维链内容
          AnimatedCrossFade(
            firstChild: const SizedBox.shrink(),
            secondChild: Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(14, 8, 14, 12),
              decoration: BoxDecoration(
                border: Border(
                  top: BorderSide(color: context.hermes.borderSubtle, width: 0.8),
                ),
                color: context.hermes.background,
                borderRadius:
                    const BorderRadius.vertical(bottom: Radius.circular(13)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        '推导演进过程',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: context.hermes.textMuted,
                        ),
                      ),
                      IconButton(
                        icon: Icon(Icons.copy_rounded,
                            size: 13, color: context.hermes.textMuted),
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(),
                        tooltip: '复制思考过程',
                        onPressed: _copyThinking,
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Container(
                    padding: const EdgeInsets.only(left: 8),
                    decoration: BoxDecoration(
                      border: Border(
                        left: BorderSide(
                          color: context.hermes.warning.withOpacity(0.4),
                          width: 2,
                        ),
                      ),
                    ),
                    child: SelectableText(
                      widget.thinking,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: context.hermes.textMain,
                        height: 1.55,
                        letterSpacing: 0.1,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            crossFadeState: _expanded
                ? CrossFadeState.showSecond
                : CrossFadeState.showFirst,
            duration: const Duration(milliseconds: 220),
          ),
        ],
      ),
    );
  }
}
