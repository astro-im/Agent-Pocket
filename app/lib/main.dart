import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:image_picker/image_picker.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:path_provider/path_provider.dart';
import 'package:qr/qr.dart';

import 'domain/session_share_formatter.dart';
import 'infrastructure/share/session_share_exporter.dart';
import 'src/app_l10n.dart';
import 'src/app_updater.dart';
import 'src/offline_asr.dart';
import 'src/pocket_controller.dart';


part 'presentation/theme/pocket_palette.dart';
part 'presentation/widgets/tool_branding.dart';
part 'presentation/pages/auth_page.dart';
part 'presentation/pages/connect_page.dart';
part 'presentation/pages/home_shell.dart';
part 'presentation/pages/home_shell_sheets.dart';
part 'presentation/widgets/project_drawer.dart';
part 'presentation/widgets/model_picker_sheet.dart';
part 'presentation/widgets/session_config_picker.dart';
part 'presentation/widgets/session_config_sheet.dart';
part 'presentation/widgets/remote_file_viewer.dart';
part 'presentation/widgets/workspace_pickers.dart';
part 'presentation/pages/sessions_tab.dart';
part 'presentation/widgets/session_card.dart';
part 'presentation/pages/session_detail_page.dart';
part 'presentation/pages/session_detail_header.dart';
part 'presentation/pages/session_detail_voice.dart';
part 'presentation/pages/session_detail_messages.dart';
part 'presentation/widgets/composer_media_widgets.dart';
part 'presentation/widgets/session_info_sheet.dart';
part 'presentation/widgets/session_share_card.dart';
part 'presentation/widgets/session_share_sheet.dart';
part 'presentation/messages/message_renderer_contract.dart';
part 'presentation/messages/message_row_shell.dart';
part 'presentation/messages/basic_message_renderers.dart';
part 'presentation/messages/media_message_renderer.dart';
part 'presentation/messages/artifact_message_renderer.dart';
part 'presentation/messages/card_message_renderers.dart';
part 'presentation/pages/settings_tab.dart';
part 'presentation/pages/about_page.dart';
part 'presentation/widgets/settings_tools_section.dart';
part 'presentation/widgets/settings_dialogs.dart';
part 'presentation/widgets/qr_scanner_sheet.dart';
part 'presentation/widgets/add_machine_dialog.dart';
part 'presentation/widgets/connection_status_banner.dart';
part 'presentation/widgets/tool_setup_widgets.dart';
part 'presentation/widgets/voice_hold_overlay.dart';
part 'presentation/widgets/question_approval_sheets.dart';
part 'presentation/widgets/approval_decision_sheet.dart';
part 'presentation/widgets/question_wizard_card.dart';
part 'presentation/widgets/app_update_widgets.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const AgentPocketApp());
}

const String _kInstallCliUnix =
    'curl -fsSL https://agent-pocket-9h6wm4-public-bj.oss-cn-beijing.aliyuncs.com/releases/install.sh | bash -s -- --up';
const String _kInstallCliWindows =
    'irm https://agent-pocket-9h6wm4-public-bj.oss-cn-beijing.aliyuncs.com/releases/install.ps1 | iex';
const String _kInstallAgentPrompt =
    '请直接执行一条命令帮我安装或更新 Agent-Pocket 桌面连接器（不要 git clone，只执行对应当前系统的一条命令；若是历史旧版本会自动覆盖升级二进制与插件并重启常驻服务，同时保留已有绑定）：\n'
    '• macOS / Linux: curl -fsSL https://agent-pocket-9h6wm4-public-bj.oss-cn-beijing.aliyuncs.com/releases/install.sh | bash -s -- --up\n'
    '• Windows PowerShell: irm https://agent-pocket-9h6wm4-public-bj.oss-cn-beijing.aliyuncs.com/releases/install.ps1 | iex\n'
    '（海外备用源: https://github.com/astro-im/Agent-Pocket/releases/latest/download/install.sh 或 install.ps1）\n'
    '执行后若为首次配对：\n'
    '1. 请务必把终端输出的二维码原样放进等宽代码块（```）中完整展示给我扫码，不要省略、压缩或改写字符；如果当前界面支持展示图片，也可直接展示或打开 ~/.agent-pocket/pairing_qr.svg。\n'
    '2. 同时单独一行给出配对码（形如 XXXXXXXX-YYYYYY）方便我手动复制。\n'
    '若为升级请告知新版本已重启生效；若提示本机已绑定其他账号，请先告诉我原账号 ID 并询问我是否换绑，不要自动解绑。';


