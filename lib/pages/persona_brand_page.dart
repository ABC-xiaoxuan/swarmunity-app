import 'dart:io';

import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../core/download_service.dart';
import '../core/mobile_theme.dart';
import '../core/swarm_api_client.dart';
import '../core/system_bridge_service.dart';
import '../models/swarm_models.dart';
import '../models/v180_models.dart';
import '../widgets/brand_avatar.dart';
import '../widgets/top_toast.dart';

/// 原生「助理人设、形象与角色包」管理页（对齐上游 `PersonaModal.jsx` + `/api/brand/*` + `/api/character-pack/*`）。
class PersonaBrandPage extends StatefulWidget {
  const PersonaBrandPage({
    super.key,
    required this.api,
    required this.initialBrand,
    this.onBrandChanged,
  });

  final SwarmApiClient api;
  final BrandInfo initialBrand;
  final ValueChanged<BrandInfo>? onBrandChanged;

  @override
  State<PersonaBrandPage> createState() => _PersonaBrandPageState();
}

class _PersonaBrandPageState extends State<PersonaBrandPage> {
  final ImagePicker _picker = ImagePicker();

  final TextEditingController _brandNameCtrl = TextEditingController();
  final TextEditingController _assistantNameCtrl = TextEditingController();
  final TextEditingController _shortTabCtrl = TextEditingController();

  final TextEditingController _summaryCtrl = TextEditingController();
  final TextEditingController _addressCtrl = TextEditingController();
  final TextEditingController _toneCtrl = TextEditingController();
  final TextEditingController _catchphraseCtrl = TextEditingController();
  final TextEditingController _avoidCtrl = TextEditingController();

