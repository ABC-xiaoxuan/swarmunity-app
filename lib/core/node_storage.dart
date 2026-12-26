import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/node_config.dart';
import '../models/swarm_models.dart';
import 'mobile_theme.dart';
import 'platform_env.dart';

/// 本地持久化节点配置（含中继密码加密存储）、主题模式、小票偏好与 OTA 更新配置。
class NodeStorage {
  NodeStorage({
    FlutterSecureStorage? secureStorage,
  }) : _secureStorage = secureStorage ??
            const FlutterSecureStorage(
              aOptions: AndroidOptions(resetOnError: true),
            );

  static const String _nodesKey = 'swarmunity_nodes_v1';
  static const String _lastNodeIdKey = 'swarmunity_last_node_id';
  static const String _autoEnterKey = 'swarmunity_auto_enter_last_node';
  static const String _bgNotifyKey = 'swarmunity_bg_notifications_enabled';
  static const String _themeModeKey = 'swarmunity_theme_mode_v1';
  static const String _receiptDarkKey = 'swarmunity_receipt_dark_mode';
  static const String _otaUrlKey = 'swarmunity_ota_manifest_url';
  static const String _otaAutoCheckKey = 'swarmunity_ota_auto_check';
  static const String _brandCachePrefix = 'swarmunity_brand_cache_v1_';
  static const String _petVisibleKey = 'swarmunity_pet_floating_visible_v1';
  static const String _petNotifyKey = 'swarmunity_pet_notifications_v1';
  static const String _pluginPetKey = 'swarmunity_plugin_pet_enabled_v1';
  static const String _pluginReceiptKey = 'swarmunity_plugin_receipt_enabled_v1';
  static const String _pluginStyleKey = 'swarmunity_plugin_style_enabled_v1';
  static const String _collabNickKey = 'swarmunity_collab_nick_v1';
  static const String _draftsPrefix = 'swarmunity_input_drafts_v1_';
  static const int _maxDraftEntriesPerNode = 60;

  final FlutterSecureStorage _secureStorage;

  Future<List<NodeConfig>> loadNodes() async {
    if (isHarmonyOS) {
      try {
        final prefs = await SharedPreferences.getInstance();
        final raw = prefs.getString(_nodesKey);
        if (raw == null || raw.trim().isEmpty) return <NodeConfig>[];
        return NodeConfig.decodeList(raw);
      } catch (_) {
        return <NodeConfig>[];
      }
    }
    try {
      final raw = await _secureStorage.read(key: _nodesKey);
      if (raw == null || raw.trim().isEmpty) return <NodeConfig>[];
      return NodeConfig.decodeList(raw);
    } catch (_) {
      try {
        final prefs = await SharedPreferences.getInstance();
        final raw = prefs.getString(_nodesKey);
        if (raw == null || raw.trim().isEmpty) return <NodeConfig>[];
        return NodeConfig.decodeList(raw);
      } catch (_) {
        return <NodeConfig>[];
      }
    }
  }

