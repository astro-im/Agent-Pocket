part of '../../main.dart';

extension _SessionDetailVoice on _SessionDetailBodyState {
  Future<void> _openExpandedEditor(BuildContext context, _PocketPalette p) async {
    _dismissKeyboard();
    final res = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: p.sheetBg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) => Padding(
          padding: EdgeInsets.fromLTRB(
            18,
            12,
            18,
            MediaQuery.of(ctx).viewInsets.bottom + 18,
          ),
          child: SizedBox(
            height: MediaQuery.of(ctx).size.height * 0.52,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: p.border,
                      borderRadius: BorderRadius.circular(99),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Text(
                      _commandMode ? '编辑命令' : '编辑消息',
                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: p.text),
                    ),
                    const Spacer(),
                    Text(
                      '${_inputCtrl.text.length} 字',
                      style: TextStyle(fontSize: 12, color: p.text3),
                    ),
                    const SizedBox(width: 8),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      icon: Icon(Icons.close_fullscreen_rounded, size: 18, color: p.text2),
                      onPressed: () => Navigator.pop(ctx),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Expanded(
                  child: TextField(
                    controller: _inputCtrl,
                    autofocus: true,
                    maxLines: null,
                    expands: true,
                    textAlignVertical: TextAlignVertical.top,
                    onChanged: (_) => setSheet(() {}),
                    style: TextStyle(
                      fontSize: _commandMode ? 13.5 : 15,
                      height: 1.55,
                      fontFamily: _commandMode ? 'Menlo' : null,
                      color: p.text,
                    ),
                    decoration: InputDecoration(
                      hintText: _commandMode ? '输入要执行的单次命令…' : '在这里舒服地编写或修改较长任务…',
                      hintStyle: TextStyle(color: p.text3, fontSize: 14),
                      filled: true,
                      fillColor: _commandMode ? p.codeBg : p.surface2,
                      contentPadding: const EdgeInsets.all(14),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide(color: p.border),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide(color: p.accent),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    if (_inputCtrl.text.isNotEmpty)
                      TextButton(
                        onPressed: () {
                          _inputCtrl.clear();
                          setSheet(() {});
                        },
                        child: Text('清空', style: TextStyle(color: p.text3)),
                      ),
                    const Spacer(),
                    FilledButton.icon(
                      onPressed: (_inputCtrl.text.trim().isEmpty &&
                              (_commandMode || !_hasDraftAttachments))
                          ? null
                          : () => Navigator.pop(ctx, 'send'),
                      style: FilledButton.styleFrom(
                        backgroundColor: p.accent,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                      icon: Icon(
                        _commandMode ? Icons.play_arrow_rounded : Icons.arrow_upward_rounded,
                        size: 17,
                      ),
                      label: Text(
                        _commandMode ? '运行命令' : '发送',
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (res == 'send') {
      _submitInput();
    } else {
      _dismissKeyboard();
    }
  }

  Future<bool> _ensureSpeechReady() => _asr.ensureReady(requestPermission: true);

  Future<bool> _showAsrDownloadDialog(BuildContext context, _PocketPalette p) async {
    double progress = 0;
    String status = 'SenseVoice-Small（中英混说高精度 + 自动标点，约 239 MB）。仅首次下载，之后永久离线可用，支持断点续传。';
    bool downloading = false;
    String? errMsg;

    final result = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) {
          Future<void> beginDownload() async {
            setDlg(() {
              downloading = true;
              errMsg = null;
              progress = 0.01;
              status = '正在连接镜像服务器…';
            });
            final ok = await _asr.downloadModel(
              onProgress: (prog, msg) {
                if (!ctx.mounted) return;
                setDlg(() {
                  progress = prog;
                  status = msg;
                });
              },
            );
            if (!ctx.mounted) return;
            if (ok) {
              setDlg(() {
                progress = 1.0;
                status = '正在初始化模型并请求麦克风权限…';
              });
              await _asr.ensureReady(requestPermission: true);
              if (ctx.mounted) Navigator.pop(ctx, true);
            } else {
              setDlg(() {
                downloading = false;
                errMsg = _asr.lastError ?? '下载未完成，请重试';
              });
            }
          }

          return AlertDialog(
            backgroundColor: p.sheetBg,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            title: Row(
              children: [
                Icon(Icons.mic_rounded, size: 20, color: p.accent),
                const SizedBox(width: 8),
                Text(
                  '下载离线语音模型',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: p.text),
                ),
              ],
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  status,
                  style: TextStyle(fontSize: 13.5, height: 1.45, color: p.text2),
                ),
                if (downloading || progress > 0) ...[
                  const SizedBox(height: 14),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(99),
                    child: LinearProgressIndicator(
                      value: progress > 0.01 ? progress : null,
                      minHeight: 7,
                      backgroundColor: p.surface2,
                      color: p.accent,
                    ),
                  ),
                ],
                if (errMsg != null) ...[
                  const SizedBox(height: 10),
                  Text(
                    errMsg!,
                    style: TextStyle(fontSize: 12.5, color: p.danger),
                  ),
                ],
              ],
            ),
            actions: [
              TextButton(
                onPressed: () {
                  if (downloading) {
                    _asr.cancelDownload();
                  }
                  Navigator.pop(ctx, false);
                },
                child: Text(
                  downloading ? '取消下载' : '暂不',
                  style: TextStyle(color: p.text3),
                ),
              ),
              if (!downloading)
                FilledButton(
                  onPressed: beginDownload,
                  style: FilledButton.styleFrom(
                    backgroundColor: p.accent,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  child: Text(errMsg != null ? '断点续传' : '立即下载'),
                ),
            ],
          );
        },
      ),
    );
    return result == true;
  }