  late BrandInfo _brand;
  PersonaProfile? _persona;
  bool _personaEnabled = false;
  bool _loading = true;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _brand = widget.initialBrand;
    _syncBrandInputs(_brand);
    _loadAll();
  }

  @override
  void dispose() {
    _brandNameCtrl.dispose();
    _assistantNameCtrl.dispose();
    _shortTabCtrl.dispose();
    _summaryCtrl.dispose();
    _addressCtrl.dispose();
    _toneCtrl.dispose();
    _catchphraseCtrl.dispose();
    _avoidCtrl.dispose();
    super.dispose();
  }

  void _syncBrandInputs(BrandInfo b) {
    _brandNameCtrl.text = b.name;
    _assistantNameCtrl.text = b.assistantName;
    _shortTabCtrl.text = b.shortTab;
  }

  void _syncPersonaInputs(PersonaProfile p) {
    _personaEnabled = p.enabled;
    _summaryCtrl.text = p.summary;
    _addressCtrl.text = p.addressUser;
    _toneCtrl.text = p.toneRules.join('\n');
    _catchphraseCtrl.text = p.catchphrases.join('，');
    _avoidCtrl.text = p.avoidRules.join('\n');
  }

  Future<void> _loadAll() async {
    setState(() => _loading = true);
    try {
      final results = await Future.wait<dynamic>([
        widget.api.fetchBrand().catchError((_) => _brand),
        widget.api.fetchPersona().catchError((_) => const PersonaProfile()),
      ]);
      if (!mounted) return;
      final b = (results[0] as BrandInfo?) ?? _brand;
      final p = results[1] as PersonaProfile;
      _syncBrandInputs(b);
      _syncPersonaInputs(p);
      setState(() {
        _brand = b;
        _persona = p;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  List<String> _splitLines(String raw) {
    return raw
        .split(RegExp(r'[\n\r]+'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
  }

  List<String> _splitTokens(String raw) {
    return raw
        .split(RegExp(r'[,，\n]+'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
  }

  Future<void> _saveBrandNames() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final updated = await widget.api.patchBrand(
        name: _brandNameCtrl.text.trim(),
        assistantName: _assistantNameCtrl.text.trim(),
        shortTab: _shortTabCtrl.text.trim(),
      );
      if (!mounted) return;
      setState(() {
        _brand = updated;
        _busy = false;
      });
      widget.onBrandChanged?.call(updated);
      TopToast.show(context, '已保存工作台与助理名称');
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      TopToast.show(context, '保存失败：$e', isError: true);
    }
  }

  Future<void> _pickAndUploadAvatar() async {
    if (_busy) return;
    final picked = await _picker.pickImage(
      source: ImageSource.gallery,
      maxWidth: 768,
      maxHeight: 768,
      imageQuality: 88,
    );
    if (picked == null) return;
    setState(() => _busy = true);
    try {
      final bytes = await picked.readAsBytes();
      final lower = picked.name.toLowerCase();
      final mime = lower.endsWith('.png')
          ? 'image/png'
          : lower.endsWith('.webp')
              ? 'image/webp'
              : 'image/jpeg';
      final updated = await widget.api.uploadBrandImage(
        bytes: bytes,
        fileName: picked.name,
        mimeType: mime,
        slot: 'avatar',
        removeBg: false,
        autoAvatar: true,
      );
      if (!mounted) return;
      setState(() {
        _brand = updated;
        _busy = false;
      });
      widget.onBrandChanged?.call(updated);
      TopToast.show(context, '已更新助理头像');
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      TopToast.show(context, '上传头像失败：$e', isError: true);
    }
  }

  Future<void> _savePersona() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final updated = await widget.api.savePersona(
        enabled: _personaEnabled,
        summary: _summaryCtrl.text.trim(),
        addressUser: _addressCtrl.text.trim(),
        toneRules: _splitLines(_toneCtrl.text),
        catchphrases: _splitTokens(_catchphraseCtrl.text),
        avoidRules: _splitLines(_avoidCtrl.text),
      );
      if (!mounted) return;
      _syncPersonaInputs(updated);
      setState(() {
        _persona = updated;
        _busy = false;
      });
      TopToast.show(context, '已保存助理性格人设（v${updated.version}）');
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      TopToast.show(context, '保存人设失败：$e', isError: true);
    }
  }

  Future<void> _exportCharacterPack() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final res = await DownloadService.downloadHttpUrl(
        url: widget.api.characterPackExportUrl(),
        suggestedFileName: '${_brand.name}.swarmpack.zip',
        mimeType: 'application/zip',
        cookieHeader: widget.api.cookieHeader,
      );
      if (!mounted) return;
      TopToast.show(
        context,
        res.success ? '已导出到下载目录：${res.fileName ?? '角色包'}' : res.message,
        isError: !res.success,
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _importCharacterPack() async {
    if (_busy) return;
    PickedDocumentFile? picked;
    try {
      picked = await SystemBridgeService.pickDocumentFile(
        mimeTypes: const <String>['application/zip', 'application/octet-stream'],
      );
    } catch (e) {
      if (mounted) TopToast.show(context, '选文件失败：$e', isError: true);
      return;
    }
    if (picked == null || !mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: MobileTheme.bgCard,
        title: const Text('导入角色包？'),
        content: Text('将从「${picked!.name}」导入形象、人设与音色配置并覆盖当前设置。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('确认导入'),
          ),
        ],
      ),
    );
    if (ok != true) {
      await SystemBridgeService.deleteTempFile(picked.path);
      return;
    }
    setState(() => _busy = true);
    try {
      final bytes = await File(picked.path).readAsBytes();
      await widget.api.importCharacterPack(bytes);
      await _loadAll();
      if (!mounted) return;
      widget.onBrandChanged?.call(_brand);
      TopToast.show(context, '角色包导入成功');
    } catch (e) {
      if (!mounted) return;
      TopToast.show(context, '导入角色包失败：$e', isError: true);
    } finally {
      await SystemBridgeService.deleteTempFile(picked.path);
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _resetAllCharacter() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: MobileTheme.bgCard,
        title: const Text('恢复纯净默认角色？'),
        content: const Text('将把品牌名、助理头像与性格人设全部恢复为默认 Swarmunity 配置。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: MobileTheme.coral),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('确认恢复'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _busy = true);
    try {
      await widget.api.resetCharacterPack();
      await _loadAll();
      if (!mounted) return;
      widget.onBrandChanged?.call(_brand);
      TopToast.show(context, '已恢复默认角色配置');
    } catch (e) {
      if (!mounted) return;
      TopToast.show(context, '恢复失败：$e', isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    MobileTheme.watch(context);
    return Scaffold(
      backgroundColor: MobileTheme.bg,
      appBar: AppBar(
        backgroundColor: MobileTheme.bg,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        title: Text(
          '助理人设与形象',
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w700,
            color: MobileTheme.text,
          ),
        ),
      ),
      body: _loading
          ? Center(
              child: CircularProgressIndicator(color: MobileTheme.accent),
            )
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 36),
              children: [
                _sectionTitle('形象与名称'),
                const SizedBox(height: 8),
                _card(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          BrandAvatar(
                            brand: _brand,
                            api: widget.api,
                            size: 52,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              children: [
                                OutlinedButton.icon(
                                  onPressed:
                                      _busy ? null : _pickAndUploadAvatar,
                                  icon: const Icon(Icons.photo_library_outlined,
                                      size: 16),
                                  label: const Text('从相册换头像'),
                                  style: OutlinedButton.styleFrom(
                                    visualDensity: VisualDensity.compact,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _brandNameCtrl,
                        decoration: const InputDecoration(
                          labelText: '工作台名称',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            flex: 2,
                            child: TextField(
                              controller: _assistantNameCtrl,
                              decoration: const InputDecoration(
                                labelText: '助理名称',
                                border: OutlineInputBorder(),
                                isDense: true,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: TextField(
                              controller: _shortTabCtrl,
                              decoration: const InputDecoration(
                                labelText: '底栏简称',
                                border: OutlineInputBorder(),
                                isDense: true,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      FilledButton(
                        onPressed: _busy ? null : _saveBrandNames,
                        child: const Text('保存名称'),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 18),
                _sectionTitle(
                  '性格人设${_persona != null && _persona!.version > 0 ? ' · v${_persona!.version}' : ''}',
                ),
                const SizedBox(height: 8),
                _card(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Material(
                        color: Colors.transparent,
                        clipBehavior: Clip.antiAlias,
                        child: SwitchListTile.adaptive(
                          contentPadding: EdgeInsets.zero,
                          dense: true,
                          title: const Text('启用自定义性格人设',
                              style: TextStyle(
                                  fontSize: 13.5, fontWeight: FontWeight.w600)),
                          value: _personaEnabled,
                          onChanged: (v) => setState(() => _personaEnabled = v),
                        ),
                      ),
                      const SizedBox(height: 6),
                      TextField(
                        controller: _addressCtrl,
                        decoration: const InputDecoration(
                          labelText: '对你的称呼（如 老板 / 晓轩）',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: _summaryCtrl,
                        maxLines: 3,
                        minLines: 2,
                        decoration: const InputDecoration(
                          labelText: '人设总览与性格定位',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: _toneCtrl,
                        maxLines: 3,
                        decoration: const InputDecoration(
                          labelText: '语气规则（每行一条）',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: _catchphraseCtrl,
                        decoration: const InputDecoration(
                          labelText: '常用口癖（逗号分隔）',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: _avoidCtrl,
                        maxLines: 2,
                        decoration: const InputDecoration(
                          labelText: '避讳规则（每行一条）',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                      const SizedBox(height: 12),
                      FilledButton(
                        onPressed: _busy ? null : _savePersona,
                        child: Text(_busy ? '处理中…' : '保存性格人设'),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 18),
                _sectionTitle('角色包导入与导出'),
                const SizedBox(height: 8),
                _card(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: _busy ? null : _exportCharacterPack,
                              icon: const Icon(Icons.download_rounded, size: 16),
                              label: const Text('导出角色包'),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: _busy ? null : _importCharacterPack,
                              icon: const Icon(Icons.upload_file_rounded,
                                  size: 16),
                              label: const Text('导入角色包'),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      TextButton.icon(
                        style: TextButton.styleFrom(
                          foregroundColor: MobileTheme.coral,
                        ),
                        onPressed: _busy ? null : _resetAllCharacter,
                        icon: const Icon(Icons.restore_rounded, size: 16),
                        label: const Text('一键恢复纯净默认角色'),
                      ),
                    ],
                  ),
                ),
              ],
            ),
    );
  }

  Widget _sectionTitle(String title) {
    return Text(
      title,
      style: TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w700,
        color: MobileTheme.textSoft,
      ),
    );
  }

  Widget _card({required Widget child}) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: MobileTheme.bgCard,
        borderRadius: BorderRadius.circular(15),
        border: Border.all(
          color: MobileTheme.border.withValues(alpha: 0.72),
          width: 0.8,
        ),
      ),
      child: child,
    );
  }
}