  Future<void> saveNodes(List<NodeConfig> nodes) async {
    final normalized = <NodeConfig>[
      for (var i = 0; i < nodes.length; i++) nodes[i].copyWith(order: i),
    ];
    final encoded = NodeConfig.encodeList(normalized);
    if (isHarmonyOS) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_nodesKey, encoded);
      return;
    }
    try {
      await _secureStorage.write(key: _nodesKey, value: encoded);
    } catch (_) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_nodesKey, encoded);
    }
  }

  Future<String?> getLastNodeId() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_lastNodeIdKey);
  }

  Future<void> setLastNodeId(String? nodeId) async {
    final prefs = await SharedPreferences.getInstance();
    if (nodeId == null || nodeId.isEmpty) {
      await prefs.remove(_lastNodeIdKey);
    } else {
      await prefs.setString(_lastNodeIdKey, nodeId);
    }
  }

  Future<bool> getAutoEnterLastNode() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_autoEnterKey) ?? false;
  }

  Future<void> setAutoEnterLastNode(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_autoEnterKey, enabled);
  }

  Future<bool> getBackgroundNotificationsEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_bgNotifyKey) ?? true;
  }

  Future<void> setBackgroundNotificationsEnabled(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_bgNotifyKey, enabled);
  }

  Future<AppThemeMode> getThemeMode() async {
    final prefs = await SharedPreferences.getInstance();
    return AppThemeMode.fromStorage(prefs.getString(_themeModeKey));
  }

  Future<void> setThemeMode(AppThemeMode mode) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_themeModeKey, mode.storageValue);
  }

  Future<bool> getReceiptDarkMode() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_receiptDarkKey) ?? false;
  }

  Future<void> setReceiptDarkMode(bool dark) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_receiptDarkKey, dark);
  }

  Future<String> getOtaManifestUrl() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_otaUrlKey)?.trim() ?? '';
  }

  Future<void> setOtaManifestUrl(String url) async {
    final prefs = await SharedPreferences.getInstance();
    final trimmed = url.trim();
    if (trimmed.isEmpty) {
      await prefs.remove(_otaUrlKey);
    } else {
      await prefs.setString(_otaUrlKey, trimmed);
    }
  }

  Future<bool> getOtaAutoCheck() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_otaAutoCheckKey) ?? true;
  }

  Future<void> setOtaAutoCheck(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_otaAutoCheckKey, enabled);
  }

  Future<BrandInfo?> getCachedBrand(String nodeId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('$_brandCachePrefix$nodeId');
      if (raw == null || raw.trim().isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        return BrandInfo.fromJson(
          decoded.map((k, v) => MapEntry(k.toString(), v)),
        );
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  Future<void> saveCachedBrand(String nodeId, BrandInfo brand) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        '$_brandCachePrefix$nodeId',
        jsonEncode(brand.toJson()),
      );
    } catch (_) {}
  }

  Future<bool> getPetFloatingVisible() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_petVisibleKey) ?? true;
  }

  Future<void> setPetFloatingVisible(bool visible) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_petVisibleKey, visible);
  }

  Future<bool> getPetNotificationsEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_petNotifyKey) ?? true;
  }

  Future<void> setPetNotificationsEnabled(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_petNotifyKey, enabled);
  }

  Future<MobilePluginPrefs> getMobilePluginPrefs() async {
    final prefs = await SharedPreferences.getInstance();
    return MobilePluginPrefs(
      petEnabled: prefs.getBool(_pluginPetKey) ?? true,
      tokenReceiptEnabled: prefs.getBool(_pluginReceiptKey) ?? true,
      styleMirrorEnabled: prefs.getBool(_pluginStyleKey) ?? true,
    );
  }

  Future<void> saveMobilePluginPrefs(MobilePluginPrefs value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_pluginPetKey, value.petEnabled);
    await prefs.setBool(_pluginReceiptKey, value.tokenReceiptEnabled);
    await prefs.setBool(_pluginStyleKey, value.styleMirrorEnabled);
  }

  Future<String> getCollabNickname() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_collabNickKey)?.trim() ?? '';
  }

  Future<void> setCollabNickname(String nick) async {
    final prefs = await SharedPreferences.getInstance();
    final trimmed = nick.trim();
    if (trimmed.isEmpty) {
      await prefs.remove(_collabNickKey);
    } else {
      await prefs.setString(_collabNickKey, trimmed);
    }
  }

  /// 读取某节点下全部未发送本地草稿（key 通常为 `work_<workId>` 或 `assistant_main`）。
  Future<Map<String, String>> loadDrafts(String nodeId) async {
    if (nodeId.trim().isEmpty) return <String, String>{};
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('$_draftsPrefix$nodeId');
      if (raw == null || raw.trim().isEmpty) return <String, String>{};
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return <String, String>{};
      final result = <String, String>{};
      decoded.forEach((k, v) {
        final key = k.toString().trim();
        final text = v?.toString() ?? '';
        if (key.isNotEmpty && text.trim().isNotEmpty) {
          result[key] = text;
        }
      });
      return result;
    } catch (_) {
      return <String, String>{};
    }
  }

  Future<String> getDraft(String nodeId, String draftKey) async {
    final all = await loadDrafts(nodeId);
    return all[draftKey] ?? '';
  }

  Future<void> saveDraft(String nodeId, String draftKey, String text) async {
    if (nodeId.trim().isEmpty || draftKey.trim().isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final all = await loadDrafts(nodeId);
      if (text.trim().isEmpty) {
        if (!all.containsKey(draftKey)) return;
        all.remove(draftKey);
      } else {
        // 移除再插入，把最近编辑的条目保持在末尾，超过上限时淘汰最旧草稿
        all.remove(draftKey);
        all[draftKey] = text;
        while (all.length > _maxDraftEntriesPerNode) {
          all.remove(all.keys.first);
        }
      }
      if (all.isEmpty) {
        await prefs.remove('$_draftsPrefix$nodeId');
      } else {
        await prefs.setString('$_draftsPrefix$nodeId', jsonEncode(all));
      }
    } catch (_) {}
  }

  Future<void> clearAllDrafts(String nodeId) async {
    if (nodeId.trim().isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('$_draftsPrefix$nodeId');
    } catch (_) {}
  }
}

/// 手机端本地插件功能总开关（互不影响电脑网页端配置）。
class MobilePluginPrefs {
  const MobilePluginPrefs({
    this.petEnabled = true,
    this.tokenReceiptEnabled = true,
    this.styleMirrorEnabled = true,
  });

  final bool petEnabled;
  final bool tokenReceiptEnabled;
  final bool styleMirrorEnabled;

  int get enabledCount =>
      (petEnabled ? 1 : 0) +
      (tokenReceiptEnabled ? 1 : 0) +
      (styleMirrorEnabled ? 1 : 0);

  MobilePluginPrefs copyWith({
    bool? petEnabled,
    bool? tokenReceiptEnabled,
    bool? styleMirrorEnabled,
  }) {
    return MobilePluginPrefs(
      petEnabled: petEnabled ?? this.petEnabled,
      tokenReceiptEnabled: tokenReceiptEnabled ?? this.tokenReceiptEnabled,
      styleMirrorEnabled: styleMirrorEnabled ?? this.styleMirrorEnabled,
    );
  }
}