  Future<void> _toggleVoiceBarMode(_PocketPalette p) async {
    if (_voiceBarMode) {
      _rebuild(() => _voiceBarMode = false);
      return;
    }
    _dismissKeyboard();
    final hasModel = await _asr.isModelDownloaded();
    if (!mounted) return;
    if (!hasModel) {
      final downloaded = await _showAsrDownloadDialog(context, p);
      if (!mounted || !downloaded) return;
    }
    _rebuild(() => _voiceBarMode = true);
    unawaited(_ensureSpeechReady());
  }

  Future<void> _startVoiceHold() async {
    if (_voiceFinalizing) return;
    _dismissKeyboard();
    if (!_asr.isReady) {
      final hasModel = await _asr.isModelDownloaded();
      if (!mounted) return;
      if (!hasModel) {
        _voicePointerActive = false;
        final p = _PocketPalette.of(widget.ctrl.isDarkMode);
        final downloaded = await _showAsrDownloadDialog(context, p);
        if (mounted && downloaded) {
          _rebuild(() => _voiceBarMode = true);
        }
        return;
      }
      if (!_voicePointerActive) return;
    }

    HapticFeedback.mediumImpact();
    _rebuild(() {
      _voiceListening = true;
      _voiceZone = _VoiceHoldZone.send;
      _voiceTranscript = '';
      _voiceLevel = 0;
      _speechUnavailable = false;
      _speechErrorMsg = _asr.isReady ? null : '正在加载 SenseVoice 离线模型…';
    });

    final started = await _asr.start(
      onPartialResult: (text) {
        if (!mounted || !_voiceListening) return;
        _rebuild(() {
          _voiceTranscript = text;
          if (_speechErrorMsg == '正在加载 SenseVoice 离线模型…') {
            _speechErrorMsg = null;
          }
        });
      },
      onSoundLevel: (level) {
        if (!mounted || !_voiceListening) return;
        _rebuild(() => _voiceLevel = level);
      },
      onError: (err) {
        if (!mounted) return;
        _rebuild(() {
          _speechUnavailable = true;
          _speechErrorMsg = err;
        });
      },
    );

    if (!mounted || !_voiceListening || !_voicePointerActive) {
      if (started) unawaited(_asr.cancel());
      if (mounted && _voiceListening && !_voicePointerActive && !_voiceFinalizing) {
        _rebuild(() {
          _voiceListening = false;
          _voiceZone = _VoiceHoldZone.send;
          _voiceLevel = 0;
          _voiceTranscript = '';
          _speechErrorMsg = null;
        });
      }
      return;
    }
    if (started) {
      _rebuild(() {
        _speechUnavailable = false;
        if (_speechErrorMsg == '正在加载 SenseVoice 离线模型…') {
          _speechErrorMsg = null;
        }
      });
    } else {
      _rebuild(() {
        _speechUnavailable = true;
        _speechErrorMsg ??= _asr.lastError ?? '离线语音启动失败';
      });
    }
  }

