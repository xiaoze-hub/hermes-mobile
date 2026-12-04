import 'package:flutter/material.dart';

import '../../core/theme.dart';
import '../../services/hermes_gateway_service.dart';

class ModelOption {
  const ModelOption(this.provider, this.id, this.label);

  final String provider;
  final String id;
  final String label;
}

class ModelPickerSheet extends StatefulWidget {
  const ModelPickerSheet._({
    required this.gateway,
    required this.currentModel,
  });

  final HermesGatewayService gateway;
  final String currentModel;

  static Future<ModelOption?> show(
    BuildContext context, {
    required HermesGatewayService gateway,
    required String currentModel,
  }) =>
      showModalBottomSheet<ModelOption>(
        context: context,
        isScrollControlled: true,
        backgroundColor: HermesTheme.surfaceElevated,
        showDragHandle: true,
        builder: (_) =>
            ModelPickerSheet._(gateway: gateway, currentModel: currentModel),
      );

  @override
  State<ModelPickerSheet> createState() => _ModelPickerSheetState();
}

class _ModelPickerSheetState extends State<ModelPickerSheet> {
  final _search = TextEditingController();
  Map<String, List<ModelOption>> _providers = {};
  Map<String, String> _providerLabels = {};
  bool _loading = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _load({bool refresh = false}) async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final result = await widget.gateway.getModelOptions(refresh: refresh);
      final providers = <String, List<ModelOption>>{};
      final labels = <String, String>{};
      final rows = result['providers'];
      if (rows is! List) {
        throw const FormatException('无法识别模型目录');
      }
      for (final row in rows.whereType<Map>()) {
        final provider = (row['slug'] ?? row['id'] ?? row['name'])?.toString();
        final models = row['models'];
        if (provider == null || provider.isEmpty || models is! List) continue;
        labels[provider] =
            (row['display_name'] ?? row['label'] ?? row['name'] ?? provider)
                .toString();
        for (final model in models) {
          final id = model is Map
              ? (model['id'] ?? model['model'] ?? model['name'])?.toString()
              : model is String
                  ? model
                  : null;
          if (id == null || id.trim().isEmpty) continue;
          final label = model is Map ? model['name']?.toString() ?? id : id;
          providers.putIfAbsent(provider, () => []).add(
                ModelOption(provider, id, label),
              );
        }
      }
      if (!mounted) return;
      setState(() {
        _providers = providers;
        _providerLabels = labels;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = refresh ? '模型目录刷新失败，请重试' : '无法读取模型目录，请重试';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final query = _search.text.trim().toLowerCase();
    final models = <MapEntry<String, List<ModelOption>>>[];
    for (final entry in _providers.entries) {
      final label = _providerLabels[entry.key] ?? entry.key;
      final providerMatches = entry.key.toLowerCase().contains(query) ||
          label.toLowerCase().contains(query);
      final matches = providerMatches
          ? entry.value
          : entry.value
              .where((model) =>
                  model.id.toLowerCase().contains(query) ||
                  model.label.toLowerCase().contains(query))
              .toList();
      if (matches.isNotEmpty) models.add(MapEntry(entry.key, matches));
    }

    final media = MediaQuery.of(context);
    return Padding(
      padding: EdgeInsets.only(bottom: media.viewInsets.bottom),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: media.size.height * 0.72,
          child: Column(
            children: [
              ListTile(
                leading: const Icon(Icons.auto_awesome_rounded,
                    color: HermesTheme.accent),
                title: const Text('切换执行模型'),
                subtitle: Text(
                    '${models.fold<int>(0, (total, entry) => total + entry.value.length)} 个模型'),
                trailing: IconButton(
                  tooltip: '刷新模型列表',
                  onPressed: _loading ? null : () => _load(refresh: true),
                  icon: const Icon(Icons.refresh),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: TextField(
                  controller: _search,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    labelText: '搜索模型名称或厂商',
                    prefixIcon: const Icon(Icons.search),
                    suffixIcon: _search.text.isEmpty
                        ? null
                        : IconButton(
                            tooltip: '清除搜索',
                            onPressed: () => setState(_search.clear),
                            icon: const Icon(Icons.close),
                          ),
                  ),
                ),
              ),
              if (_loading) const LinearProgressIndicator(),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(_error!,
                      style: const TextStyle(color: HermesTheme.textDim)),
                ),
              Expanded(
                child: models.isEmpty
                    ? Center(
                        child: Text(
                          _loading
                              ? '正在读取模型目录…'
                              : query.isNotEmpty
                                  ? '无匹配模型'
                                  : '网关暂未返回可用模型',
                          style: const TextStyle(color: HermesTheme.textDim),
                        ),
                      )
                    : ListView.builder(
                        keyboardDismissBehavior:
                            ScrollViewKeyboardDismissBehavior.onDrag,
                        padding: const EdgeInsets.fromLTRB(14, 4, 14, 20),
                        itemCount: models.length,
                        itemBuilder: (context, index) {
                          final entry = models[index];
                          return Card(
                            child: ExpansionTile(
                              key: ValueKey((entry.key, query)),
                              initiallyExpanded: query.isNotEmpty ||
                                  widget.currentModel
                                      .startsWith('${entry.key}/'),
                              title:
                                  Text(_providerLabels[entry.key] ?? entry.key),
                              subtitle: Text(
                                  '${entry.value.length} 个模型 · ${entry.key}'),
                              children: [
                                for (final model in entry.value)
                                  ListTile(
                                    selected: '${model.provider}/${model.id}' ==
                                        widget.currentModel,
                                    title: Text(model.label),
                                    subtitle: model.label == model.id
                                        ? null
                                        : Text(model.id),
                                    onTap: () => Navigator.pop(context, model),
                                  ),
                              ],
                            ),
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
