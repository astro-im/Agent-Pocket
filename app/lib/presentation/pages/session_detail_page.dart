part of '../../main.dart';

const String _kSessionDetailRouteName = '/session_detail';

void _openSessionDetailRoute(BuildContext context, PocketController ctrl) {
  final nav = Navigator.of(context);
  var foundDetail = false;
  nav.popUntil((route) {
    if (route.settings.name == _kSessionDetailRouteName) {
      foundDetail = true;
      return true;
    }
    return route.isFirst;
  });
  if (!foundDetail) {
    nav.push(
      MaterialPageRoute(
        settings: const RouteSettings(name: _kSessionDetailRouteName),
        builder: (_) => _SessionDetailPage(ctrl: ctrl),
      ),
    );
  }
}

class _SessionDetailPage extends StatelessWidget {
  final PocketController ctrl;
  const _SessionDetailPage({required this.ctrl});

  @override
  Widget build(BuildContext context) {
    return _SessionDetailBody(ctrl: ctrl, embedded: false);
  }
}

enum _VoiceHoldZone { send, cancel, edit }

class _SessionDetailBody extends StatefulWidget {
  final PocketController ctrl;
  final bool embedded;
  const _SessionDetailBody({required this.ctrl, required this.embedded});

  @override
  State<_SessionDetailBody> createState() => _SessionDetailBodyState();
}