  void _updateVoicePointer(Offset globalPosition) {
    if (!_voiceListening || _voiceFinalizing) return;
    final box = context.findRenderObject() as RenderBox?;
    final size = box?.size ?? MediaQuery.of(context).size;
    final localPos = box != null ? box.globalToLocal(globalPosition) : globalPosition;
    final startY = _voiceDownPos?.dy ?? globalPosition.dy;
    final dy = globalPosition.dy - startY;

    // Enter left (cancel) / right (edit) zone when sliding up past the bottom arc
    final inUpperZone = dy < -36 || localPos.dy < size.height - 115;
    _VoiceHoldZone nextZone = _VoiceHoldZone.send;
    if (inUpperZone) {
      if (localPos.dx < size.width * 0.5) {
        nextZone = _VoiceHoldZone.cancel;
      } else {
        nextZone = _VoiceHoldZone.edit;
      }
    }
    if (nextZone != _voiceZone) {
      HapticFeedback.selectionClick();
      _rebuild(() => _voiceZone = nextZone);
    }
  }

  void _updateVoiceDrag(LongPressMoveUpdateDetails details) {
    _voiceDownPos ??= details.globalPosition - details.offsetFromOrigin;
    _updateVoicePointer(details.globalPosition);
  }

  Future<void> _finishVoiceHold({bool forceCancel = false}) async {
    if (!_voiceListening || _voiceFinalizing) return;
    final zone = forceCancel ? _VoiceHoldZone.cancel : _voiceZone;
    _voiceFinalizing = true;

    String finalText = '';
    if (zone == _VoiceHoldZone.cancel) {
      await _asr.cancel();
    } else {
      if (mounted) {
        _rebuild(() {});
      }
      finalText = await _asr.stop();
    }

    _voiceFinalizing = false;
    if (!mounted) return;
    final errMsg = _speechErrorMsg ?? _asr.lastError;
    final unavailable = _speechUnavailable;
    final p = _PocketPalette.of(widget.ctrl.isDarkMode);
    _rebuild(() {
      _voiceListening = false;
      _voiceZone = _VoiceHoldZone.send;
      _voiceLevel = 0;
      _voiceTranscript = '';
      _speechErrorMsg = null;
    });

    if (zone == _VoiceHoldZone.cancel) {
      return;
    }
    if (zone == _VoiceHoldZone.edit) {
      if (finalText.isNotEmpty) {
        final existing = _inputCtrl.text;
        _inputCtrl.text = existing.isEmpty ? finalText : '$existing $finalText';
        _inputCtrl.selection = TextSelection.collapsed(offset: _inputCtrl.text.length);
      }
      _rebuild(() => _voiceBarMode = false);
      await _openExpandedEditor(context, p);
      return;
    }
    if (zone == _VoiceHoldZone.send) {
      if (finalText.isNotEmpty) {
        widget.ctrl.sendInActiveSession(finalText);
      } else if (errMsg != null || unavailable) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(errMsg ?? '未识别到清晰语音'),
            duration: const Duration(seconds: 3),
          ),
        );
      }
    }
  }

  void _scrollToBottom({required bool immediate}) {
    void doScroll() {
      if (!mounted || !_scrollCtrl.hasClients) return;
      final max = _scrollCtrl.position.maxScrollExtent;
      if (max <= 0) return;
      if (immediate) {
        _scrollCtrl.jumpTo(max);
      } else {
        _scrollCtrl.animateTo(
          max,
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
        );
      }
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      doScroll();
      // Second pass after Markdown/code blocks finish layout
      Future<void>.delayed(const Duration(milliseconds: 90), doScroll);
    });
  }

}
