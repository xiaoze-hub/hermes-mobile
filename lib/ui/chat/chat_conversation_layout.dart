import 'package:flutter/material.dart';

class ChatConversationLayout extends StatelessWidget {
  const ChatConversationLayout({
    super.key,
    required this.messages,
    required this.composer,
    this.activity,
    this.onJumpToLatest,
  });

  final Widget messages;
  final Widget composer;
  final Widget? activity;
  final VoidCallback? onJumpToLatest;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (activity case final Widget banner)
            ConstrainedBox(
              constraints:
                  BoxConstraints(maxHeight: constraints.maxHeight * .3),
              child: SingleChildScrollView(primary: false, child: banner),
            ),
          Expanded(
            child: Stack(
              fit: StackFit.expand,
              children: [
                messages,
                if (onJumpToLatest != null)
                  PositionedDirectional(
                    end: 16,
                    bottom: 8,
                    child: FilledButton.tonalIcon(
                      onPressed: onJumpToLatest,
                      icon: const Icon(Icons.arrow_downward_rounded, size: 18),
                      label: const Text('返回最新'),
                    ),
                  ),
              ],
            ),
          ),
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: constraints.maxHeight * .65),
            child: SingleChildScrollView(
              primary: false,
              reverse: true,
              child: composer,
            ),
          ),
        ],
      ),
    );
  }
}
