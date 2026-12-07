import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/theme.dart';

class ThinkingBubble extends StatelessWidget {
  const ThinkingBubble({super.key, required this.thinking});

  final String thinking;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text('思考过程',
                    style: TextStyle(color: context.hermes.textMuted)),
              ),
              IconButton(
                icon: const Icon(Icons.copy_outlined, size: 16),
                tooltip: '复制思考过程',
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: thinking));
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('已复制思考过程')),
                  );
                },
              ),
            ],
          ),
          SelectableText(
            thinking,
            style: TextStyle(
              color: context.hermes.textMain,
              fontSize: 13,
              height: 1.5,
            ),
          ),
        ],
      ),
    );
  }
}
