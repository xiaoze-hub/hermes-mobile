import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/theme.dart';
import '../../models/app_update_manifest.dart';

class AppUpdateScreen extends StatefulWidget {
  const AppUpdateScreen({super.key});

  @override
  State<AppUpdateScreen> createState() => _AppUpdateScreenState();
}

class _AppUpdateScreenState extends State<AppUpdateScreen> {
  static const _channel = MethodChannel('com.hermes.mobile/files');

  // 同版本时优先使用官方清单。
  static const List<String> _manifestEndpoints = [
    'https://github.com/xiaoze-hub/hermes-mobile/releases/latest/download/update.json',
    'https://ghfast.top/https://github.com/xiaoze-hub/hermes-mobile/releases/latest/download/update.json',
    'https://gh-proxy.com/https://github.com/xiaoze-hub/hermes-mobile/releases/latest/download/update.json',
    'https://ghproxy.net/https://github.com/xiaoze-hub/hermes-mobile/releases/latest/download/update.json',
    'https://gh.ddlc.top/https://github.com/xiaoze-hub/hermes-mobile/releases/latest/download/update.json',
    'https://fastly.jsdelivr.net/gh/xiaoze-hub/hermes-mobile@main/update.json',
    'https://cdn.jsdelivr.net/gh/xiaoze-hub/hermes-mobile@main/update.json',
    'https://raw.githubusercontent.com/xiaoze-hub/hermes-mobile/main/update.json',
  ];

  final Dio _dio = Dio(BaseOptions(
    connectTimeout: const Duration(seconds: 6),
    receiveTimeout: const Duration(minutes: 5),
    headers: const {
      'Accept': 'application/json, text/plain, */*',
      'User-Agent': 'HermesMobileApp/1.0',
    },
  ));

  Map<String, dynamic>? _release;
  String _currentVersion = '读取中';
  String? _apkPath;
  String? _error;
  double? _progress;
  bool _checking = false;
  bool _downloading = false;
  bool _installPermissionRequired = false;
  String _activeSourceLabel = '官方源';

  @override
  void initState() {
    super.initState();
    _checkForUpdate();
  }

  String _getEndpointLabel(String url) {
    if (url.contains('jsdelivr.net')) return '全球 CDN 加速';
    if (url.contains('ghfast.top')) return '镜像源 · Fast';
    if (url.contains('gh-proxy.com')) return '镜像源 · GHProxy';
    if (url.contains('ghproxy.net')) return '镜像源 · ProxyNet';
    if (url.contains('ddlc.top')) return '镜像源 · DDLC';
    if (url.contains('githubusercontent.com')) return 'GitHub Raw';
    return 'GitHub 官方源';
  }

