import 'package:flutter/material.dart';

import '../../core/theme.dart';
import '../../models/session.dart';

class SessionTabStrip extends StatefulWidget {
  const SessionTabStrip({
    super.key,
    required this.tabs,
    required this.activeSessionId,
    required this.onSelectTab,
    required this.onCloseTab,
  });

  static const double height = 52;

  final List<HermesSession> tabs;
  final String activeSessionId;
  final ValueChanged<HermesSession> onSelectTab;
  final ValueChanged<HermesSession> onCloseTab;

  @override
  State<SessionTabStrip> createState() => _SessionTabStripState();
}

class _SessionTabStripState extends State<SessionTabStrip> {
  final _activeTab = GlobalKey();

  @override
  void initState() {
    super.initState();
    _revealActiveTab();
  }

  @override
  void didUpdateWidget(covariant SessionTabStrip oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.activeSessionId != widget.activeSessionId) _revealActiveTab();
  }

  void _revealActiveTab() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final context = _activeTab.currentContext;
      if (context == null) return;
      Scrollable.ensureVisible(
        context,
        alignment: .5,
        duration: const Duration(milliseconds: 160),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: SessionTabStrip.height,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final session in widget.tabs)
              Padding(
                padding: const EdgeInsetsDirectional.only(end: 6),
                child: _buildTab(session),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildTab(HermesSession session) {
    final selected = session.id == widget.activeSessionId;
    return Material(
      key: selected ? _activeTab : ValueKey(session.id),
      color: selected ? context.hermes.userMessageBackground : context.hermes.surface,
      borderRadius: BorderRadius.circular(10),
      clipBehavior: Clip.antiAlias,
      child: Row(
        children: [
          Semantics(
            selected: selected,
            button: true,
            child: InkWell(
              onTap: () {
                if (!selected) widget.onSelectTab(session);
              },
              onLongPress: widget.tabs.length <= 1
                  ? null
                  : () async {
                      final close = await showModalBottomSheet<bool>(
                        context: context,
                        builder: (context) => SafeArea(
                          child: ListTile(
                            leading: const Icon(Icons.close_rounded),
                            title: const Text('关闭此标签'),
                            subtitle: Text(session.title),
                            onTap: () => Navigator.pop(context, true),
                          ),
                        ),
                      );
                      if (mounted && close == true) widget.onCloseTab(session);
                    },
              child: Container(
                alignment: Alignment.center,
                constraints: const BoxConstraints(minWidth: 48, maxWidth: 160),
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Text(
                  session.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    color:
                        selected ? context.hermes.textMain : context.hermes.textMuted,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.normal,
                  ),
                ),
              ),
            ),
          ),
          if (selected && widget.tabs.length > 1)
            PopupMenuButton<String>(
              tooltip: '当前标签页操作',
              icon: const Icon(Icons.more_horiz_rounded, size: 18),
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'close', child: Text('关闭此标签')),
              ],
              onSelected: (_) => widget.onCloseTab(session),
            ),
        ],
      ),
    );
  }
}