class AgentPocketApp extends StatefulWidget {
  @visibleForTesting
  final PocketController? controllerOverride;

  const AgentPocketApp({super.key, @visibleForTesting this.controllerOverride});

  @override
  State<AgentPocketApp> createState() => _AgentPocketAppState();
}

class _AgentPocketAppState extends State<AgentPocketApp> with WidgetsBindingObserver {
  late final PocketController _ctrl =
      widget.controllerOverride ?? PocketController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.controllerOverride == null) {
      _ctrl.bootstrap();
    }
  }

  @override
  void didChangePlatformBrightness() {
    _ctrl.notifyPlatformBrightnessChanged();
  }

  @override
  void didChangeLocales(List<Locale>? locales) {
    _ctrl.notifyPlatformLocaleChanged();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _ctrl.onAppResumed();
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _ctrl.onAppBackgrounded(markSuspended: true);
    } else if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.detached) {
      _ctrl.onAppBackgrounded(markSuspended: false);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (widget.controllerOverride == null) {
      _ctrl.dispose();
    }
    super.dispose();
  }

  ThemeData _buildTheme(_PocketPalette p) {
    return ThemeData(
      brightness: p.isDark ? Brightness.dark : Brightness.light,
      scaffoldBackgroundColor: p.bg,
      colorScheme: (p.isDark ? const ColorScheme.dark() : const ColorScheme.light()).copyWith(
        primary: p.accent,
        surface: p.surface,
        onSurface: p.text,
        error: p.danger,
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: p.bg,
        foregroundColor: p.text,
        elevation: 0,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
        systemOverlayStyle: p.isDark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
      ),
      dividerColor: p.border,
      useMaterial3: true,
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _ctrl,
      builder: (context, _) {
        final p = _PocketPalette.of(_ctrl.isDarkMode);
        final l = _ctrl.l10n;
        final overlayStyle = (p.isDark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark).copyWith(
          statusBarColor: Colors.transparent,
          systemNavigationBarColor: p.bg,
          systemNavigationBarIconBrightness: p.isDark ? Brightness.light : Brightness.dark,
        );
        Widget home;
        if (_ctrl.initializing) {
          home = Scaffold(
            backgroundColor: p.bg,
            body: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _BrandLogoMark(size: 72, p: p, glow: true),
                  const SizedBox(height: 10),
                  Text(
                    l.appName,
                    style: TextStyle(
                      fontSize: 19,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.3,
                      color: p.text,
                    ),
                  ),
                  const SizedBox(height: 16),
                  SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2, color: p.accent),
                  ),
                ],
              ),
            ),
          );
        } else if (!_ctrl.isSignedIn) {
          home = _AuthPage(ctrl: _ctrl, p: p);
        } else if (!_ctrl.isPaired) {
          home = _ConnectPage(ctrl: _ctrl, p: p);
        } else {
          home = _HomeShell(ctrl: _ctrl, p: p);
        }
        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: overlayStyle,
          child: MaterialApp(
            title: l.appName,
            debugShowCheckedModeBanner: false,
            locale: _ctrl.materialLocale,
            supportedLocales: const [
              Locale('en', 'US'),
              Locale('zh', 'CN'),
              Locale('zh', 'TW'),
              Locale('zh', 'HK'),
            ],
            localizationsDelegates: const [
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            theme: _buildTheme(p),
            home: home,
          ),
        );
      },
    );
  }
}

/* ------------------------------------------------------------------ *
 * AUTH: Sign In / Register (Shared Astro IM Account for Multi-Device)
 * ------------------------------------------------------------------ */

