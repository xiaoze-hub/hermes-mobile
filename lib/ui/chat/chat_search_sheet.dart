import 'package:flutter/material.dart';

import '../../core/theme.dart';
import '../../models/chat_message.dart';

typedef ChatSearchHistory = ({List<ChatMessage> messages, bool hasOlder});

class ChatSearchSheet extends StatefulWidget {
  const ChatSearchSheet({
    super.key,
    required this.history,
    required this.loadOlder,
  });

  final ChatSearchHistory history;
  final Future<ChatSearchHistory?> Function() loadOlder;

  @override
  State<ChatSearchSheet> createState() => _ChatSearchSheetState();
}

class _ChatSearchSheetState extends State<ChatSearchSheet> {
  final _query = TextEditingController();
  late var _history = widget.history;
  bool _loading = false;
  bool _failed = false;

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  Future<void> _loadEarlier() async {
    setState(() {
      _loading = true;
      _failed = false;
    });
    final history = await widget.loadOlder();
    if (!mounted) return;
    setState(() {
      _loading = false;
      _failed = history == null;
      if (history != null) _history = history;
    });
  }

  String _normalize(String text) => text.replaceAll(RegExp(r'\s+'), ' ').trim();

  String _preview(String text, String query) {
    final normalized = _normalize(text);
    final hit = normalized.toLowerCase().indexOf(query);
    final start = (hit - 36).clamp(0, normalized.length);
    final end = (start + 150).clamp(0, normalized.length);
    return '${start > 0 ? '…' : ''}${normalized.substring(start, end)}${end < normalized.length ? '…' : ''}';
  }

  @override
  Widget build(BuildContext context) {
    final query = _normalize(_query.text).toLowerCase();
    final matches = query.isEmpty
        ? const <ChatMessage>[]
        : _history.messages.reversed
            .where((message) =>
                _normalize(message.content).toLowerCase().contains(query) ||
                message.attachments.any(
                    (name) => _normalize(name).toLowerCase().contains(query)))
            .toList();

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        top: false,
        child: FractionallySizedBox(
          heightFactor: .86,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 8, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        autofocus: true,
                        controller: _query,
                        textInputAction: TextInputAction.search,
                        onChanged: (_) => setState(() {}),
                        decoration: InputDecoration(
                          labelText: '搜索当前会话',
                          prefixIcon: const Icon(Icons.search),
                          suffixIcon: query.isEmpty
                              ? null
                              : IconButton(
                                  tooltip: '清除搜索',
                                  onPressed: () => setState(_query.clear),
                                  icon: const Icon(Icons.clear),
                                ),
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: '关闭会话搜索',
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: ListView.builder(
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  itemCount: matches.length + 1,
                  itemBuilder: (context, index) {
                    if (index == matches.length) {
                      return Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          children: [
                            if (matches.isEmpty)
                              Text(
                                  query.isEmpty
                                      ? '输入关键词查找消息或附件'
                                      : '已加载的消息中没有匹配项',
                                  style: const TextStyle(
                                      color: HermesTheme.textMuted)),
                            if (_failed) const Text('加载失败，请重试'),
                            if (_history.hasOlder && query.isNotEmpty)
                              TextButton.icon(
                                onPressed: _loading ? null : _loadEarlier,
                                icon: const Icon(Icons.history),
                                label: Text(_loading ? '正在加载' : '搜索更早消息'),
                              ),
                          ],
                        ),
                      );
                    }
                    final message = matches[index];
                    final role =
                        message.role == MessageRole.user ? '你' : 'Hermes';
                    final body = message.attachments.isEmpty
                        ? message.content
                        : '${message.content} ${message.attachments.join(' ')}';
                    return ListTile(
                      title: Text([
                        role,
                        if (message.timeFormatted case final String time) time
                      ].join(' · ')),
                      subtitle: Text(_preview(body, query),
                          maxLines: 3, overflow: TextOverflow.ellipsis),
                      trailing: const Icon(Icons.arrow_forward),
                      onTap: () => Navigator.pop(context, message),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
