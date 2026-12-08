import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart' show ThemeMode;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/project.dart';
import '../models/kanban_task.dart';
import '../models/chat_message.dart';

String normalizeGatewayUrl(String input) {
  final text = input.trim();
  final uri = Uri.tryParse(text.contains('://') ? text : 'https://$text');
  if (uri == null || uri.host.isEmpty ||
      (uri.scheme != 'https' && uri.scheme != 'http') ||
      uri.userInfo.isNotEmpty || uri.hasQuery || uri.hasFragment) {
    throw const FormatException('请输入有效的 HTTP 或 HTTPS 网关地址');
  }
  return uri.toString().replaceFirst(RegExp(r'/+$'), '');
}

String gatewayStorageScope(String url, String token) =>
    sha256.convert(utf8.encode(jsonEncode([
      url.trim().replaceFirst(RegExp(r'/+$'), ''),
      token.trim(),
    ]))).toString();

class GatewayConfig {
  final String serverUrl;
  final String token;

  const GatewayConfig({required this.serverUrl, required this.token});

  bool get isValid => serverUrl.isNotEmpty;
}

class GatewayProfile {
  final String id;
  final String name;
  final String serverUrl;
  final String token;

  const GatewayProfile({
    required this.id,
    required this.name,
    required this.serverUrl,
    required this.token,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'serverUrl': serverUrl,
      };

  factory GatewayProfile.fromJson(Map<String, dynamic> map, {String token = ''}) => GatewayProfile(
        id: map['id']?.toString() ??
            DateTime.now().millisecondsSinceEpoch.toString(),
        name: map['name']?.toString() ?? '未命名节点',
        serverUrl: map['serverUrl']?.toString() ?? '',
        token: token,
      );
}

class HermesStorage {
  static const _keyServerUrl = 'hermes_gateway_url';
  static const _keyToken = 'hermes_gateway_token';
  static const _keyLastSessionId = 'hermes_last_session_id';
  static const _keyProfiles = 'hermes_gateway_profiles';
  static Future<void> _profileStorage = Future.value();

  Future<T> _withProfiles<T>(Future<T> Function() action) {
    final operation = _profileStorage.then((_) => action());
    _profileStorage = operation.then<void>((_) {}, onError: (Object _) {});
    return operation;
  }

  String _profileTokenKey(String id) => 'hermes_profile_token_$id';

  final FlutterSecureStorage _secureStorage = const FlutterSecureStorage();

  Future<GatewayConfig> loadConfig() async {
    final prefs = await SharedPreferences.getInstance();
    final url = prefs.getString(_keyServerUrl) ?? 'http://192.168.1.100:9119';
    final token = await _secureStorage.read(key: _keyToken) ?? '';
    try {
      await getGatewayProfiles();
    } catch (_) {
      // Leave legacy values available for a migration retry.
    }
    return GatewayConfig(serverUrl: url, token: token);
  }

  Future<void> saveConfig(String serverUrl, String token) async {
    final prefs = await SharedPreferences.getInstance();
    await _secureStorage.write(key: _keyToken, value: token.trim());
    await prefs.setString(_keyServerUrl, serverUrl.trim());
  }

  Future<String?> getLastSessionId(String scope) async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString('${_keyLastSessionId}_$scope');
  }

