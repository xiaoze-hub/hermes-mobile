import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/theme.dart';

class DiffCardView extends StatelessWidget {
  final String diffText;

  const DiffCardView({super.key, required this.diffText});

  @override
  Widget build(BuildContext context) {
    final lines = diffText.split('\n');
    int additions = 0;
    int deletions = 0;
    String fileName = 'Code Patch';

    for (final line in lines) {
      if (line.startsWith('+++ b/')) {
        fileName = line.replaceFirst('+++ b/', '').trim();
      } else if (line.startsWith('+') && !line.startsWith('+++')) {
        additions++;
      } else if (line.startsWith('-') && !line.startsWith('---')) {
        deletions++;
      }
    }

    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: context.hermes.background,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: context.hermes.borderSubtle, width: 0.8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Diff 顶部标题栏与改动统计
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            decoration: BoxDecoration(
              color: context.hermes.surface,
              borderRadius: const BorderRadius.vertical(top: Radius.circular(9)),
            ),
            child: Row(
              children: [
                Icon(Icons.difference_rounded,
                    size: 13, color: context.hermes.primaryLight),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    fileName,
                    style: TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                      color: context.hermes.textMain,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (additions > 0)
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                    decoration: BoxDecoration(
                      color: context.hermes.accent.withOpacity(0.18),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(
                      '+$additions',
                      style: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 10,
                        fontWeight: FontWeight.bold,
                        color: context.hermes.accent,
                      ),
                    ),
                  ),
                if (deletions > 0) ...[
                  const SizedBox(width: 4),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                    decoration: BoxDecoration(
                      color: context.hermes.danger.withOpacity(0.18),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(
                      '-$deletions',
                      style: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 10,
                        fontWeight: FontWeight.bold,
                        color: context.hermes.danger,
                      ),
                    ),
                  ),
                ],
                const SizedBox(width: 6),
                IconButton(
                  icon: Icon(Icons.copy_rounded,
                      size: 13, color: context.hermes.textDim),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(),
                  tooltip: '复制完整 Diff 补丁',
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: diffText));
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('已复制 Diff 补丁内容'),
                        duration: Duration(seconds: 1),
                        behavior: SnackBarBehavior.floating,
                      ),
                    );
                  },
                ),
              ],
            ),
          ),

          // Diff 行列表
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: lines.map((line) {
                Color? bg;
                Color textColor = context.hermes.textMain;
                FontWeight weight = FontWeight.normal;

                if (line.startsWith('+') && !line.startsWith('+++')) {
                  bg = context.hermes.accent.withOpacity(0.13);
                  textColor = context.hermes.accent;
                } else if (line.startsWith('-') && !line.startsWith('---')) {
                  bg = context.hermes.danger.withOpacity(0.13);
                  textColor = context.hermes.danger;
                } else if (line.startsWith('@@')) {
                  bg = context.hermes.cyan.withOpacity(0.09);
                  textColor = context.hermes.textMuted;
                  weight = FontWeight.bold;
                } else if (line.startsWith('diff --git') ||
                    line.startsWith('index ') ||
                    line.startsWith('---') ||
                    line.startsWith('+++')) {
                  textColor = context.hermes.textDim;
                  weight = FontWeight.w600;
                }

                return Container(
                  width: double.infinity,
                  color: bg,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 1.5),
                  child: SelectableText(
                    line,
                    style: TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 11,
                      color: textColor,
                      fontWeight: weight,
                      height: 1.35,
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
        ],
      ),
    );
  }
}
