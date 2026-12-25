import 'package:flutter_test/flutter_test.dart';
import 'package:swarmunity_app/core/cookie_parser.dart';
import 'package:swarmunity_app/core/mobile_theme.dart';
import 'package:swarmunity_app/core/notification_service.dart';
import 'package:swarmunity_app/core/ota_update_service.dart';
import 'package:swarmunity_app/core/relay_auth_service.dart';
import 'package:swarmunity_app/core/swarm_api_client.dart';
import 'package:swarmunity_app/core/url_utils.dart';
import 'package:swarmunity_app/models/node_config.dart';
import 'package:swarmunity_app/models/style_mirror_models.dart';
import 'package:swarmunity_app/models/swarm_models.dart';
import 'package:swarmunity_app/models/token_receipt_models.dart';
import 'package:swarmunity_app/pages/file_viewer_page.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('UrlUtils 节点 URL 规范化', () {
    test('规范化带子路径与末尾斜杠的公网中继 URL', () {
      expect(
        UrlUtils.normalizeBaseUrl('  https://example.com/zl///  '),
        'https://example.com/zl',
      );
      expect(
        UrlUtils.buildEntryUrl('https://example.com/zl'),
        'https://example.com/zl/',
      );
      expect(
        UrlUtils.buildLoginUrl('https://example.com/zl/'),
        'https://example.com/zl/api/auth/login',
      );
      expect(
        UrlUtils.extractCookiePathPrefix('https://example.com/zl'),
        '/zl/',
      );
    });

    test('无协议时按公网域名与局域网 IP 自动补齐协议', () {
      expect(
        UrlUtils.normalizeBaseUrl('relay.example.com/zl'),
        'https://relay.example.com/zl',
      );
      expect(
        UrlUtils.normalizeBaseUrl('192.168.1.88:3721/'),
        'http://192.168.1.88:3721',
      );
      expect(
        UrlUtils.normalizeBaseUrl('localhost:3721'),
        'http://localhost:3721',
      );
      expect(
        UrlUtils.normalizeBaseUrl('100.80.12.3:3721'),
        'http://100.80.12.3:3721',
      );
    });

    test('去除默认端口与查询参数、锚点', () {
      expect(
        UrlUtils.normalizeBaseUrl('https://example.com:443/zl/?foo=1#bar'),
        'https://example.com/zl',
      );
      expect(
        UrlUtils.normalizeBaseUrl('http://192.168.1.5:80/'),
        'http://192.168.1.5',
      );
      expect(
        UrlUtils.extractCookiePathPrefix('https://example.com/'),
        '/',
      );
    });

    test('非法地址抛出 FormatException', () {
      expect(() => UrlUtils.normalizeBaseUrl(''), throwsFormatException);
      expect(
        () => UrlUtils.normalizeBaseUrl('ftp://example.com'),
        throwsFormatException,
      );
      expect(UrlUtils.isValidNodeUrl('   '), isFalse);
      expect(UrlUtils.isValidNodeUrl('http://192.168.1.10:3721'), isTrue);
    });
  });

  group('CookieParser Set-Cookie 解析', () {
    test('解析带子路径、HttpOnly、Secure、SameSite、Max-Age 的中继 Cookie', () {
      const raw =
          'zl_session=abc123==.sig_xyz; Max-Age=604800; Path=/zl/; HttpOnly; SameSite=Lax; Secure';
      final parsed = CookieParser.parseSingle(raw);
      expect(parsed, isNotNull);
      expect(parsed!.name, 'zl_session');
      expect(parsed.value, 'abc123==.sig_xyz');
      expect(parsed.path, '/zl/');
      expect(parsed.maxAge, 604800);
      expect(parsed.isHttpOnly, isTrue);
      expect(parsed.isSecure, isTrue);
      expect(parsed.sameSite, CookieSameSite.lax);
    });

    test('缺省 Path 时回退到节点子路径前缀', () {
      const raw = 'zl_session=token_only; HttpOnly';
      final parsed = CookieParser.parseSingle(raw, defaultPath: '/zl/');
      expect(parsed, isNotNull);
      expect(parsed!.path, '/zl/');
    });

    test('正确拆分逗号拼接的多条 Set-Cookie 且不误切 Expires 日期逗号', () {
      const combined =
          'zl_session=tok1; Expires=Wed, 23 Dec 2026 15:00:00 GMT; Path=/zl/; HttpOnly, '
          'zl_csrf=csrf2; Path=/zl/; SameSite=Strict';
      final cookies = CookieParser.parseHeaders(<String>[combined]);
      expect(cookies.length, 2);
      expect(cookies[0].name, 'zl_session');
      expect(cookies[0].value, 'tok1');
      expect(cookies[0].expires, isNotNull);
      expect(cookies[0].path, '/zl/');
      expect(cookies[0].isHttpOnly, isTrue);

      expect(cookies[1].name, 'zl_csrf');
      expect(cookies[1].value, 'csrf2');
      expect(cookies[1].sameSite, CookieSameSite.strict);
    });
  });

  group('NodeConfig 节点配置序列化与排序', () {
    test('单节点与节点列表 JSON 往返一致并按 order 排序', () {
      final t1 = DateTime.utc(2026, 12, 23, 10, 0, 0);
      final t2 = DateTime.utc(2026, 12, 23, 12, 30, 0);

      final relayNode = NodeConfig(
        id: 'n-relay',
        name: '公网中继',
        mode: NodeMode.relay,
        url: 'https://example.com/zl',
        nodeId: 'mac-mini-01',
        password: 's3cr3t!@#',
        order: 1,
        createdAt: t1,
        lastUsedAt: t2,
      );
      final directNode = NodeConfig(
        id: 'n-lan',
        name: '家里局域网',
        mode: NodeMode.direct,
        url: 'http://192.168.1.20:3721',
        order: 0,
        createdAt: t1,
      );

      final encoded = NodeConfig.encodeList(<NodeConfig>[relayNode, directNode]);
      final decoded = NodeConfig.decodeList(encoded);

      expect(decoded.length, 2);
      // order=0 的节点排在前面
      expect(decoded[0].id, 'n-lan');
      expect(decoded[0].mode, NodeMode.direct);
      expect(decoded[0].isDirect, isTrue);
      expect(decoded[0].entryUrl, 'http://192.168.1.20:3721/');

      expect(decoded[1].id, 'n-relay');
      expect(decoded[1].mode, NodeMode.relay);
      expect(decoded[1].isRelay, isTrue);
      expect(decoded[1].nodeId, 'mac-mini-01');
      expect(decoded[1].password, 's3cr3t!@#');
      expect(decoded[1].loginUrl, 'https://example.com/zl/api/auth/login');
      expect(decoded[1].cookiePathPrefix, '/zl/');
      expect(decoded[1].lastUsedAt, t2);
    });

    test('空字符串反序列化返回空列表', () {
      expect(NodeConfig.decodeList(''), isEmpty);
      expect(NodeConfig.decodeList('[]'), isEmpty);
    });
  });

  group('NotificationService Cookie 请求头拼接', () {
    test('正常拼接多个 Cookie 并忽略空键名', () {
      final header = NotificationService.buildCookieHeader(<String, String>{
        'zl_session': 'tok_abc123',
        '  ': 'ignored',
        'zl_csrf': 'xyz',
      });
      expect(header, 'zl_session=tok_abc123; zl_csrf=xyz');
    });
  });

  group('SwarmModels 与 SwarmApiClient 原生接口解析', () {
    test('正确解析 DashboardSnapshot、待批权限与提醒事件', () {
      final snap = DashboardSnapshot.fromJson(<String, dynamic>{
        'generated_at': '2026-12-25T10:00:00Z',
        'acp_alive': true,
        'acp_pid': 1234,
        'codex_alive': true,
        'counts': <String, dynamic>{'running': 1, 'waiting_approval': 1},
        'projects': <String>['swarmunity-app'],
        'items': <Map<String, dynamic>>[
          <String, dynamic>{
            'work_id': 'w-001',
            'source_type': 'codex',
            'title': '修复登录超时',
            'project': 'swarmunity-app',
            'state': 'waiting_approval',
            'needs_attention': true,
            'message_count': 6,
            'memory': <String, dynamic>{
              'user_stage': 'active',
              'recap_one_line': '等待批准运行命令',
            },
            'worker': <String, dynamic>{
              'session_id': 's-001',
              'status': 'waiting_permission',
              'pending_permission': <String, dynamic>{
                'perm_id': 'p-1',
                'tool_title': '执行单元测试',
                'options': <Map<String, dynamic>>[
                  <String, dynamic>{
                    'option_id': 'allow_once',
                    'name': '允许一次',
                    'kind': 'allow_once',
                  },
                  <String, dynamic>{
                    'option_id': 'reject_once',
                    'name': '拒绝',
                    'kind': 'reject_once',
                  },
                ],
              },
            },
          },
        ],
        'recent_alerts': <Map<String, dynamic>>[
          <String, dynamic>{
            'id': 'al-1',
            'work_id': 'w-001',
            'title': '修复登录超时',
            'state': 'waiting_approval',
            'reason': '等待你批准工具权限',
            'at': '2026-12-25T10:00:00Z',
          },
        ],
      });

      expect(snap.acpAlive, isTrue);
      expect(snap.items.length, 1);
      final item = snap.findItem('w-001')!;
      expect(item.engineLabel, 'Codex');
      expect(item.isWaitingApproval, isTrue);
      expect(item.worker?.pendingPermission?.permId, 'p-1');
      expect(item.worker?.pendingPermission?.options.length, 2);
      expect(item.worker?.pendingPermission?.options[1].isReject, isTrue);
      expect(snap.recentAlerts.first.workId, 'w-001');
    });

    test('正确解析常驻助理消息（content 与 attachments 兼容）', () {
      final st = AssistantState.fromJson(<String, dynamic>{
        'running': true,
        'effective_engine': 'agy',
        'status_detail': '正在整理日报',
        'messages': <Map<String, dynamic>>[
          <String, dynamic>{
            'id': 'u-1',
            'role': 'user',
            'content': '帮我看下这张截图',
            'attachments': <Map<String, dynamic>>[
              <String, dynamic>{
                'url': '/api/uploads/a.png',
                'name': 'a.png',
                'kind': 'image',
                'mime_type': 'image/png',
              },
            ],
          },
        ],
      });

      expect(st.running, isTrue);
      expect(st.messages.length, 1);
      expect(st.messages.first.text, '帮我看下这张截图');
      expect(st.messages.first.files.length, 1);
      expect(st.messages.first.files.first.isImage, isTrue);
    });

    test('SwarmApiClient 子路径 URL 拼接正确', () {
      final node = NodeConfig(
        id: 'n1',
        name: '公网中继',
        mode: NodeMode.relay,
        url: 'https://example.com/zl/',
        nodeId: 'home',
        password: 'pw',
        createdAt: DateTime.utc(2026, 12, 25),
      );
      final api = SwarmApiClient(
        node: node,
        authService: RelayAuthService(),
      );
      expect(
        api.resolveUrl('/api/uploads/shot.png'),
        'https://example.com/zl/api/uploads/shot.png',
      );
      expect(
        api.resolveUrl('https://cdn.example.com/x.png'),
        'https://cdn.example.com/x.png',
      );
    });

    test('正确解析 UsageOverview、A2AStateOverview 与 DiscoveredSessionItem', () {
      final usage = UsageOverview.fromJson(<String, dynamic>{
        'fetched_local': '19:30',
        'summary': <String, dynamic>{
          'gemini_5h_pct': 82,
          'claude_5h_pct': 15,
          'codex_balance': 12.5,
          'codex_today_cost': 1.25,
          'low_alert': true,
          'low_reason': 'Claude 5h 仅剩 15%',
        },
      });
      expect(usage.hasAnyMetric, isTrue);
      expect(usage.gemini5hPct, 82);
      expect(usage.codexBalance, 12.5);
      expect(usage.lowAlert, isTrue);

      final a2a = A2AStateOverview.fromJson(<String, dynamic>{
        'configured': true,
        'self_node': 'home-mac',
        'unread_count': 2,
        'threads': <Map<String, dynamic>>[
          <String, dynamic>{
            'thread_id': 't-1',
            'peer_address': 'office-pc',
            'peer_alias': '公司主机',
            'unread_count': 2,
            'last_preview': '请确认打包状态',
            'messages': <Map<String, dynamic>>[
              <String, dynamic>{
                'id': 'm-1',
                'direction': 'in',
                'display_summary': '请确认打包状态',
                'body': 'v1.0.3 打好了吗？',
              },
            ],
          },
        ],
      });
      expect(a2a.configured, isTrue);
      expect(a2a.unreadCount, 2);
      expect(a2a.threads.first.displayPeerName, '公司主机');
      expect(a2a.threads.first.messages.first.isOutbound, isFalse);

      final disc = DiscoveredSessionItem.fromJson(<String, dynamic>{
        'session_id': 'sid-9',
        'engine': 'opencode',
        'title': '后端重构',
        'project': 'api',
        'already_managed': false,
      });
      expect(disc.engineLabel, 'OpenCode');
      expect(disc.alreadyManaged, isFalse);
    });
  });

  group('MobileTheme 主题切换、TokenReceipt 解析与 OTA 版本判定', () {
    test('AppThemeMode 存储值解析与默认 Apple 浅色切换生效', () {
      expect(AppThemeMode.fromStorage(null), AppThemeMode.appleLight);
      expect(AppThemeMode.fromStorage('obsidian_dark'), AppThemeMode.obsidianDark);
      expect(AppThemeMode.fromStorage('paper_light'), AppThemeMode.paperLight);

      MobileTheme.applyMode(AppThemeMode.obsidianDark);
      expect(MobileTheme.isDark, isTrue);
      expect(MobileTheme.bg, AppPalette.obsidianDark.bg);

      MobileTheme.applyMode(AppThemeMode.paperLight);
      expect(MobileTheme.isDark, isFalse);
      expect(MobileTheme.bg, AppPalette.paperLight.bg);

      MobileTheme.applyMode(AppThemeMode.appleLight);
      expect(MobileTheme.isDark, isFalse);
      expect(MobileTheme.bg, AppPalette.appleLight.bg);
    });

    test('DetailedQuotaOverview 与 TokenReceiptData 完整解析四引擎字段', () {
      final quota = DetailedQuotaOverview.fromJson(
        <String, dynamic>{
          'fetched_local': '2026-12-25 20:12',
          'agy': <String, dynamic>{
            'ok': true,
            'groups': <Map<String, dynamic>>[
              <String, dynamic>{
                'name': 'Gemini Models',
                'short_name': 'Gemini',
                'buckets': <Map<String, dynamic>>[
                  <String, dynamic>{
                    'id': 'gemini-5h',
                    'label': '5 小时',
                    'window': '5h',
                    'remaining_pct': 82.7,
                    'reset_in': '3小时40分后',
                  },
                ],
              },
            ],
          },
          'codex': <String, dynamic>{
            'ok': true,
            'mode': 'local_sessions',
            'provider': 'magpie',
            'window_days': 14,
            'sessions_count': 10,
            'total': <String, dynamic>{
              'requests': 701,
              'total_tokens': 79745958,
              'cache_hit_pct': 94.7,
              'estimated_cost': 32.52,
            },
          },
          'kiro': <String, dynamic>{
            'available': true,
            'quota_ok': true,
            'plan_name': 'KIRO PRO',
            'credits_remaining': 286.06,
            'credits_limit': 289.0,
            'breakdowns': <Map<String, dynamic>>[
              <String, dynamic>{
                'display_name': 'Credits',
                'used': 2.94,
                'limit': 289.0,
                'remaining': 286.06,
                'remaining_pct': 99.0,
              },
            ],
          },
          'summary': <String, dynamic>{
            'gemini_5h_pct': 83,
            'claude_5h_pct': 100,
          },
        },
        fromPlugin: true,
      );

      expect(quota.fromPlugin, isTrue);
      expect(quota.agy.ok, isTrue);
      expect(quota.agy.groups.first.buckets.first.remainingPct, closeTo(82.7, 0.01));
      expect(quota.codex.isLocalFallback, isTrue);
      expect(quota.codex.total.totalTokens, 79745958);
      expect(quota.kiro.available, isTrue);
      expect(quota.kiro.breakdowns.first.remaining, closeTo(286.06, 0.01));

      final receipt = TokenReceiptData.fromJson(<String, dynamic>{
        'node': 'demo-node',
        'date_label': '2026-12-25',
        'range': 'today',
        'range_label': '今日',
        'receipt_no': '#SW-261225-100',
        'barcode_text': 'SW-20261225-DEMO',
        'total_tokens': 605566021,
        'cache_hit_rate': 94.5,
        'estimated_api_value_usd': 252.29,
        'cache_saved_usd': 535.32,
        'kiro_credits': 2.7865,
        'fun_comparison': '约合 56.1 杯美式',
        'ascii_receipt': 'SWARMUNITY RECEIPT',
        'models': <Map<String, dynamic>>[
          <String, dynamic>{
            'engine': 'agy',
            'model': 'gemini-4-neon-high',
            'label': 'Gemini Neon (High)',
            'total_tokens': 378610471,
            'turns_count': 1356,
            'estimated_api_value_usd': 155.32,
          },
        ],
      });
      expect(receipt.receiptNo, '#SW-261225-100');
      expect(receipt.models.length, 1);
      expect(receipt.models.first.displayName, 'Gemini Neon (High)');
      expect(MobileTheme.formatTokens(receipt.totalTokens), '605.6M');
    });

    test('OTA 清单相对路径解析与版本号升级对比', () {
      final rel = OtaReleaseInfo.fromJson(
        <String, dynamic>{
          'version': '1.2.1',
          'build': 8,
          'apk_url': 'swarmunity-v1.2.1.apk',
          'sha256': 'AABBCC',
          'release_notes': '测试更新',
        },
        manifestUrl: 'https://ota.example.com/app/latest.json',
      );
      expect(rel.apkUrl, 'https://ota.example.com/app/swarmunity-v1.2.1.apk');
      expect(rel.sha256, 'aabbcc');

      const cur = AppVersionInfo(versionName: '1.2.0', versionCode: 7);
      expect(OtaUpdateService.isNewerVersion(cur, rel), isTrue);

      final same = OtaReleaseInfo.fromJson(
        <String, dynamic>{
          'version': '1.2.0',
          'build': 7,
          'apk_url': 'https://cdn.example.com/app.apk',
        },
        manifestUrl: 'https://ota.example.com/app/latest.json',
      );
      expect(OtaUpdateService.isNewerVersion(cur, same), isFalse);
      expect(OtaUpdateService.compareSemver('1.10.0', '1.2.9'), greaterThan(0));
    });

    test('FileViewerPage 精准区分本地文件链接与外部网页链接，并解析行号范围', () {
      final api = SwarmApiClient(
        node: NodeConfig(
          id: 'n1',
          name: '中继',
          mode: NodeMode.relay,
          url: 'https://relay.example.com/zl',
          nodeId: 'mac',
          password: 'pw',
          createdAt: DateTime.utc(2026, 12, 25),
        ),
        authService: RelayAuthService(),
      );

      // 本地文件 / 节点媒体链接 -> App 内直接打开
      expect(
        FileViewerPage.shouldOpenInApp(
          'file:///Volumes/hiksemi512/swarmunity-app/README.md',
          api,
        ),
        isTrue,
      );
      expect(
        FileViewerPage.shouldOpenInApp('/Users/demo/project/main.dart#L10-L25', api),
        isTrue,
      );
      expect(
        FileViewerPage.shouldOpenInApp('C:\\work\\app.py', api),
        isTrue,
      );
      expect(
        FileViewerPage.shouldOpenInApp('lib/main.dart', api),
        isTrue,
      );
      expect(
        FileViewerPage.shouldOpenInApp(
          'https://relay.example.com/zl/api/media/raw?path=%2Ftmp%2Fa.md',
          api,
        ),
        isTrue,
      );

      // 外部普通网页链接 -> 外部浏览器
      expect(
        FileViewerPage.shouldOpenInApp('https://github.com/swfly/Swarmunity', api),
        isFalse,
      );
      expect(
        FileViewerPage.shouldOpenInApp('https://app.notion.com/p/1234', api),
        isFalse,
      );

      // 行号与路径清洗
      final r1 = FileViewerPage.parseLineRange('file:///tmp/a.dart#L12-L30');
      expect(r1.startLine, 12);
      expect(r1.endLine, 30);
      expect(r1.contains(20), isTrue);
      expect(r1.contains(31), isFalse);
      expect(
        FileViewerPage.normalizeInspectPath('file:///tmp/a.dart#L12-L30'),
        'file:///tmp/a.dart',
      );
      expect(
        FileViewerPage.normalizeInspectPath(
          'https://relay.example.com/zl/api/media/raw?path=%2Ftmp%2Fa.md',
        ),
        '/tmp/a.md',
      );
      expect(
        FileViewerPage.normalizeInspectPath(
          './lib/main.dart#L10-L20',
          baseDir: '/Volumes/hiksemi512/swarmunity-app/',
        ),
        '/Volumes/hiksemi512/swarmunity-app/lib/main.dart',
      );
      expect(
        FileViewerPage.resolveTargetWithBaseDir(
          'src\\app.py',
          'C:\\work\\demo\\',
        ),
        'C:\\work\\demo\\src\\app.py',
      );
    });

    test('StyleMirrorState 与升级后的 SessionPrediction 完整解析', () {
      final st = StyleMirrorState.fromJson(<String, dynamic>{
        'learning': false,
        'learn_status': '已更新 v53',
        'config': <String, dynamic>{
          'auto_predict': true,
          'auto_learn': true,
          'learn_interval_hours': 24,
          'predict_model': 'gemini-4-neon-high',
        },
        'metrics': <String, dynamic>{
          'total_feedback': 382,
          'adoption_rate': 38.0,
          'recent_adoption_rate': 40.0,
          'total_reviews': 53,
          'session_digests_count': 35,
        },
        'profile': <String, dynamic>{
          'version': 53,
          'identity_summary': '务实高杠杆决策者',
          'identity_summary_locked': true,
          'long_term_chronicle': '长期演进记录',
          'rules': <Map<String, dynamic>>[
            <String, dynamic>{
              'id': 'r-1',
              'category': '沟通风格',
              'trigger': '方案确认后',
              'pattern': '极简口令直接开工',
              'confidence': 0.88,
              'evidence_count': 26,
              'locked': true,
            },
          ],
          'milestone_reviews': <Map<String, dynamic>>[
            <String, dynamic>{
              'id': 'ms-1',
              'local': '2026-12-25 11:02',
              'title': '阶段里程碑',
              'sessions_covered': 124,
              'feedback_covered': 321,
              'adoption_rate': 38.3,
              'core_insights': <String>['先实证后拍板'],
              'anti_patterns': <String>['避免无审批抢跑'],
            },
          ],
        },
      });
      expect(st.profile.version, 53);
      expect(st.profile.identitySummaryLocked, isTrue);
      expect(st.profile.rules.first.confidence, closeTo(0.88, 0.01));
      expect(st.profile.milestoneReviews.first.coreInsights.length, 1);
      expect(st.metrics.adoptionRate, closeTo(38.0, 0.01));

      final pred = SessionPrediction.fromJson(<String, dynamic>{
        'status': 'ready',
        'decision': 'reply',
        'based_on_notes': true,
        'turn_key': '10:abc',
        'suggestions': <Map<String, dynamic>>[
          <String, dynamic>{
            'text': '直接按方案 1 开干',
            'reason': '边界清晰无需再等',
            'confidence': 0.85,
          },
          <String, dynamic>{
            'text': '先给我看测试结果',
            'reason': '先核实数据',
            'confidence': 0.72,
          },
        ],
      });
      expect(pred.isReplyReady, isTrue);
      expect(pred.basedOnNotes, isTrue);
      expect(pred.options.length, 2);
      expect(pred.options.first.confidencePct, 85);
      expect(pred.options.first.reason, '边界清晰无需再等');
    });

    test('BrandInfo 完整解析网页 /api/brand 并带版本号缓存破坏与兜底', () {
      final b = BrandInfo.fromJson(<String, dynamic>{
        'name': '清禾',
        'assistant_name': '清禾',
        'short_tab': '清禾',
        'rail_tag': '🌿 清禾',
        'avatar_url': 'api/brand/assets/avatar-pack-1797820495583.jpg',
        'portrait_url': 'api/brand/assets/portrait-1797820957277.png',
        'version': 7,
      });
      expect(b.name, '清禾');
      expect(b.assistantName, '清禾');
      expect(b.shortTab, '清禾');
      expect(
        b.avatarUrlWithVersion,
        'api/brand/assets/avatar-pack-1797820495583.jpg?v=7',
      );

      final roundTrip = BrandInfo.fromJson(b.toJson());
      expect(roundTrip.assistantName, '清禾');
      expect(roundTrip.shortTab, '清禾');
      expect(roundTrip.version, 7);

      final fallback = BrandInfo.fromJson(<String, dynamic>{'name': '清禾'});
      expect(fallback.assistantName, '清禾');
      expect(fallback.shortTab, '清禾');
    });
  });
}
