import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderAbstractViewport;

import 'markdown_code_builder.dart';

class ChatReplyReader extends StatefulWidget {
  const ChatReplyReader({super.key, required this.content});

  final String content;

  @override
  State<ChatReplyReader> createState() => _ChatReplyReaderState();
}

class _ChatReplyReaderState extends State<ChatReplyReader> {
  final _scroll = ScrollController();
  late final _sections = _splitSections(widget.content);
  late final _anchors = List.generate(_sections.length, (_) => GlobalKey());

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _jumpTo(int section) {
    final context = _anchors[section].currentContext;
    if (context == null) return;
    Scrollable.ensureVisible(context,
        duration: const Duration(milliseconds: 220));
  }

  void _jumpToNext() {
    if (!_scroll.hasClients) return;
    for (var i = 0; i < _sections.length; i++) {
      if (_sections[i].title == null) continue;
      final target = _anchors[i].currentContext?.findRenderObject();
      if (target == null) continue;
      final offset =
          RenderAbstractViewport.of(target).getOffsetToReveal(target, 0).offset;
      if (offset > _scroll.offset + 12) {
        _jumpTo(i);
        return;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final showOutline = _sections.any((section) => section.title != null);
    return Scaffold(
      appBar: AppBar(
        title: const Text('阅读回复'),
        actions: [
          if (showOutline) ...[
            IconButton(
              tooltip: '下一节',
              icon: const Icon(Icons.keyboard_double_arrow_down),
              onPressed: _jumpToNext,
            ),
            PopupMenuButton<int>(
              tooltip: '回复目录',
              icon: const Icon(Icons.list_alt_outlined),
              onSelected: _jumpTo,
              itemBuilder: (_) => [
                for (var i = 0; i < _sections.length; i++)
                  if (_sections[i].title case final String title)
                    PopupMenuItem(
                        value: i,
                        child: Text(title,
                            maxLines: 2, overflow: TextOverflow.ellipsis)),
              ],
            ),
          ],
        ],
      ),
      body: SafeArea(
        child: Scrollbar(
          controller: _scroll,
          child: SingleChildScrollView(
            controller: _scroll,
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 700),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = 0; i < _sections.length; i++)
                      Padding(
                        key: _anchors[i],
                        padding: EdgeInsets.only(top: i == 0 ? 0 : 24),
                        child: HermesRichMarkdownView(
                          data: _sections[i].body,
                          isStreaming: false,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

List<({String? title, String body})> _splitSections(String content) {
  final sections = <({String? title, String body})>[];
  final heading = RegExp(r'^ {0,3}#{1,6}[ \t]+(.+?)\s*$');
  final fence = RegExp(r'^ {0,3}(`{3,}|~{3,})(.*)$');
  final buffer = StringBuffer();
  String? title;
  String? openFence;

  void finishSection() {
    final body = buffer.toString();
    if (body.trim().isNotEmpty) sections.add((title: title, body: body));
    buffer.clear();
  }

  for (final line in content.split('\n')) {
    final delimiter = fence.firstMatch(line);
    if (delimiter != null) {
      final marker = delimiter[1]!;
      if (openFence == null) {
        openFence = marker;
      } else if (marker.startsWith(openFence) && delimiter[2]!.trim().isEmpty) {
        openFence = null;
      }
    } else if (openFence == null) {
      final match = heading.firstMatch(line);
      if (match != null) {
        finishSection();
        title = match[1]!.replaceFirst(RegExp(r'\s+#+$'), '');
      }
    }
    buffer.writeln(line);
  }
  finishSection();
  return sections;
}
