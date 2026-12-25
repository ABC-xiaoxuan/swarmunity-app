import 'package:material_ui/material_ui.dart';

import 'core/mobile_theme.dart';
import 'core/node_storage.dart';
import 'core/notification_service.dart';
import 'core/relay_auth_service.dart';
import 'pages/node_list_page.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  NotificationService.initialize();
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
