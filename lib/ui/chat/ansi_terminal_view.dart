import 'package:flutter/material.dart';
import '../../core/theme.dart';

class AnsiTerminalView extends StatelessWidget {
  final String text;
  final double fontSize;
  final int? maxLines;

  const AnsiTerminalView({
    super.key,
    required this.text,
    this.fontSize = 11.5,
    this.maxLines,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.hermes;
    final isLight = Theme.of(context).brightness == Brightness.light;
    final spans = _parseAnsi(
        text, palette.textMain, isLight ? _lightAnsiColors : _darkAnsiColors);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: context.hermes.background,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: context.hermes.borderSubtle, width: 0.8),
      ),
      child: SelectableText.rich(
        TextSpan(children: spans),
        maxLines: maxLines,
      ),
    );
  }

  static const _lightAnsiColors = [
    Color(0xFF413B35),
    Color(0xFF9A4639),
    Color(0xFF365C46),
    Color(0xFF76531C),
    Color(0xFF345682),
    Color(0xFF674481),
    Color(0xFF37636A),
    Color(0xFF2E2A26),
    Color(0xFF635A52),
    Color(0xFF9E3B30),
    Color(0xFF2E664C),
    Color(0xFF775212),
    Color(0xFF2D5D8B),
    Color(0xFF784B89),
    Color(0xFF2D646E),
    Color(0xFF231F1B),
  ];
  static const _darkAnsiColors = [
    Color(0xFFA49C94),
    Color(0xFFF87171),
    Color(0xFF34D399),
    Color(0xFFFBBF24),
    Color(0xFF60A5FA),
    Color(0xFFC084FC),
    Color(0xFF38BDF8),
    Color(0xFFF3F4F6),
    Color(0xFFB9B0A6),
    Color(0xFFF99590),
    Color(0xFF59E1AF),
    Color(0xFFFFCE65),
    Color(0xFF8EBCFF),
    Color(0xFFD8A3FF),
    Color(0xFF66D8EC),
    Colors.white,
  ];

  List<TextSpan> _parseAnsi(
      String input, Color defaultColor, List<Color> ansiColors) {
    if (!input.contains('\x1b[')) {
      return [
        TextSpan(
          text: input,
          style: TextStyle(
            fontFamily: 'monospace',
            fontSize: fontSize,
            color: defaultColor,
            height: 1.45,
          ),
        ),
      ];
    }

    final spans = <TextSpan>[];
    final regex = RegExp(r'\x1b\[([0-9;]*)m');
    int lastEnd = 0;
    Color currentColor = defaultColor;
    FontWeight currentWeight = FontWeight.normal;

    for (final match in regex.allMatches(input)) {
      if (match.start > lastEnd) {
        final chunk = input.substring(lastEnd, match.start);
        spans.add(TextSpan(
          text: chunk,
          style: TextStyle(
            fontFamily: 'monospace',
            fontSize: fontSize,
            color: currentColor,
            fontWeight: currentWeight,
            height: 1.45,
          ),
        ));
      }

      final codes = (match.group(1) ?? '')
          .split(';')
          .map((c) => int.tryParse(c) ?? 0)
          .toList();

      if (codes.isEmpty || codes.contains(0)) {
        currentColor = defaultColor;
        currentWeight = FontWeight.normal;
      }
      if (codes.contains(1)) {
        currentWeight = FontWeight.bold;
      }
      for (final code in codes) {
        if (code >= 30 && code <= 37) {
          currentColor = ansiColors[code - 30];
        } else if (code >= 90 && code <= 97) {
          currentColor = ansiColors[code - 90 + 8];
        } else if (code == 39) {
          currentColor = defaultColor;
        }
      }

      lastEnd = match.end;
    }

    if (lastEnd < input.length) {
      spans.add(TextSpan(
        text: input.substring(lastEnd),
        style: TextStyle(
          fontFamily: 'monospace',
          fontSize: fontSize,
          color: currentColor,
          fontWeight: currentWeight,
          height: 1.45,
        ),
      ));
    }

    return spans;
  }
}