class _SessionDetailBodyState extends State<_SessionDetailBody>
    with WidgetsBindingObserver {
  static const double _kNearBottomThreshold = 120.0;
  final _inputCtrl = TextEditingController();
  final _inputFocusNode = FocusNode();
  final _scrollCtrl = ScrollController();
  final OfflineAsrEngine _asr = OfflineAsrEngine.instance;
  ui.FlutterView? _flutterView;
  double _lastBottomInset = 0;
  double _lastListViewportHeight = 0;
  bool _wasNearBottom = true;
  bool _keepBottomOnKeyboard = false;
  bool _keyboardScrollScheduled = false;
  bool _userDraggingList = false;
  bool _commandMode = false;
  bool _voiceBarMode = false;
  bool _voicePointerActive = false;
  bool _voiceListening = false;
  bool _voiceFinalizing = false;
  _VoiceHoldZone _voiceZone = _VoiceHoldZone.send;
  bool _speechUnavailable = false;
  String? _speechErrorMsg;
  String _voiceTranscript = '';
  double _voiceLevel = 0;
  Offset? _voiceDownPos;
  String _lastSessionId = '';
  int _lastMsgCount = 0;
  int _lastTailLen = 0;
  bool _restoringDraft = false;
  final Map<String, List<OutgoingAttachment>> _draftAttachmentsBySession = {};

  List<OutgoingAttachment> _attachmentsFor(String sid) =>
      sid.isEmpty ? const [] : (_draftAttachmentsBySession[sid] ?? const []);

  bool get _hasDraftAttachments {
    final sid = _lastSessionId.isNotEmpty
        ? _lastSessionId
        : (widget.ctrl.activeSession?.localId ?? '');
    return _attachmentsFor(sid).isNotEmpty;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.ctrl.isViewingDetail = true;
    final initial = widget.ctrl.activeSession;
    if (initial != null) {
      _lastSessionId = initial.localId;
      _restoreDraftFor(initial);
    }
    _inputCtrl.addListener(_onInputChanged);
    _inputFocusNode.addListener(_onInputFocusChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _flutterView = View.maybeOf(context);
  }

  @override
  void didChangeMetrics() {
    super.didChangeMetrics();
    final view = _flutterView;
    if (!mounted || view == null || view.devicePixelRatio <= 0) return;
    _handleBottomInsetChange(view.viewInsets.bottom / view.devicePixelRatio);
  }

  void _onInputFocusChanged() {
    if (_inputFocusNode.hasFocus) {
      _userDraggingList = false;
      _keepBottomOnKeyboard = true;
      if (_lastBottomInset > 0 || _wasNearBottom) _scheduleKeyboardScrollToBottom();
    } else {
      _keepBottomOnKeyboard = false;
    }
    if (mounted) setState(() {});
  }

  bool _isNearBottom() {
    if (!_scrollCtrl.hasClients) return true;
    final pos = _scrollCtrl.position;
    return !pos.hasContentDimensions ||
        pos.maxScrollExtent <= 0 ||
        (pos.maxScrollExtent - pos.pixels) <= _kNearBottomThreshold;
  }

  double _currentBottomInset(BuildContext context) {
    final mqInset = MediaQuery.viewInsetsOf(context).bottom;
    if (mqInset > 0) return mqInset;
    final view = _flutterView ?? View.maybeOf(context);
    return (view == null || view.devicePixelRatio <= 0)
        ? 0
        : view.viewInsets.bottom / view.devicePixelRatio;
  }

  void _handleBottomInsetChange(double newInset) {
    final prevInset = _lastBottomInset;
    if ((newInset - prevInset).abs() < 0.5) return;
    _lastBottomInset = newInset;
    if (newInset > prevInset) {
      if (!_userDraggingList &&
          (_wasNearBottom || _keepBottomOnKeyboard || _isNearBottom())) {
        _scheduleKeyboardScrollToBottom();
      }
    } else if (newInset <= 0.5) {
      _keepBottomOnKeyboard = false;
    }
  }

  void _scheduleKeyboardScrollToBottom({int remainingPasses = 1}) {
    if (_keyboardScrollScheduled || _userDraggingList) return;
    _keyboardScrollScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _keyboardScrollScheduled = false;
      if (!mounted || !_scrollCtrl.hasClients || _userDraggingList) return;
      if (!_wasNearBottom && !_keepBottomOnKeyboard) return;
      final pos = _scrollCtrl.position;
      if (!pos.hasContentDimensions || pos.maxScrollExtent <= 0) return;
      final gap = pos.maxScrollExtent - pos.pixels;
      if (gap > 1.0) {
        _scrollCtrl.jumpTo(pos.maxScrollExtent);
        _wasNearBottom = true;
        if (remainingPasses > 0 && gap > _kNearBottomThreshold) {
          _scheduleKeyboardScrollToBottom(remainingPasses: remainingPasses - 1);
        }
      } else {
        _wasNearBottom = true;
      }
    });
  }

  bool _onScrollNotification(ScrollNotification n) {
    if (n.depth != 0) return false;
    if (n is ScrollStartNotification && n.dragDetails != null) {
      _userDraggingList = true;
      _keepBottomOnKeyboard = false;
    } else if (n is UserScrollNotification) {
      if (n.direction != ScrollDirection.idle) {
        _keepBottomOnKeyboard = false;
        _wasNearBottom = n.direction == ScrollDirection.forward
            ? false
            : _isNearBottom();
      }
    } else if (n is ScrollUpdateNotification && n.dragDetails != null) {
      _userDraggingList = true;
      _keepBottomOnKeyboard = false;
      _wasNearBottom = (n.scrollDelta ?? 0) < 0 ? false : _isNearBottom();
    } else if (n is ScrollEndNotification) {
      _userDraggingList = false;
      _wasNearBottom = _isNearBottom();
    }
    return false;
  }

  bool _onScrollMetricsNotification(ScrollMetricsNotification n) {
    if (n.depth != 0) return false;
    final nextViewport = n.metrics.viewportDimension;
    final prevViewport = _lastListViewportHeight;
    _lastListViewportHeight = nextViewport;
    if (!_userDraggingList && prevViewport > 0 && nextViewport < prevViewport - 0.5) {
      final prevDist =
          (n.metrics.maxScrollExtent - n.metrics.pixels) - (prevViewport - nextViewport);
      if (_wasNearBottom || _keepBottomOnKeyboard || prevDist <= _kNearBottomThreshold) {
        if (prevDist <= _kNearBottomThreshold) _wasNearBottom = true;
        _scheduleKeyboardScrollToBottom();
      }
    }
    return false;
  }

  void _restoreDraftFor(PocketSession session) {
    _restoringDraft = true;
    try {
      final draft = session.draftText;
      if (_inputCtrl.text != draft) {
        _inputCtrl.value = TextEditingValue(
          text: draft,
          selection: TextSelection.collapsed(offset: draft.length),
        );
      }
    } finally {
      _restoringDraft = false;
    }
  }

  void _onInputChanged() {
    if (_restoringDraft) return;
    final sid = _lastSessionId.isNotEmpty
        ? _lastSessionId
        : (widget.ctrl.activeSession?.localId ?? '');
    if (sid.isNotEmpty) {
      widget.ctrl.updateSessionDraft(sid, _inputCtrl.text);
    }
    if (mounted) setState(() {});
  }

  void _rebuild(VoidCallback fn) => setState(fn);

  @override
  void deactivate() {
    _inputFocusNode.unfocus();
    super.deactivate();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (_voiceListening) {
      unawaited(_asr.cancel());
    }
    final sid = _lastSessionId.isNotEmpty
        ? _lastSessionId
        : (widget.ctrl.activeSession?.localId ?? '');
    if (sid.isNotEmpty) {
      widget.ctrl.updateSessionDraft(sid, _inputCtrl.text, immediate: true);
    }
    _inputCtrl.removeListener(_onInputChanged);
    _inputFocusNode.removeListener(_onInputFocusChanged);
    widget.ctrl.isViewingDetail = false;
    _inputFocusNode.dispose();
    _inputCtrl.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  void _openPlusMenu(BuildContext context, _PocketPalette p, PocketSession s) {
    _openComposerPlusMenu(
      context: context,
      p: p,
      l: widget.ctrl.l10n,
      session: s,
      commandMode: _commandMode,
      onPickMedia: (src) => unawaited(_handlePickMedia(src, s.localId)),
      onToggleCommandMode: () => setState(() => _commandMode = !_commandMode),
      onRunPreset: (cmd) => widget.ctrl.sendInActiveSession(cmd),
    );
  }

  Future<void> _handlePickMedia(ComposerMediaSource src, String sid) async {
    try {
      final picked = await _pickComposerMedia(src);
      if (!mounted || picked.isEmpty) return;
      setState(() {
        _commandMode = false;
        final list = _draftAttachmentsBySession.putIfAbsent(sid, () => []);
        list.addAll(picked);
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('选择媒体失败：$e'),
          duration: const Duration(seconds: 3),
        ),
      );
    }
  }

  void _removeDraftAttachment(String sid, String localId) {
    final list = _draftAttachmentsBySession[sid];
    if (list == null) return;
    setState(() {
      list.removeWhere((a) => a.localId == localId);
      if (list.isEmpty) _draftAttachmentsBySession.remove(sid);
    });
  }

  double _composerBottomInset(BuildContext context) {
    if (widget.embedded) return 0;
    final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
    final safeBottom = MediaQuery.paddingOf(context).bottom;
    if (keyboardOpen || safeBottom <= 0) return 0;
    if (Theme.of(context).platform == TargetPlatform.iOS) {
      return (safeBottom - 16).clamp(8.0, safeBottom);
    }
    return safeBottom <= 28
        ? (safeBottom - 10).clamp(4.0, safeBottom)
        : safeBottom;
  }

  String get _currentSessionId {
    final activeId = widget.ctrl.activeSession?.localId ?? '';
    return activeId.isNotEmpty ? activeId : _lastSessionId;
  }

  Future<void> _submitInput() async {
    final sid = _currentSessionId;
    final rawText = _inputCtrl.text;
    final t = rawText.trim();
    final pending = List<OutgoingAttachment>.from(_attachmentsFor(sid));

    if (_commandMode) {
      if (t.isEmpty) return;
      _userDraggingList = false;
      _wasNearBottom = true;
      _clearInputDraft(sid);
      _dismissKeyboard();
      widget.ctrl.sendInActiveSession(t.startsWith('/run ') ? t : '/run $t');
      return;
    }

    if (t.isEmpty && pending.isEmpty) return;
    if (widget.ctrl.isUploadingMedia) return;
    _userDraggingList = false;
    _wasNearBottom = true;

    if (pending.isEmpty) {
      _clearInputDraft(sid);
      _dismissKeyboard();
      widget.ctrl.sendInActiveSession(t);
      return;
    }

    setState(() => _draftAttachmentsBySession.remove(sid));
    _clearInputDraft(sid);
    _dismissKeyboard();

    final result = await widget.ctrl.sendInActiveSessionWithMedia(
      text: t,
      attachments: pending,
    );
    if (!result.ok && !result.entryAdded) {
      _restoreFailedMediaDraft(sid, rawText, pending);
    }
    if (!mounted) return;
    if (!result.ok && result.errorMessage.isNotEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(result.errorMessage),
          duration: const Duration(seconds: 4),
        ),
      );
    }
  }

  void _restoreFailedMediaDraft(
    String sid,
    String rawText,
    List<OutgoingAttachment> pending,
  ) {
    if (sid.isEmpty) return;
    if (mounted) {
      setState(() {
        final existing =
            _draftAttachmentsBySession[sid] ?? const <OutgoingAttachment>[];
        _draftAttachmentsBySession[sid] = [...pending, ...existing];
      });
      if (_currentSessionId == sid &&
          _inputCtrl.text.isEmpty &&
          rawText.isNotEmpty) {
        _restoringDraft = true;
        try {
          _inputCtrl.value = TextEditingValue(
            text: rawText,
            selection: TextSelection.collapsed(offset: rawText.length),
          );
        } finally {
          _restoringDraft = false;
        }
        widget.ctrl.updateSessionDraft(sid, rawText, immediate: true);
        return;
      }
    }
    if (rawText.isEmpty) return;
    final target =
        widget.ctrl.sessions.where((s) => s.localId == sid).firstOrNull;
    if (target == null || target.draftText.isEmpty) {
      widget.ctrl.updateSessionDraft(sid, rawText, immediate: true);
    }
  }

  void _clearInputDraft(String sid) {
    _restoringDraft = true;
    try {
      _inputCtrl.value = TextEditingValue.empty;
    } finally {
      _restoringDraft = false;
    }
    if (sid.isNotEmpty) {
      widget.ctrl.updateSessionDraft(sid, '', immediate: true);
    }
    if (mounted) setState(() {});
  }

  void _fillComposerForReEdit(
    String sid,
    String originalText,
    List<OutgoingAttachment> restoredAttachments,
  ) {
    if (!mounted) return;
    if (originalText.isNotEmpty) {
      _restoringDraft = true;
      try {
        _inputCtrl.value = TextEditingValue(
          text: originalText,
          selection: TextSelection.collapsed(offset: originalText.length),
        );
      } finally {
        _restoringDraft = false;
      }
      if (sid.isNotEmpty) {
        widget.ctrl.updateSessionDraft(sid, originalText, immediate: true);
      }
    }
    setState(() {
      _commandMode = false;
      _voiceBarMode = false;
      if (sid.isNotEmpty && restoredAttachments.isNotEmpty) {
        final list = _draftAttachmentsBySession.putIfAbsent(sid, () => []);
        for (final att in restoredAttachments) {
          if (!list.any((e) => e.localPath == att.localPath)) {
            list.add(att);
          }
        }
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _inputFocusNode.requestFocus();
    });
  }

  Widget _buildKeyboardDismissButton(_PocketPalette p, AppL10n l) {
    return Tooltip(
      message: l.t('收起键盘', 'Hide keyboard'),
      child: Material(
        color: p.surface2,
        borderRadius: BorderRadius.circular(99),
        child: InkWell(
          key: const ValueKey('composer_dismiss_keyboard_btn'),
          borderRadius: BorderRadius.circular(99),
          onTap: _dismissKeyboard,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3.5),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(99),
              border: Border.all(color: p.border),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.keyboard_hide_rounded, size: 14, color: p.text2),
                const SizedBox(width: 4),
                Text(
                  l.t('收起键盘', 'Hide'),
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w500,
                    color: p.text2,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.ctrl,
      builder: (context, _) {
        final s = widget.ctrl.activeSession;
        final p = _PocketPalette.of(widget.ctrl.isDarkMode);
        final l = widget.ctrl.l10n;
        if (s == null) return Scaffold(backgroundColor: p.bg);

        final tailLen = s.messages.isEmpty ? 0 : s.messages.last.text.length;
        final sessionChanged = _lastSessionId != s.localId;
        final initialLoad = _lastMsgCount == 0 && s.messages.isNotEmpty;
        final grew = s.messages.length != _lastMsgCount || tailLen != _lastTailLen;
        if (sessionChanged) {
          _wasNearBottom = true;
          _keepBottomOnKeyboard = false;
          _userDraggingList = false;
          _lastListViewportHeight = 0;
          if (_lastSessionId.isNotEmpty) {
            widget.ctrl.updateSessionDraft(_lastSessionId, _inputCtrl.text);
          }
          _restoreDraftFor(s);
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _inputFocusNode.unfocus();
          });
        }
        if (sessionChanged || grew) {
          final forceBottom = sessionChanged || initialLoad;
          _lastSessionId = s.localId;
          _lastMsgCount = s.messages.length;
          _lastTailLen = tailLen;
          if (s.messages.isNotEmpty &&
              (forceBottom || (!_userDraggingList && _wasNearBottom))) {
            _scrollToBottom(immediate: forceBottom);
          }
        }

        final resolvedHint = widget.ctrl.consumeApprovalResolvedHint(s.localId);
        if (resolvedHint != null && resolvedHint.isNotEmpty) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            final messenger = ScaffoldMessenger.maybeOf(context);
            if (messenger == null) return;
            messenger
              ..hideCurrentSnackBar()
              ..showSnackBar(
                SnackBar(
                  content: Text(resolvedHint),
                  duration: const Duration(seconds: 2),
                ),
              );
          });
        }

        final header = _buildSessionDetailAppBar(context, s, p, l);

        final timelineItems = _buildSessionTimelineItems(s.messages);
        final bottomInset = _currentBottomInset(context);
        _handleBottomInsetChange(bottomInset);
        final keyboardVisible = bottomInset > 0 || _inputFocusNode.hasFocus;
        final pendingAttachments = _attachmentsFor(s.localId);
        final activeUpload = widget.ctrl.activeMediaUpload;
        final sessionUpload =
            activeUpload != null && activeUpload.sessionLocalId == s.localId
                ? activeUpload
                : null;
        final hasText = _inputCtrl.text.trim().isNotEmpty;
        final canSend = _commandMode ? hasText : (hasText || pendingAttachments.isNotEmpty);

        return Stack(
          children: [
            Scaffold(
              resizeToAvoidBottomInset: true,
              backgroundColor: p.bg,
              appBar: header,
              body: Column(
                children: [
                  Expanded(
                    child: GestureDetector(
                      behavior: HitTestBehavior.translucent,
                      onTap: _dismissKeyboard,
                      child: timelineItems.isEmpty
                          ? Center(
                              child: Text(
                                s.loadingHistory
                                    ? l.t('正在从电脑读取历史对话…', 'Loading history from computer…')
                                    : l.t('暂无消息，在下方输入即可继续任务', 'No messages yet. Type below to continue.'),
                                style: TextStyle(fontSize: 13.5, color: p.text3),
                              ),
                            )
                          : Center(
                              child: ConstrainedBox(
                                constraints: BoxConstraints(
                                  maxWidth: widget.embedded ? 840 : double.infinity,
                                ),
                                child: NotificationListener<ScrollNotification>(
                                  onNotification: _onScrollNotification,
                                  child: NotificationListener<ScrollMetricsNotification>(
                                    onNotification: _onScrollMetricsNotification,
                                    child: ListView.builder(
                                      controller: _scrollCtrl,
                                      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                                      padding: EdgeInsets.fromLTRB(
                                        widget.embedded ? 24 : 16,
                                        16,
                                        widget.embedded ? 24 : 16,
                                        14,
                                      ),
                                      itemCount: timelineItems.length,
                                      itemBuilder: (_, i) => _buildTimelineItem(
                                        context,
                                        timelineItems[i],
                                        s.toolId,
                                        p,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                    ),
                  ),

                  // WeChat-style borderless composer (floating card on iPad)
                  Container(
                    padding: widget.embedded
                        ? const EdgeInsets.fromLTRB(24, 6, 24, 6)
                        : EdgeInsets.zero,
                    color: widget.embedded ? p.bg : Colors.transparent,
                    child: Center(
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          maxWidth: widget.embedded ? 840 : double.infinity,
                        ),
                        child: Container(
                          decoration: BoxDecoration(
                            color: p.surface,
                            borderRadius: widget.embedded ? BorderRadius.circular(14) : BorderRadius.zero,
                            border: widget.embedded
                                ? Border.all(
                                    color: _commandMode ? p.accent.withValues(alpha: 0.6) : p.border,
                                  )
                                : Border(
                                    top: BorderSide(
                                      color: _commandMode ? p.accent.withValues(alpha: 0.6) : p.border,
                                    ),
                                  ),
                            boxShadow: widget.embedded
                                ? [
                                    BoxShadow(
                                      color: Colors.black.withValues(alpha: p.isDark ? 0.22 : 0.05),
                                      blurRadius: 16,
                                      offset: const Offset(0, 4),
                                    ),
                                  ]
                                : null,
                          ),
                          child: SafeArea(
                            top: false,
                            bottom: false,
                            child: Padding(
                              padding: EdgeInsets.only(bottom: _composerBottomInset(context)),
                              child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (_commandMode || keyboardVisible)
                            Container(
                              padding: const EdgeInsets.fromLTRB(12, 6, 10, 2),
                              child: Row(
                                children: [
                                  if (_commandMode) ...[
                                    Icon(Icons.terminal_rounded, size: 14, color: p.accent),
                                    const SizedBox(width: 6),
                                    Expanded(
                                      child: Text(
                                        '命令 · ${s.cwd.isEmpty ? "默认目录" : s.cwd}',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          fontFamily: 'Menlo',
                                          color: p.accent,
                                        ),
                                      ),
                                    ),
                                    GestureDetector(
                                      onTap: () => setState(() => _commandMode = false),
                                      child: Text(
                                        '切回对话 ×',
                                        style: TextStyle(fontSize: 11.5, color: p.text2),
                                      ),
                                    ),
                                    if (keyboardVisible) const SizedBox(width: 8),
                                  ] else
                                    const Spacer(),
                                  if (keyboardVisible) _buildKeyboardDismissButton(p, l),
                                ],
                              ),
                            ),
                          if (!_commandMode &&
                              (pendingAttachments.isNotEmpty || sessionUpload != null))
                            _ComposerAttachmentStrip(
                              attachments: pendingAttachments,
                              uploadStatus: sessionUpload,
                              palette: p,
                              l10n: l,
                              onRemove: (id) => _removeDraftAttachment(s.localId, id),
                              onAddMore: () => _openPlusMenu(context, p, s),
                            ),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(10, 6, 10, 4),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: [
                                // Left: WeChat-style clean Voice / Keyboard icon
                                if (!_commandMode)
                                  GestureDetector(
                                    behavior: HitTestBehavior.opaque,
                                    onTap: () => _toggleVoiceBarMode(p),
                                    onLongPressStart: (details) {
                                      _voicePointerActive = true;
                                      _voiceDownPos = details.globalPosition;
                                      _startVoiceHold();
                                    },
                                    onLongPressMoveUpdate: _updateVoiceDrag,
                                    onLongPressEnd: (_) {
                                      _voicePointerActive = false;
                                      _voiceDownPos = null;
                                      _finishVoiceHold();
                                    },
                                    onLongPressCancel: () {
                                      _voicePointerActive = false;
                                      _voiceDownPos = null;
                                      _finishVoiceHold(forceCancel: true);
                                    },
                                    child: SizedBox(
                                      width: 34,
                                      height: 36,
                                      child: Icon(
                                        _voiceBarMode
                                            ? Icons.keyboard_alt_outlined
                                            : Icons.mic_none_rounded,
                                        size: 24,
                                        color: (_voiceListening || _voiceBarMode)
                                            ? p.accent
                                            : p.text2,
                                      ),
                                    ),
                                  )
                                else
                                  GestureDetector(
                                    behavior: HitTestBehavior.opaque,
                                    onTap: () => setState(() => _commandMode = false),
                                    child: SizedBox(
                                      width: 34,
                                      height: 36,
                                      child: Icon(Icons.terminal_rounded, size: 22, color: p.accent),
                                    ),
                                  ),
                                const SizedBox(width: 6),

                                // Center: WeChat-style soft-filled input (or 0ms instant Hold-to-Talk bar)
                                Expanded(
                                  child: (!_commandMode && _voiceBarMode)
                                      ? Listener(
                                          behavior: HitTestBehavior.opaque,
                                          onPointerDown: (ev) {
                                            _voicePointerActive = true;
                                            _voiceDownPos = ev.position;
                                            _startVoiceHold();
                                          },
                                          onPointerMove: (ev) => _updateVoicePointer(ev.position),
                                          onPointerUp: (_) {
                                            _voicePointerActive = false;
                                            _voiceDownPos = null;
                                            _finishVoiceHold();
                                          },
                                          onPointerCancel: (_) {
                                            _voicePointerActive = false;
                                            _voiceDownPos = null;
                                            _finishVoiceHold(forceCancel: true);
                                          },
                                          child: Container(
                                            height: 36,
                                            alignment: Alignment.center,
                                            decoration: BoxDecoration(
                                              color: _voiceListening ? p.surface : p.surface2,
                                              borderRadius: BorderRadius.circular(8),
                                            ),
                                            child: Text(
                                              _voiceListening
                                                  ? l.t('松开 结束', 'Release to finish')
                                                  : l.t('按住 说话', 'Hold to talk'),
                                              style: TextStyle(
                                                fontSize: 14,
                                                fontWeight: FontWeight.w500,
                                                color: p.text,
                                              ),
                                            ),
                                          ),
                                        )
                                      : Container(
                                          constraints: const BoxConstraints(minHeight: 36),
                                          decoration: BoxDecoration(
                                            color: _commandMode ? p.codeBg : p.surface2,
                                            borderRadius: BorderRadius.circular(8),
                                          ),
                                          child: Row(
                                            crossAxisAlignment: CrossAxisAlignment.center,
                                            children: [
                                              Expanded(
                                                child: TextField(
                                                  controller: _inputCtrl,
                                                  focusNode: _inputFocusNode,
                                                  minLines: 1,
                                                  maxLines: 3,
                                                  autocorrect: !_commandMode,
                                                  onSubmitted: (_) => _submitInput(),
                                                  style: TextStyle(
                                                    fontSize: _commandMode ? 13 : 14.5,
                                                    fontFamily: _commandMode ? 'Menlo' : null,
                                                    color: p.text,
                                                  ),
                                                  decoration: InputDecoration(
                                                    hintText: _commandMode
                                                        ? l.t('输入单次命令…', 'Enter a one-off command…')
                                                        : l.t('发消息…', 'Message…'),
                                                    hintStyle: TextStyle(fontSize: 14, color: p.text3),
                                                    isDense: true,
                                                    border: InputBorder.none,
                                                    contentPadding: const EdgeInsets.fromLTRB(11, 8, 4, 8),
                                                  ),
                                                ),
                                              ),
                                              GestureDetector(
                                                behavior: HitTestBehavior.opaque,
                                                onTap: () => _openExpandedEditor(context, p),
                                                child: Padding(
                                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                                                  child: Icon(
                                                    Icons.open_in_full_rounded,
                                                    size: 14,
                                                    color: p.text3,
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                ),
                                const SizedBox(width: 6),

                                // Right: WeChat-style ⊕ when empty, Send/Run pill when text or attachments exist
                                if (!_commandMode && !canSend)
                                  GestureDetector(
                                    key: const ValueKey('composer_plus_btn'),
                                    behavior: HitTestBehavior.opaque,
                                    onTap: () => _openPlusMenu(context, p, s),
                                    child: SizedBox(
                                      width: 34,
                                      height: 36,
                                      child: Icon(
                                        Icons.add_circle_outline_rounded,
                                        size: 25,
                                        color: p.text2,
                                      ),
                                    ),
                                  )
                                else ...[
                                  if (!_commandMode && sessionUpload == null) ...[
                                    GestureDetector(
                                      key: const ValueKey('composer_plus_btn'),
                                      behavior: HitTestBehavior.opaque,
                                      onTap: () => _openPlusMenu(context, p, s),
                                      child: SizedBox(
                                        width: 30,
                                        height: 36,
                                        child: Icon(
                                          Icons.add_circle_outline_rounded,
                                          size: 23,
                                          color: p.text2,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 4),
                                  ],
                                  SizedBox(
                                    height: 34,
                                    child: FilledButton(
                                      key: const ValueKey('composer_send_btn'),
                                      onPressed: sessionUpload != null ? null : _submitInput,
                                      style: FilledButton.styleFrom(
                                        backgroundColor: p.accent,
                                        foregroundColor: Colors.white,
                                        padding: const EdgeInsets.symmetric(horizontal: 13),
                                        minimumSize: const Size(0, 34),
                                        shape: RoundedRectangleBorder(
                                          borderRadius: BorderRadius.circular(8),
                                        ),
                                      ),
                                      child: sessionUpload != null
                                          ? const SizedBox(
                                              width: 14,
                                              height: 14,
                                              child: CircularProgressIndicator(
                                                strokeWidth: 2,
                                                color: Colors.white,
                                              ),
                                            )
                                          : Text(
                                              _commandMode ? l.t('运行', 'Run') : l.t('发送', 'Send'),
                                              style: const TextStyle(
                                                fontSize: 13,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            ),
                ],
              ),
            ),

            // WeChat-style full-screen push-to-talk live transcription overlay
            if (_voiceListening)
              _WeChatVoiceOverlay(
                transcript: _voiceTranscript,
                zone: _voiceZone,
                soundLevel: _voiceLevel,
                finalizing: _voiceFinalizing,
                speechUnavailable: _speechUnavailable,
                speechError: _speechErrorMsg,
                l10n: l,
              ),
          ],
        );
      },
    );
  }

}