  Future<void> saveLastSessionId(String scope, String sessionId) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('${_keyLastSessionId}_$scope', sessionId);
  }

  Future<String?> loadDraft(String scope, String sessionId) =>
      _secureStorage.read(key: 'hermes_draft_${scope}_$sessionId');

  Future<void> saveDraft(String scope, String sessionId, String text) => text.isEmpty
      ? _secureStorage.delete(key: 'hermes_draft_${scope}_$sessionId')
      : _secureStorage.write(key: 'hermes_draft_${scope}_$sessionId', value: text);

  Future<({String key, int depth})?> loadReadingAnchor(String scope, String sessionId) async {
    final prefs = await SharedPreferences.getInstance();
    final parts = prefs.getStringList('hermes_reading_${scope}_$sessionId');
    if (parts == null || parts.length != 2) return null;
    final depth = int.tryParse(parts[1]);
    return depth == null || depth < 0 ? null : (key: parts[0], depth: depth);
  }

  Future<void> saveReadingAnchor(String scope, String sessionId, String? key, int depth) async {
    final prefs = await SharedPreferences.getInstance();
    final preference = 'hermes_reading_${scope}_$sessionId';
    if (key == null) {
      await prefs.remove(preference);
    } else {
      await prefs.setStringList(preference, [key, '$depth']);
    }
  }

  // --- 会话置顶 ---
  Future<Set<String>> getPinnedSessionIds() async {
    final prefs = await SharedPreferences.getInstance();
    return (prefs.getStringList('hermes_pinned_sessions') ?? []).toSet();
  }

  Future<void> togglePinSession(String sessionId) async {
    final prefs = await SharedPreferences.getInstance();
    final current =
        (prefs.getStringList('hermes_pinned_sessions') ?? []).toSet();
    if (current.contains(sessionId)) {
      current.remove(sessionId);
    } else {
      current.add(sessionId);
    }
    await prefs.setStringList('hermes_pinned_sessions', current.toList());
  }

  // --- 会话标签 ---
  Future<Map<String, List<String>>> getAllSessionTags() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('hermes_session_tags');
    if (raw == null || raw.isEmpty) return {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        return decoded.map((k, v) => MapEntry(
              k.toString(),
              v is List ? v.map((e) => e.toString()).toList() : <String>[],
            ));
      }
    } catch (_) {}
    return {};
  }

  Future<void> setSessionTags(String sessionId, List<String> tags) async {
    final prefs = await SharedPreferences.getInstance();
    final all = await getAllSessionTags();
    if (tags.isEmpty) {
      all.remove(sessionId);
    } else {
      all[sessionId] = tags;
    }
    await prefs.setString('hermes_session_tags', jsonEncode(all));
  }

  // --- 项目工程 (Projects) ---
  Future<List<HermesProject>> getProjects() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('hermes_projects_data');
    if (raw == null || raw.isEmpty) {
      return [
        HermesProject(
          id: 'proj_default',
          name: '默认工作区',
          description: '系统默认特工执行与日常运维项目',
          colorValue: 0xFF6366F1,
          createdAt: DateTime.now(),
        ),
      ];
    }
    try {
      final list = jsonDecode(raw) as List;
      return list.map((e) => HermesProject.fromJson(e as Map<String, dynamic>)).toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> saveProjects(List<HermesProject> projects) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = jsonEncode(projects.map((p) => p.toJson()).toList());
    await prefs.setString('hermes_projects_data', raw);
  }

  Future<void> saveProject(HermesProject project) async {
    final projects = await getProjects();
    final index = projects.indexWhere((p) => p.id == project.id);
    if (index >= 0) {
      projects[index] = project;
    } else {
      projects.add(project);
    }
    await saveProjects(projects);
  }

  Future<void> deleteProject(String id) async {
    final projects = await getProjects();
    projects.removeWhere((p) => p.id == id);
    await saveProjects(projects);
  }

  // --- 看板任务 (Kanban Tasks) ---
  Future<List<KanbanTask>> getKanbanTasks({String? projectId}) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('hermes_kanban_tasks');
    if (raw == null || raw.isEmpty) return [];
    try {
      final list = jsonDecode(raw) as List;
      final tasks = list.map((e) => KanbanTask.fromJson(e as Map<String, dynamic>)).toList();
      if (projectId != null && projectId.isNotEmpty) {
        return tasks.where((t) => t.projectId == projectId).toList();
      }
      return tasks;
    } catch (_) {
      return [];
    }
  }

  Future<void> saveKanbanTasks(List<KanbanTask> tasks) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = jsonEncode(tasks.map((t) => t.toJson()).toList());
    await prefs.setString('hermes_kanban_tasks', raw);
  }

  Future<void> saveKanbanTask(KanbanTask task) async {
    final tasks = await getKanbanTasks();
    final index = tasks.indexWhere((t) => t.id == task.id);
    if (index >= 0) {
      tasks[index] = task;
    } else {
      tasks.add(task);
    }
    await saveKanbanTasks(tasks);
  }

  Future<void> deleteKanbanTask(String id) async {
    final tasks = await getKanbanTasks();
    tasks.removeWhere((t) => t.id == id);
    await saveKanbanTasks(tasks);
  }

  // --- 跨平台 Webhook (Routines 推送) ---
  Future<Map<String, dynamic>> getWebhookConfig() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('hermes_webhook_config');
    if (raw == null || raw.isEmpty) {
      return {
        'enabled': false,
        'telegramBotToken': '',
        'telegramChatId': '',
        'discordWebhookUrl': '',
        'slackWebhookUrl': '',
        'customWebhookUrl': '',
      };
    }
    try {
      return jsonDecode(raw) as Map<String, dynamic>;
    } catch (_) {
      return {};
    }
  }

  Future<void> saveWebhookConfig(Map<String, dynamic> config) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('hermes_webhook_config', jsonEncode(config));
  }

  // --- Usage & Spend 统计 ---
  Future<Map<String, dynamic>> getUsageStatistics() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('hermes_usage_stats');
    if (raw == null || raw.isEmpty) {
      return {
        'totalPromptTokens': 0,
        'totalCompletionTokens': 0,
        'totalRequests': 0,
        'models': <String, dynamic>{},
      };
    }
    try {
      return jsonDecode(raw) as Map<String, dynamic>;
    } catch (_) {
      return {};
    }
  }

  Future<void> recordTokenUsage(String model, int promptTokens, int completionTokens) async {
    final prefs = await SharedPreferences.getInstance();
    final stats = await getUsageStatistics();
    stats['totalPromptTokens'] = ((stats['totalPromptTokens'] as num?) ?? 0) + promptTokens;
    stats['totalCompletionTokens'] = ((stats['totalCompletionTokens'] as num?) ?? 0) + completionTokens;
    stats['totalRequests'] = ((stats['totalRequests'] as num?) ?? 0) + 1;

    final models = (stats['models'] as Map<String, dynamic>?) ?? {};
    final modelStats = (models[model] as Map<String, dynamic>?) ?? {
      'promptTokens': 0,
      'completionTokens': 0,
      'requests': 0,
    };
    modelStats['promptTokens'] = ((modelStats['promptTokens'] as num?) ?? 0) + promptTokens;
    modelStats['completionTokens'] = ((modelStats['completionTokens'] as num?) ?? 0) + completionTokens;
    modelStats['requests'] = ((modelStats['requests'] as num?) ?? 0) + 1;
    models[model] = modelStats;
    stats['models'] = models;

    await prefs.setString('hermes_usage_stats', jsonEncode(stats));
  }

  // --- 网关集群多节点配置 ---
  List<Map<String, dynamic>> _readProfileMetadata(SharedPreferences prefs) {
    final raw = prefs.getString(_keyProfiles);
    if (raw == null) return [];
    final rows = jsonDecode(raw);
    if (rows is! List) return [];
    return rows.whereType<Map>().map(Map<String, dynamic>.from).toList();
  }

  Future<List<GatewayProfile>> getGatewayProfiles() => _withProfiles(() async {
        final prefs = await SharedPreferences.getInstance();
        final rows = _readProfileMetadata(prefs);
        final profiles = <GatewayProfile>[];
        for (final row in rows) {
          final id = GatewayProfile.fromJson(row).id;
          final key = _profileTokenKey(id);
          final legacyToken = row['token']?.toString() ?? '';
          var token = await _secureStorage.read(key: key);
          if (token == null && legacyToken.isNotEmpty) {
            await _secureStorage.write(key: key, value: legacyToken);
            token = legacyToken;
          }
          profiles.add(GatewayProfile.fromJson({...row, 'id': id}, token: token ?? ''));
        }
        if (rows.any((row) => row.containsKey('token'))) {
          await _writeProfileMetadata(prefs, profiles);
        }
        return profiles;
      });

  Future<void> _writeProfileMetadata(
      SharedPreferences prefs, List<GatewayProfile> profiles) async {
    final saved = await prefs.setString(
      _keyProfiles,
      jsonEncode(profiles.map((profile) => profile.toJson()).toList()),
    );
    if (!saved) throw StateError('无法保存网关配置');
  }

  Future<void> saveGatewayProfiles(List<GatewayProfile> profiles) =>
      _withProfiles(() async {
        final prefs = await SharedPreferences.getInstance();
        final previous = _readProfileMetadata(prefs);
        final ids = profiles.map((p) => p.id).toSet();
        for (final profile in profiles) {
          await _secureStorage.write(key: _profileTokenKey(profile.id), value: profile.token);
        }
        await _writeProfileMetadata(prefs, profiles);
        for (final row in previous) {
          final id = row['id']?.toString();
          if (id != null && !ids.contains(id)) {
            await _secureStorage.delete(key: _profileTokenKey(id));
          }
        }
      });

  Future<String?> getSecurityPin() async {
    return _secureStorage.read(key: 'hermes_security_pin');
  }

  Future<void> setSecurityPin(String? pin) async {
    if (pin == null || pin.isEmpty) {
      await _secureStorage.delete(key: 'hermes_security_pin');
    } else {
      await _secureStorage.write(key: 'hermes_security_pin', value: pin);
    }
  }

  // --- 桌面级多标签栏会话记录 ---
  Future<List<String>> getOpenTabSessionIds(String scope) async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getStringList('hermes_open_tab_sessions_$scope') ?? [];
  }

  Future<void> saveOpenTabSessionIds(String scope, List<String> ids) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList('hermes_open_tab_sessions_$scope', ids);
  }

  // --- 系统设置偏好 ---
  Future<ThemeMode> loadThemeMode() async {
    final prefs = await SharedPreferences.getInstance();
    return ThemeMode.values.asNameMap()[prefs.getString('hermes_theme_mode')] ??
        ThemeMode.dark;
  }

  Future<void> saveThemeMode(ThemeMode mode) async {
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setString('hermes_theme_mode', mode.name)) {
      throw StateError('无法保存外观设置');
    }
  }

  Future<bool> getTabStripEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool('hermes_pref_tab_strip') ?? true;
  }

  Future<void> setTabStripEnabled(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('hermes_pref_tab_strip', enabled);
  }

  Future<bool> getHapticFeedbackEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool('hermes_pref_haptic') ?? true;
  }

  Future<void> setHapticFeedbackEnabled(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('hermes_pref_haptic', enabled);
  }

  Future<bool> getNotificationsEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool('hermes_pref_notifications') ?? true;
  }

  Future<void> setNotificationsEnabled(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('hermes_pref_notifications', enabled);
  }

  Future<bool> getHighRiskApprovalEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool('hermes_pref_high_risk_approval') ?? true;
  }

  Future<void> setHighRiskApprovalEnabled(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('hermes_pref_high_risk_approval', enabled);
  }

  // --- 会话本地秒开缓存 (Stale-While-Revalidate) ---
  Future<List<ChatMessage>> getCachedSessionMessages(String scope, String sessionId) async {
    if (sessionId.isEmpty) return [];
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('hermes_msg_cache_${scope}_$sessionId');
    if (raw == null || raw.isEmpty) return [];
    try {
      final list = jsonDecode(raw) as List;
      return list
          .whereType<Map>()
          .map((e) => ChatMessage.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> saveCachedSessionMessages(
      String scope, String sessionId, List<ChatMessage> messages) async {
    if (sessionId.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    final cacheId = '${scope}_$sessionId';
    final recent = messages.length > 40
        ? messages.sublist(messages.length - 40)
        : messages;
    await prefs.setString(
      'hermes_msg_cache_$cacheId',
      jsonEncode(recent.map((m) => m.toJson()).toList()),
    );

    // 维护最多 12 个活跃会话缓存索引，自动淘汰过旧缓存
    final keys =
        (prefs.getStringList('hermes_msg_cache_lru_v2') ?? []).toList();
    keys.remove(cacheId);
    keys.add(cacheId);
    while (keys.length > 12) {
      final evicted = keys.removeAt(0);
      await prefs.remove('hermes_msg_cache_$evicted');
    }
    await prefs.setStringList('hermes_msg_cache_lru_v2', keys);
  }

  // --- Hermes 长期记忆库 (MEMORY.md & USER.md) 本地镜像与持久化 ---
  Future<List<Map<String, dynamic>>> getMemoryEntries() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('hermes_memory_entries');
    if (raw == null || raw.isEmpty) {
      return [
        {
          'id': 'mem_default_1',
          'target': 'memory',
          'content': 'Linux 生产环境默认使用 systemd 与 Docker Compose 管理容器服务。',
          'updatedAt': DateTime.now().toIso8601String(),
        },
        {
          'id': 'mem_default_2',
          'target': 'user',
          'content': '偏好简洁直接的中文技术报告，执行高危删除或重启前需先汇报影响面。',
          'updatedAt': DateTime.now().toIso8601String(),
        },
      ];
    }
    try {
      final list = jsonDecode(raw) as List;
      return list
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> saveMemoryEntries(List<Map<String, dynamic>> entries) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('hermes_memory_entries', jsonEncode(entries));
  }
}
