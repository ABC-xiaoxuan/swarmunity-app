import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:swarmunity_app/core/mobile_theme.dart';
import 'package:swarmunity_app/core/node_storage.dart';
import 'package:swarmunity_app/core/relay_auth_service.dart';
import 'package:swarmunity_app/core/swarm_api_client.dart';
import 'package:swarmunity_app/models/node_config.dart';
import 'package:swarmunity_app/models/swarm_models.dart';
import 'package:swarmunity_app/models/token_receipt_models.dart';
import 'package:swarmunity_app/pages/usage_receipt_sheet.dart';
import 'package:swarmunity_app/widgets/top_toast.dart';

class _FakeUsageReceiptApi extends SwarmApiClient {
  _FakeUsageReceiptApi()
      : super(
          node: NodeConfig(
            id: 'n1',
            name: 'Local',
            mode: NodeMode.direct,
            url: 'http://127.0.0.1:3721',
            createdAt: DateTime(2026, 12, 26),
          ),
          authService: RelayAuthService(),
        );

  int quotaCalls = 0;
  int receiptCalls = 0;

  @override
  Future<DetailedQuotaOverview> fetchDetailedQuota({
    bool forceRefresh = false,
    bool usePlugin = true,
  }) async {
    quotaCalls++;
    return DetailedQuotaOverview.fromJson(
      <String, dynamic>{
        'fetched_local': '2026-12-26 09:43',
        'agy': <String, dynamic>{
          'ok': true,
          'groups': <Map<String, dynamic>>[
            <String, dynamic>{
              'name': 'Gemini Models',
              'short_name': 'Gemini',
              'description': 'Gemini Neon, Carbon',
              'buckets': <Map<String, dynamic>>[
                <String, dynamic>{
                  'id': 'gemini-5h',
                  'label': '5 小时',
                  'window': '5h',
                  'remaining_pct': 97.2,
                  'reset_in': '4小时49分后',
                },
                <String, dynamic>{
                  'id': 'gemini-weekly',
                  'label': '周额度',
                  'window': 'weekly',
                  'remaining_pct': 57.5,
                  'reset_in': '23小时44分后',
                },
              ],
            },
          ],
        },
        'codex': <String, dynamic>{
          'ok': true,
          'mode': 'local_sessions',
          'provider': 'magpie',
          'note': '网关无余额接口，已切换本地统计',
          'window_days': 14,
          'sessions_count': 10,
          'today': <String, dynamic>{
            'requests': 12,
            'total_tokens': 1250000,
            'estimated_cost': 2.15,
            'cache_hit_pct': 82.4,
          },
          'last_7d': <String, dynamic>{
            'requests': 80,
            'total_tokens': 9800000,
            'estimated_cost': 16.4,
            'cache_hit_pct': 84.1,
          },
          'total': <String, dynamic>{
            'requests': 120,
            'total_tokens': 14200000,
            'estimated_cost': 22.8,
            'cache_hit_pct': 85.0,
          },
        },
      },
      fromPlugin: true,
    );
  }

  @override
  Future<TokenReceiptData> fetchTokenReceipt({
    String range = 'today',
    String engine = 'all',
    bool force = false,
  }) async {
    receiptCalls++;
    return TokenReceiptData.fromJson(<String, dynamic>{
      'generated_local': '2026-12-26 09:43',
      'date_label': '2026-12-26',
      'node': 'daiweixuan',
      'range': range,
      'range_label': range == '7d' ? '7 天' : '今日',
      'engine': engine,
      'receipt_no': '#SW-261226-07',
      'barcode_text': 'SW-20261226-DAIWEIXUAN-275M',
      'input_tokens': 1582174,
      'cache_read_tokens': 25788902,
      'output_tokens': 121712,
      'total_tokens': 27492788,
      'cache_hit_rate': 94.2,
      'estimated_api_value_usd': 11.25,
      'cache_saved_usd': 24.18,
      'sessions_count': 7,
      'turns_count': 139,
      'tool_calls_count': 147,
      'files_read_count': 30,
      'peak_context_tokens': 369450,
      'duration_minutes': 583,
      'avg_tokens_per_turn': 197790,
      'fun_comparison': '约合 2.5 杯美式',
      'ascii_receipt': 'SWARMUNITY RECEIPT #SW-261226-07',
      'models': <Map<String, dynamic>>[
        <String, dynamic>{
          'engine': 'agy',
          'model': 'gemini-4-neon-high',
          'label': 'Gemini Neon (High)',
          'input_tokens': 1396152,
          'cache_read_tokens': 25463121,
          'output_tokens': 114157,
          'total_tokens': 26973430,
          'turns_count': 128,
          'cache_hit_rate': 94.8,
          'estimated_api_value_usd': 10.84,
        },
      ],
    });
  }
}

void main() {
  testWidgets(
      'UsageReceiptSheet lazily loads tabs, shows hero quota, clickable context, and upgraded receipt at 390x844',
      (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      TopToast.dismiss();
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final api = _FakeUsageReceiptApi();
    final storage = NodeStorage();
    String? openedWorkId;

    final snapshot = DashboardSnapshot(
      generatedAt: '2026-12-26T09:43:00Z',
      acpAlive: true,
      items: <ManagedWorkItem>[
        const ManagedWorkItem(
          workId: 'w-hot',
          title: '性能优化主任务',
          project: 'swarmunity-app',
          sourceType: 'agy',
          userStage: 'active',
          state: 'running',
          worker: SwarmWorkerState(
            sessionId: 's1',
            usedTokens: 165000,
            contextSize: 200000,
          ),
        ),
      ],
    );

    await MobileTheme.setMode(AppThemeMode.appleLight);
    await tester.pumpWidget(
      MaterialApp(
        theme: MobileTheme.buildMaterialTheme(),
        home: Builder(
          builder: (ctx) => Scaffold(
            body: Center(
              child: FilledButton(
                onPressed: () {
                  showUsageReceiptSheet(
                    ctx,
                    api: api,
                    storage: storage,
                    snapshot: snapshot,
                    initialTab: 0,
                    onOpenWorkId: (wid) => openedWorkId = wid,
                  );
                },
                child: const Text('OPEN_QUOTA'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('OPEN_QUOTA'));
    await tester.pumpAndSettle();

    // Lazy loading: opening Quota tab does NOT scan Receipt until user switches tabs
    expect(api.quotaCalls, 1);
    expect(api.receiptCalls, 0);
    expect(find.text('核心配额总览'), findsOneWidget);
    expect(find.text('97%'), findsWidgets);

    // Switch to Token Receipt tab -> triggers receipt fetch
    await tester.tap(find.text('Token 小票'));
    await tester.pumpAndSettle();
    expect(api.receiptCalls, 1);
    expect(find.text('SWARMUNITY'), findsOneWidget);
    expect(find.text('缓95%'), findsOneWidget);
    expect(find.text('保存图片'), findsOneWidget);
    expect(find.text('复制文字'), findsOneWidget);

    // Switch receipt paper theme (热敏 -> 暗夜)
    await tester.tap(find.text('热敏'));
    await tester.pumpAndSettle();
    expect(find.text('暗夜'), findsOneWidget);

    // Switch back to Quota tab and tap active context row to jump to session
    await tester.tap(find.text('额度监控'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('性能优化主任务'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('性能优化主任务'));
    await tester.pumpAndSettle();
    expect(openedWorkId, 'w-hot');

    expect(tester.takeException(), isNull);
  });
}
