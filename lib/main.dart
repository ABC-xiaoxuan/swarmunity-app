// ignore: deprecated_member_use
import 'package:flutter/material.dart'
    as legacy_material
    show DefaultMaterialLocalizations;
import 'package:material_ui/material_ui.dart';

import 'core/mobile_theme.dart';
import 'core/node_storage.dart';
import 'core/notification_service.dart';
import 'core/relay_auth_service.dart';
import 'core/system_bridge_service.dart';
import 'pages/node_list_page.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // 控制全局图片解码内存缓存上限（80 张 / 64 MB），防止长会话高频看图导致 OOM
  PaintingBinding.instance.imageCache.maximumSize = 80;
  PaintingBinding.instance.imageCache.maximumSizeBytes = 64 * 1024 * 1024;
  NotificationService.initialize();
  SystemBridgeService.initialize();
  final storage = NodeStorage();
  await MobileTheme.loadSaved(storage);
  runApp(SwarmunityApp(storage: storage));
}

class SwarmunityApp extends StatefulWidget {
  const SwarmunityApp({super.key, this.storage});

  final NodeStorage? storage;

  @override
  State<SwarmunityApp> createState() => _SwarmunityAppState();
}

class _SwarmunityAppState extends State<SwarmunityApp>
    with WidgetsBindingObserver {
  late final NodeStorage _storage;
  late final RelayAuthService _authService;

  @override
  void initState() {
    super.initState();
    _storage = widget.storage ?? NodeStorage();
    _authService = RelayAuthService();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangePlatformBrightness() {
    MobileTheme.refreshForSystemBrightness();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<AppThemeMode>(
      valueListenable: MobileTheme.modeNotifier,
      builder: (context, _, _) {
        return MaterialApp(
          title: 'Swarmunity',
          debugShowCheckedModeBanner: false,
          // 兼容仍引用旧版 flutter/material.dart 的第三方插件（如 flutter_markdown_plus），
          // 防止文本选择菜单等浮层找不到旧版 MaterialLocalizations 而渲染出全屏灰白报错蒙层。
          localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
            legacy_material.DefaultMaterialLocalizations.delegate,
          ],
          theme: MobileTheme.buildMaterialTheme(),
          home: NodeListPage(
            storage: _storage,
            authService: _authService,
          ),
        );
      },
    );
  }
}
