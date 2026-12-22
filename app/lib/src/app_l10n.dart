import 'dart:ui';

enum AppLocaleMode {
  system,
  zh,
  en;

  String get storageKey {
    switch (this) {
      case AppLocaleMode.system:
        return 'system';
      case AppLocaleMode.zh:
        return 'zh';
      case AppLocaleMode.en:
        return 'en';
    }
  }

  static AppLocaleMode fromStorage(String? raw) {
    switch (raw) {
      case 'zh':
        return AppLocaleMode.zh;
      case 'en':
        return AppLocaleMode.en;
      default:
        return AppLocaleMode.system;
    }
  }
}

class AppL10n {
  final AppLocaleMode mode;
  final bool isZh;

  const AppL10n._({required this.mode, required this.isZh});

  factory AppL10n.resolve(AppLocaleMode mode, Locale systemLocale) {
    final zh = switch (mode) {
      AppLocaleMode.zh => true,
      AppLocaleMode.en => false,
      AppLocaleMode.system => systemLocale.languageCode.toLowerCase().startsWith('zh'),
    };
    return AppL10n._(mode: mode, isZh: zh);
  }

  String t(String zh, String en) => isZh ? zh : en;

  String get appName => isZh ? '语兜' : 'Agent-Pocket';
  String get appNameBilingual => isZh ? '语兜 · Agent-Pocket' : 'Agent-Pocket · 语兜';

  String get modeShortLabel {
    switch (mode) {
      case AppLocaleMode.system:
        return isZh ? '自动' : 'Auto';
      case AppLocaleMode.zh:
        return '中文';
      case AppLocaleMode.en:
        return 'EN';
    }
  }

  String modeDisplayName(AppLocaleMode m) {
    switch (m) {
      case AppLocaleMode.system:
        return t('跟随系统', 'System');
      case AppLocaleMode.zh:
        return '简体中文';
      case AppLocaleMode.en:
        return 'English';
    }
  }
}
