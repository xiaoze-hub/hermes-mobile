import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/theme.dart';
import '../hermes_sheet.dart';
import 'slash_command_palette.dart';
import 'markdown_code_builder.dart';

class ChatPickedFile {
  final String name;
  final Uint8List bytes;
  const ChatPickedFile({required this.name, required this.bytes});
  String get extension =>
      name.contains('.') ? name.split('.').last.toLowerCase() : '';

  String? get imageMime => switch (extension) {
        'jpg' || 'jpeg' => 'image/jpeg',
        'png' => 'image/png',
        'gif' => 'image/gif',
        'webp' => 'image/webp',
        'heic' => 'image/heic',
        _ => null,
      };
}

class ChatInputBar extends StatefulWidget {
  final Future<bool> Function(String text, List<ChatPickedFile> attachments) onSend;
  final bool isConnected;
  final bool draftReady;
  final bool isStreaming;
  final VoidCallback? onStop;
  final String draftText;
  final List<ChatPickedFile> draftAttachments;
  final ValueChanged<String>? onDraftTextChanged;
  final ValueChanged<List<ChatPickedFile>>? onDraftAttachmentsChanged;
  final String? replyQuote;
  final VoidCallback? onClearReplyQuote;

  const ChatInputBar({
    super.key,
    required this.onSend,
    required this.isConnected,
    this.draftReady = true,
    this.isStreaming = false,
    this.onStop,
    this.draftText = '',
    this.draftAttachments = const [],
    this.onDraftTextChanged,
    this.onDraftAttachmentsChanged,
    this.replyQuote,
    this.onClearReplyQuote,
  });

  @override
  State<ChatInputBar> createState() => _ChatInputBarState();
}