  Future<({AppUpdateManifest manifest, String source})?> _fetchManifest(
    String endpoint,
    CancelToken cancellation,
  ) async {
    try {
      final response = await _dio.get<String>(
        endpoint,
        queryParameters: {'_t': DateTime.now().millisecondsSinceEpoch},
        cancelToken: cancellation,
        options: Options(
          responseType: ResponseType.plain,
          receiveTimeout: const Duration(seconds: 5),
          sendTimeout: const Duration(seconds: 4),
        ),
      ).timeout(const Duration(seconds: 8));
      final manifest = AppUpdateManifest.parse(jsonDecode(response.data ?? ''));
      return manifest == null ? null : (
        manifest: manifest, source: _getEndpointLabel(endpoint),
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> _checkForUpdate() async {
    if (_checking) return;
    setState(() {
      _checking = true;
      _error = null;
      _release = null;
      _apkPath = null;
      _progress = null;
    });

    final cancellation = CancelToken();
    try {
      final local = Map<String, dynamic>.from(
          await _channel.invokeMethod<Map>('getAppUpdateInfo') ?? {});
      if (!mounted) return;
      final localVersion = AppVersion.parse(local['version'], local['buildNumber']);
      if (localVersion == null) {
        throw StateError('无法读取本机应用版本');
      }
      setState(() => _currentVersion = '${localVersion.name}+${localVersion.buildNumber}');

      final responses = await Future.wait(
        _manifestEndpoints.map((endpoint) => _fetchManifest(endpoint, cancellation)),
      );
      if (!mounted) return;
      final valid = responses.nonNulls.toList();
      final manifest = AppUpdateManifest.newest(valid.map((entry) => entry.manifest));
      if (manifest == null) {
        throw StateError('没有可用的更新清单，请检查网络后重试');
      }
      setState(() {
        _activeSourceLabel = valid.firstWhere((entry) => entry.manifest == manifest).source;
        _release = {
          '_version': manifest.version.name,
          '_apkUrl': manifest.apkUrl,
          '_sha256': manifest.sha256,
          '_updateAvailable': manifest.version.compareTo(localVersion) > 0,
          'notes': manifest.notes,
        };
      });
    } catch (error) {
      if (mounted) setState(() => _error = _friendlyError(error));
    } finally {
      cancellation.cancel();
      if (mounted) setState(() => _checking = false);
    }
  }

  @override
  void dispose() {
    _dio.close(force: true);
    super.dispose();
  }

  Future<void> _download() async {
    final release = _release;
    if (release == null || _downloading) return;
    setState(() {
      _downloading = true;
      _error = null;
      _progress = 0;
    });

    try {
      final local = Map<String, dynamic>.from(
          await _channel.invokeMethod<Map>('getAppUpdateInfo') ?? {});
      final directory = Directory(local['updateDirectory'].toString());
      await directory.create(recursive: true);
      final name = 'hermes-mobile-${release['_version']}.apk';
      final path = '${directory.path}${Platform.pathSeparator}$name';

      final rawApkUrl = release['_apkUrl'].toString();
      final downloadCandidates = [
        'https://ghfast.top/$rawApkUrl',
        'https://gh-proxy.com/$rawApkUrl',
        'https://ghproxy.net/$rawApkUrl',
        'https://gh.ddlc.top/$rawApkUrl',
        rawApkUrl,
      ];

      bool downloadSuccess = false;
      Object? lastDownloadError;

      for (final candidate in downloadCandidates) {
        try {
          await _dio.download(
            candidate,
            path,
            deleteOnError: true,
            options: Options(
              sendTimeout: const Duration(seconds: 8),
              receiveTimeout: const Duration(minutes: 5),
            ),
            onReceiveProgress: (received, total) {
              if (mounted) {
                setState(() => _progress = total > 0 ? received / total : null);
              }
            },
          );
          final file = File(path);
          if (await file.exists()) {
            final actual = (await sha256.bind(file.openRead()).first).toString();
            if (actual == release['_sha256']) {
              downloadSuccess = true;
              break;
            } else {
              await file.delete();
              final expectedShort = (release['_sha256'] as String?)?.substring(0, 8) ?? '未知';
              final actualShort = actual.length >= 8 ? actual.substring(0, 8) : actual;
              lastDownloadError = '安装包哈希校验不一致(期望:$expectedShort, 实际:$actualShort)';
            }
          }
        } catch (e) {
          lastDownloadError = e;
        }
      }

      if (!downloadSuccess) {
        throw StateError('安装包校验失败或所有下载镜像均超时：$lastDownloadError');
      }

      if (!mounted) return;
      setState(() => _apkPath = path);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('下载完成，SHA-256 完整性校验通过！'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } catch (error) {
      if (mounted) setState(() => _error = _friendlyError(error));
    } finally {
      if (mounted) setState(() => _downloading = false);
    }
  }

  Future<void> _install() async {
    final path = _apkPath;
    if (path == null) return;
    try {
      final result = await _channel.invokeMethod<dynamic>(
        'installApk',
        {'path': path, 'filePath': path},
      );
      if (!mounted) return;
      if (result == 'permission_required') {
        setState(() => _installPermissionRequired = true);
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('请在系统设置中允许 Hermes 安装应用，然后返回此页点击“安装更新”'),
          duration: Duration(seconds: 6),
          behavior: SnackBarBehavior.floating,
        ));
      }
    } on PlatformException catch (e) {
      if (!mounted) return;
      if (e.code == 'permission_required') {
        setState(() => _installPermissionRequired = true);
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('请在系统设置中允许 Hermes 安装应用，然后返回此页点击“安装更新”'),
          duration: Duration(seconds: 6),
          behavior: SnackBarBehavior.floating,
        ));
        return;
      }
      setState(() => _error = '拉起安装器失败: ${e.message ?? e.code}');
    }
  }

  String _friendlyError(Object error) {
    if (error is DioException) {
      if (error.type == DioExceptionType.connectionTimeout ||
          error.type == DioExceptionType.receiveTimeout) {
        return '连接更新源超时，建议检查网络或切换节点后点右上角重试。';
      }
      return '网络连接异常（${error.message}），请重试。';
    }
    return error is StateError ? error.message : '更新服务暂时不可用，请稍后重试。';
  }

