part of '../../main.dart';

/// 1. 布局槽位枚举：所有消息时间线项只服从 3 种固定骨架。
enum MessageSlot { centerPill, outgoingRight, incomingLeft }

/// 2. 左侧工具头像的运行态/待处理视觉状态（仅 incomingLeft 生效）。
class MessageAvatarVisual {
  final ToolStatusKind status;
  final Color? ringColor;

  const MessageAvatarVisual({
    this.status = ToolStatusKind.none,
    this.ringColor,
  });

  bool get showStatusDot => status != ToolStatusKind.none;

  static const none = MessageAvatarVisual();
}

/// 3. 窄回调契约：隔离消息渲染器与 PocketController，支持纯 Widget 独立测试。
abstract interface class MessageActionCallbacks {
  void onLongPressMessage(BuildContext context, ChatEntry entry);
  void onCancelSend(ChatEntry entry);
  void onResend(ChatEntry entry);
  void onRunCommand(String command);
  void onOpenQuickCommit(BuildContext context);
  Future<void> onReplyQuestion(
    ChatEntry entry,
    String answer, {
    List<String>? selectedOptions,
  });
  void onSubmitApproval(ChatEntry entry, String decision);
  void onOpenApprovalSheet(BuildContext context, ChatEntry entry);
  void onOpenLink(BuildContext context, String href, String title);
}

/// 4. 不可变渲染上下文。
class MessageRenderContext {
  final ChatEntry entry;
  final String toolId;
  final PocketPalette palette;
  final AppL10n l10n;
  final double maxContentWidth;
  final MessageActionCallbacks actions;

  const MessageRenderContext({
    required this.entry,
    required this.toolId,
    required this.palette,
    required this.l10n,
    required this.maxContentWidth,
    required this.actions,
  });
}

/// 5. 消息渲染策略接口（核心扩展点）。
/// 新增任意消息类型只需实现此接口并注册到 MessageRendererRegistry。
abstract interface class IMessageRenderer {
  /// 匹配规则（支持按 kind 或 recalled 等高优先级状态匹配）。
  bool supports(ChatEntry entry);

  /// 声明布局槽位（外壳据此决定居中 / 右对齐 / 左对齐头像骨架）。
  MessageSlot get slot;

  /// 是否允许长按呼出通用消息操作菜单（复制 / 编辑 / 撤回 / 删除）。
  bool get supportsLongPressActions => true;

  /// incomingLeft 槽位中是否撑满剩余宽度（富卡片 true，普通气泡 false）。
  bool get expandToFullWidth => false;

  /// 底部行间距。
  double get bottomSpacing => 10;

  /// 决定左侧工具头像的运行态/待处理警示环。
  MessageAvatarVisual resolveAvatarVisual(ChatEntry entry, PocketPalette palette) =>
      MessageAvatarVisual.none;

  /// 渲染该类型消息的内部内容 Widget。
  Widget buildContent(BuildContext context, MessageRenderContext ctx);
}

/// 6. 渲染器策略注册表（按顺序匹配，带 Fallback 兜底）。
class MessageRendererRegistry {
  final List<IMessageRenderer> _renderers;
  final IMessageRenderer _fallback;

  const MessageRendererRegistry(
    this._renderers, {
    required IMessageRenderer fallback,
  }) : _fallback = fallback;

  IMessageRenderer resolve(ChatEntry entry) {
    for (final r in _renderers) {
      if (r.supports(entry)) return r;
    }
    return _fallback;
  }
}