class _ChatInputBarState extends State<ChatInputBar> {
  late final TextEditingController _controller;
  late final List<ChatPickedFile> _attachments;
  bool _listening = false;
  bool _uploading = false;
  bool _sending = false;
  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.draftText);
    _attachments = List.of(widget.draftAttachments);
  }

  @override
  void didUpdateWidget(covariant ChatInputBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.draftText != widget.draftText && _controller.text != widget.draftText) {
      _controller.value = TextEditingValue(
        text: widget.draftText,
        selection: TextSelection.collapsed(offset: widget.draftText.length),
      );
    }
    if (oldWidget.draftAttachments != widget.draftAttachments) {
      _attachments.clear();
      _attachments.addAll(widget.draftAttachments);
    }
  }

  Future<void> _pickFiles() async {
    if (_uploading || _sending) return;
    if (mounted) setState(() => _uploading = true);
    try {
      final result = await const MethodChannel('com.hermes.mobile/files')
          .invokeMethod<List<dynamic>>('pickFiles');
      if (result == null || result.isEmpty || !mounted) return;
      final files = result
          .whereType<Map>()
          .map((file) => ChatPickedFile(
                name: file['name']?.toString() ?? 'attachment',
                bytes: file['bytes'] as Uint8List,
              ))
          .toList();
      const maxFiles = 5;
      const maxFileBytes = 15 * 1024 * 1024;
      const maxTotalBytes = 30 * 1024 * 1024;
      final picked = <ChatPickedFile>[];
      var totalBytes = _attachments.fold<int>(0, (total, file) => total + file.bytes.length);
      for (final file in files) {
        if (_attachments.length + picked.length >= maxFiles) break;
        if (file.bytes.length > maxFileBytes || totalBytes + file.bytes.length > maxTotalBytes) {
          continue;
        }
        picked.add(file);
        totalBytes += file.bytes.length;
      }
      if (!mounted) return;
      setState(() {
        _attachments.addAll(picked);
        _uploading = false;
      });
      widget.onDraftAttachmentsChanged?.call(List.unmodifiable(_attachments));
      if (picked.length < files.length) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('最多添加 5 个文件，单个不超过 15 MB，总计不超过 30 MB'),
          behavior: SnackBarBehavior.floating,
        ));
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('附件处理失败：$error'),
          behavior: SnackBarBehavior.floating,
        ));
      }
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  Future<void> _toggleVoice() async {
    if (_listening) return;
    try {
      if (mounted) setState(() => _listening = true);
      final transcript = await const MethodChannel('com.hermes.mobile/files')
          .invokeMethod<String>('recognizeSpeech');
      if (transcript != null && transcript.isNotEmpty) {
        _controller.value = TextEditingValue(
          text: _controller.text.isEmpty ? transcript : '${_controller.text} $transcript',
          selection: TextSelection.collapsed(
            offset: (_controller.text.isEmpty ? transcript : '${_controller.text} $transcript').length,
          ),
        );
        widget.onDraftTextChanged?.call(_controller.text);
      }
    } on PlatformException catch (error) {
      if (mounted) {
        final permissionDenied = error.code == 'speech_service_permission_denied';
        final message = switch (error.code) {
          'microphone_permission_denied' => '请允许 Hermes 使用麦克风后再试',
          'speech_service_permission_denied' => '系统语音服务没有麦克风权限，请在设置中为语音识别服务授权',
          'speech_network_error' => '语音服务连接失败，请检查网络或系统语音服务',
          'speech_no_match' => '没有听清内容，请靠近麦克风再试一次',
          'recognizer_unavailable' => '此设备没有可用的系统语音识别服务',
          _ => error.message ?? '语音输入暂时不可用，请检查系统语音服务设置',
        };
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(message),
          duration: const Duration(seconds: 4),
          behavior: SnackBarBehavior.floating,
          action: permissionDenied
              ? SnackBarAction(
                  label: '设置',
                  onPressed: () {
                    const MethodChannel('com.hermes.mobile/files')
                        .invokeMethod<void>('openSpeechServiceSettings', {
                      'packageName': error.details?.toString(),
                    });
                  },
                )
              : null,
        ));
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('无法启动语音输入，请检查系统语音服务'), behavior: SnackBarBehavior.floating),
        );
      }
    } finally {
      if (mounted) setState(() => _listening = false);
    }
  }

  Future<void> _handleSend() async {
    final text = _controller.text.trim();
    if ((text.isEmpty && _attachments.isEmpty) || !widget.isConnected || _sending) return;
    HapticFeedback.lightImpact();
    setState(() => _sending = true);
    try {
      final sent = await widget.onSend(text, List.unmodifiable(_attachments));
      if (!mounted) return;
      if (!sent) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('消息未确认发送，草稿已保留。重试前请先检查网络'),
          behavior: SnackBarBehavior.floating,
        ));
        return;
      }
      _controller.clear();
      setState(() => _attachments.clear());
      widget.onDraftTextChanged?.call('');
      widget.onDraftAttachmentsChanged?.call(const []);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('发送失败，草稿已保留：$error'),
          duration: const Duration(seconds: 4),
          behavior: SnackBarBehavior.floating,
        ));
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  void _applyMacro(String cmd) {
    HapticFeedback.selectionClick();
    _controller.text = cmd;
    _controller.selection = TextSelection.fromPosition(TextPosition(offset: cmd.length));
    widget.onDraftTextChanged?.call(cmd);
    setState(() {});
  }

  Future<void> _takePhoto() async {
    if (_uploading || _sending) return;
    setState(() => _uploading = true);
    try {
      final result = await const MethodChannel('com.hermes.mobile/files')
          .invokeMethod<Map<dynamic, dynamic>>('takePhoto');
      if (result != null && mounted) {
        final name = result['name']?.toString() ?? 'IMG_${DateTime.now().millisecondsSinceEpoch}.jpg';
        final bytes = result['bytes'] as Uint8List;
        final file = ChatPickedFile(name: name, bytes: bytes);
        setState(() {
          _attachments.add(file);
        });
        widget.onDraftAttachmentsChanged?.call(List.unmodifiable(_attachments));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('相机拍照失败：$e')));
      }
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  Future<void> _showAttachmentSheet() async {
    final takePhoto = await showHermesSheet<bool>(
      context,
      (sheetContext) => SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.camera_alt_outlined),
              title: const Text('拍照'),
              onTap: () => Navigator.pop(sheetContext, true),
            ),
            ListTile(
              leading: const Icon(Icons.attach_file),
              title: const Text('选择文件'),
              onTap: () => Navigator.pop(sheetContext, false),
            ),
          ],
        ),
      ),
    );
    if (!mounted || takePhoto == null) return;
    if (takePhoto) {
      await _takePhoto();
    } else {
      await _pickFiles();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final hasContent = _controller.text.trim().isNotEmpty || _attachments.isNotEmpty;

    return Container(
      decoration: BoxDecoration(
        color: context.hermes.background,
        border: Border(top: BorderSide(color: context.hermes.borderSubtle)),
      ),
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 8),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (widget.isConnected &&
                _controller.text.startsWith('/') &&
                !_controller.text.contains('\n') &&
                _controller.text.length < 25)
              SlashCommandPalette(
                query: _controller.text,
                onSelect: (item) => _applyMacro(item.prompt),
              ),

            // 2. 引用追问横幅 (Reply / Quote Banner)
            if (widget.replyQuote != null && widget.replyQuote!.trim().isNotEmpty)
              Container(
                margin: const EdgeInsets.only(bottom: 6),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                decoration: BoxDecoration(
                  color: context.hermes.surfaceElevated,
                  borderRadius: BorderRadius.circular(12),
                  border: Border(
                    left: BorderSide(color: context.hermes.accent, width: 3),
                  ),
                ),
                child: Row(
                  children: [
                    Icon(Icons.format_quote_rounded,
                        size: 15, color: context.hermes.accent),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        widget.replyQuote!.replaceAll('\n', ' '),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: context.hermes.textMuted,
                          height: 1.35,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    InkWell(
                      onTap: widget.onClearReplyQuote,
                      borderRadius: BorderRadius.circular(8),
                      child: Padding(
                        padding: const EdgeInsets.all(2),
                        child: Icon(Icons.close_rounded,
                            size: 15, color: context.hermes.textDim),
                      ),
                    ),
                  ],
                ),
              ),

            // 2.5 附件缩略图预览栏 (Attachments Strip，支持点击全屏缩放预览)
            if (_attachments.isNotEmpty)
              Container(
                height: 48,
                margin: const EdgeInsets.only(bottom: 6),
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: _attachments.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 8),
                  itemBuilder: (context, index) {
                    final file = _attachments[index];
                    final isImage = file.imageMime != null;

                    return InkWell(
                      onTap: isImage
                          ? () => FullScreenImageViewer.show(
                                context,
                                title: file.name,
                                bytes: file.bytes,
                              )
                          : null,
                      borderRadius: BorderRadius.circular(10),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          color: context.hermes.surfaceLight,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: context.hermes.borderSubtle),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (isImage)
                              ClipRRect(
                                borderRadius: BorderRadius.circular(5),
                                child: Image.memory(
                                  file.bytes,
                                  width: 30,
                                  height: 30,
                                  fit: BoxFit.cover,
                                ),
                              )
                            else
                              Icon(
                                file.extension == 'pdf' ? Icons.picture_as_pdf_rounded : Icons.insert_drive_file_rounded,
                                size: 18,
                                color: context.hermes.cyan,
                              ),
                            const SizedBox(width: 6),
                            ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 110),
                              child: Text(
                                file.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 11, color: context.hermes.textMain),
                              ),
                            ),
                            const SizedBox(width: 4),
                            InkWell(
                              onTap: _sending ? null : () {
                                setState(() => _attachments.removeAt(index));
                                widget.onDraftAttachmentsChanged?.call(List.unmodifiable(_attachments));
                              },
                              child: Icon(Icons.close_rounded, size: 14, color: context.hermes.textDim),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),

            // 3. 核心悬浮输入岛 (Floating Command Dock)
            Container(
              decoration: BoxDecoration(
                color: context.hermes.surfaceGlass,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: hasContent ? context.hermes.primary.withOpacity(0.6) : context.hermes.borderSubtle,
                  width: 1.2,
                ),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x33000000),
                    blurRadius: 18,
                    offset: Offset(0, 6),
                  ),
                ],
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  // 添加附件
                  Padding(
                    padding: const EdgeInsets.only(left: 6, bottom: 5),
                    child: IconButton(
                      tooltip: '添加附件',
                      onPressed: widget.draftReady && !_uploading && !_sending
                          ? _showAttachmentSheet
                          : null,
                      icon: _uploading
                          ? SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2, color: context.hermes.cyan),
                            )
                          : Icon(Icons.add_circle_outline_rounded, size: 20, color: context.hermes.cyan),
                    ),
                  ),

                  // 中间输入框
                  Expanded(
                    child: TextField(
                      controller: _controller,
                      enabled: !_sending && widget.draftReady,
                      maxLines: 5,
                      minLines: 1,
                      keyboardType: TextInputType.multiline,
                      style: TextStyle(fontSize: 15, color: context.hermes.textMain, height: 1.45),
                      decoration: InputDecoration(
                        filled: false,
                        hintText: widget.isConnected
                            ? '输入消息，或输入 /'
                            : '输入消息',
                        hintStyle: TextStyle(fontSize: 12.5, color: context.hermes.textDim),
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 6, vertical: 11),
                      ),
                      onSubmitted: (_) => _handleSend(),
                      onChanged: (val) {
                        setState(() {});
                        widget.onDraftTextChanged?.call(val);
                      },
                    ),
                  ),

                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: IconButton(
                      tooltip: _listening ? '正在听写' : '语音听写',
                      onPressed: widget.draftReady && !_listening && !_sending
                          ? _toggleVoice
                          : null,
                      icon: Icon(
                        _listening ? Icons.mic_rounded : Icons.mic_none_rounded,
                        size: 20,
                        color: _listening ? context.hermes.warning : context.hermes.textMuted,
                      ),
                    ),
                  ),

                  // 右侧动作按钮 (发送 / 停止生成动态切换)
                  Padding(
                    padding: const EdgeInsets.only(right: 6, bottom: 6),
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 200),
                      transitionBuilder: (child, anim) => ScaleTransition(scale: anim, child: child),
                      child: widget.isStreaming
                          ? IconButton.filled(
                              key: const ValueKey('stop_btn'),
                              onPressed: widget.onStop,
                              icon: const Icon(Icons.stop_rounded, size: 18),
                              tooltip: '停止生成',
                              style: IconButton.styleFrom(
                                backgroundColor: context.hermes.danger,
                                foregroundColor: context.hermes.onPrimary,
                                minimumSize: const Size(44, 44),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                              ),
                            )
                          : IconButton.filled(
                              key: const ValueKey('send_btn'),
                              onPressed: (widget.isConnected && !_sending && hasContent) ? _handleSend : null,
                              icon: _sending
                                  ? SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(strokeWidth: 2, color: context.hermes.onPrimary),
                                    )
                                  : const Icon(Icons.arrow_upward_rounded, size: 18),
                              tooltip: '发送消息',
                              style: IconButton.styleFrom(
                                backgroundColor: context.hermes.primary,
                                disabledBackgroundColor: context.hermes.surfaceLight,
                                foregroundColor: context.hermes.onPrimary,
                                disabledForegroundColor: context.hermes.textDim,
                                minimumSize: const Size(44, 44),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                              ),
                            ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
