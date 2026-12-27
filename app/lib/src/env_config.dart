/// 集中管理 Astro IM 中继环境配置。
///
/// 通过 `--dart-define-from-file=env.json` 或 `--dart-define=IM_APP_ID=...` 注入，
/// 真实密钥保存在本地 `.env` / `app/env.json`（均已加入 `.gitignore`）。
class EnvConfig {
  EnvConfig._();

  static const String imAppId = String.fromEnvironment(
    'IM_APP_ID',
    defaultValue: '',
  );

  static const String imClientSecret = String.fromEnvironment(
    'IM_CLIENT_SECRET',
    defaultValue: '',
  );

  static const String imNavUrl = String.fromEnvironment(
    'IM_NAV_URL',
    defaultValue: 'https://web.astro.codepixel.top,https://nav.astro-talk.org',
  );

  static bool get hasCredentials =>
      imAppId.isNotEmpty && imClientSecret.isNotEmpty;
}