  @override
  Widget build(BuildContext context) {
    final release = _release;
    final available = release?['_updateAvailable'] == true;

    return Scaffold(
      backgroundColor: context.hermes.background,
      appBar: AppBar(
        title: const Text('App 固件与在线更新'),
        backgroundColor: context.hermes.surfaceGlass,
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // 核心版本卡片
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: context.hermes.surface,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: context.hermes.border),
              boxShadow: const [
                BoxShadow(color: Color(0x22000000), blurRadius: 10, offset: Offset(0, 4)),
              ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        gradient: context.hermes.userBubbleGradient,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(Icons.install_mobile_rounded, color: context.hermes.textMain, size: 24),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Hermes Mobile',
                            style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: context.hermes.textMain),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '当前本地版本: $_currentVersion',
                            style: TextStyle(fontSize: 12, color: context.hermes.textMuted),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: '重新检查更新',
                      onPressed: _checking || _downloading ? null : _checkForUpdate,
                      icon: _checking
                          ? SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2, color: context.hermes.primary),
                            )
                          : Icon(Icons.refresh_rounded, size: 20, color: context.hermes.textMain),
                    ),
                  ],
                ),

                if (_error != null) ...[
                  const SizedBox(height: 16),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: context.hermes.danger.withOpacity(0.1),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: context.hermes.danger.withOpacity(0.3)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _error!,
                          style: TextStyle(color: context.hermes.danger, fontSize: 12, height: 1.4),
                        ),
                        if (release != null) ...[
                          const SizedBox(height: 8),
                          OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                              foregroundColor: context.hermes.accent,
                              side: BorderSide(color: context.hermes.accent, width: 0.8),
                            ),
                            onPressed: () {
                              final rawUrl = release['_apkUrl']?.toString() ?? '';
                              final fastUrl = 'https://ghfast.top/$rawUrl';
                              Clipboard.setData(ClipboardData(text: fastUrl));
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text('已复制极速下载链接，可粘贴到手机浏览器直接下载安装'),
                                  behavior: SnackBarBehavior.floating,
                                ),
                              );
                            },
                            icon: const Icon(Icons.link_rounded, size: 14),
                            label: const Text('复制极速下载链接 (浏览器直接安装)', style: TextStyle(fontSize: 11.5)),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],

                if (release != null) ...[
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: available ? context.hermes.warning.withOpacity(0.15) : context.hermes.accent.withOpacity(0.15),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(
                            color: available ? context.hermes.warning.withOpacity(0.4) : context.hermes.accent.withOpacity(0.4),
                          ),
                        ),
                        child: Text(
                          available ? '发现可用新版本: ${release['_version']}' : '当前已是最新稳定版本',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: available ? context.hermes.warning : context.hermes.accent,
                          ),
                        ),
                      ),
                      const Spacer(),
                      Text(
                        '节点: $_activeSourceLabel',
                        style: TextStyle(fontSize: 10, color: context.hermes.textDim),
                      ),
                    ],
                  ),

                  if (_installPermissionRequired) ...[
                    const SizedBox(height: 8),
                    Text('完成系统授权后，返回此页重新点击安装更新。', style: TextStyle(color: context.hermes.textDim, fontSize: 11)),
                  ],

                  if (_downloading) ...[
                    const SizedBox(height: 14),
                    LinearProgressIndicator(
                      value: _progress,
                      color: context.hermes.accent,
                      backgroundColor: context.hermes.surfaceLight,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      _progress == null ? '正在高速同步 APK...' : '正在下载 ${(100 * _progress!).round()}%',
                      style: TextStyle(fontSize: 11, color: context.hermes.textMuted, fontFamily: 'monospace'),
                    ),
                  ],

                  if (!_downloading) ...[
                    const SizedBox(height: 16),
                    if (_apkPath != null)
                      FilledButton.icon(
                        onPressed: _install,
                        icon: const Icon(Icons.install_mobile_rounded, size: 16),
                        label: const Text('安装更新', style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
                        style: FilledButton.styleFrom(
                          backgroundColor: context.hermes.accent,
                          minimumSize: const Size.fromHeight(40),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                        ),
                      )
                    else if (available)
                      FilledButton.icon(
                        onPressed: _download,
                        icon: const Icon(Icons.download_rounded, size: 16),
                        label: const Text('高速下载新版更新包', style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
                        style: FilledButton.styleFrom(
                          backgroundColor: context.hermes.primary,
                          minimumSize: const Size.fromHeight(40),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                        ),
                      )
                    else
                      OutlinedButton.icon(
                        onPressed: _download,
                        icon: const Icon(Icons.download_rounded, size: 16),
                        label: const Text('重新下载此版本安装包 (覆盖修复)', style: TextStyle(fontSize: 12)),
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size.fromHeight(38),
                          foregroundColor: context.hermes.textMuted,
                          side: BorderSide(color: context.hermes.borderSubtle),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                        ),
                      ),
                  ],
                ],
              ],
            ),
          ),

          if (release != null && (release['notes']?.toString().trim().isNotEmpty ?? false)) ...[
            const SizedBox(height: 16),
            Text('版本升级说明', style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: context.hermes.textMain)),
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: context.hermes.surfaceElevated,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: context.hermes.borderSubtle),
              ),
              child: SelectableText(
                release['notes'].toString(),
                style: TextStyle(fontSize: 13, height: 1.5, color: context.hermes.textMuted),
              ),
            ),
          ],

          const SizedBox(height: 20),
          Text(
            '说明：应用会校验更新清单和 APK 的 SHA-256。若系统提示“未知应用来源”，请按系统提示授权安装。',
            style: TextStyle(color: context.hermes.textDim, fontSize: 11.5, height: 1.45),
          ),
        ],
      ),
    );
  }
}
