part of '../settings_app.dart';

extension _ScreenshotPages on _SettingsPageState {
  List<Widget> _screenshotSavePage(AppSettings settings) => [
    NativeGlassGroup(
      children: [
        ListTile(
          key: const ValueKey('截图目录'),
          contentPadding: EdgeInsets.zero,
          leading: const NativeGlassRowIcon(icon: LucideIcons.folder),
          title: const Text('截图目录'),
          subtitle: Text(
            settings.screenshotSaveDirectory.isEmpty
                ? '系统图片目录/截图'
                : settings.screenshotSaveDirectory,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodySmall,
          ),
          trailing: Wrap(
            spacing: 4,
            children: [
              NativeGlassSurface(
                material: true,
                child: TextButton(
                  onPressed: _session.chooseScreenshotDirectory,
                  child: const Text('选择路径'),
                ),
              ),
            ],
          ),
        ),
        NativeGlassSwitchTile(
          leading: const NativeGlassRowIcon(icon: LucideIcons.history),
          title: '记录截图历史',
          value: _session.screenshotHistoryRecording ?? false,
          busy: _session.savingScreenshotHistoryRecording,
          onChanged:
              _session.screenshotHistoryRecording == null ||
                  _session.savingScreenshotHistoryRecording
              ? null
              : _session.setScreenshotHistoryRecording,
        ),
      ],
    ),
    NativeGlassGroup(
      title: 'GIF 导出',
      children: [
        NativeGlassDropdown<int>(
          label: '帧率',
          leading: const NativeGlassRowIcon(icon: LucideIcons.film),
          value: settings.gifFramesPerSecond,
          items: {for (var fps = 1; fps <= 30; fps++) fps: '$fps fps'},
          onChanged: (fps) =>
              _session.edit(() => settings.gifFramesPerSecond = fps),
        ),
        Padding(
          padding: const EdgeInsets.only(top: GlassMetrics.space12),
          child: NativeGlassField(
            label: '最大宽度（像素）',
            errorText: _gifWidthError,
            child: TextField(
              key: const Key('gif-maximum-width'),
              controller: _gifMaximumWidth,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(hintText: '不限制'),
              onChanged: (text) => _session.edit(
                () => settings.gifMaximumWidth = text.trim().isEmpty
                    ? null
                    : int.tryParse(text) ?? 0,
              ),
            ),
          ),
        ),
      ],
    ),
  ];

  List<Widget> _screenshotActionsPage(AppSettings settings) => [
    NativeGlassGroup(
      children: [
        ..._shortcutBlock(
          leading: const NativeGlassRowIcon(icon: LucideIcons.crop),
          title: '区域截图快捷键',
          shortcut: settings.screenshotShortcut,
          apply: (target, shortcut) => target.screenshotShortcut = shortcut,
        ),
        NativeGlassDropdown<ScreenshotConfirmAction>(
          label: '回车或双击确认时',
          leading: const NativeGlassRowIcon(icon: LucideIcons.circleCheck),
          value: settings.screenshotConfirmAction,
          items: const {
            ScreenshotConfirmAction.copy: '复制图片',
            ScreenshotConfirmAction.copyAndSave: '复制并保存',
          },
          onChanged: (action) =>
              _session.edit(() => settings.screenshotConfirmAction = action),
        ),
        NativeGlassDropdown<ScrollCaptureMode>(
          label: '滚动方式',
          leading: const NativeGlassRowIcon(icon: LucideIcons.arrowUpDown),
          value: settings.scrollCaptureMode,
          items: const {
            ScrollCaptureMode.manual: '手动滚动',
            ScrollCaptureMode.automatic: '自动滚动',
          },
          onChanged: (mode) =>
              _session.edit(() => settings.scrollCaptureMode = mode),
        ),
      ],
    ),
  ];

  List<Widget> _stickersPage(AppSettings settings) => [
    NativeGlassGroup(
      dividerIndent: 0,
      children: [
        if (settings.stickers.isEmpty)
          const GlassEmptyState(
            icon: LucideIcons.sticker,
            title: '还没有贴纸',
            prefix: '添加后可在截图工具栏的「贴纸」中使用',
          )
        else
          Padding(
            padding: const EdgeInsets.symmetric(
              vertical: GlassMetrics.panelPadding - GlassMetrics.groupPaddingY,
            ),
            child: Wrap(
              spacing: StickerMetrics.thumbnailGap,
              runSpacing: StickerMetrics.thumbnailGap,
              children: [
                for (final sticker in settings.stickers)
                  _StickerThumbnail(
                    key: ValueKey('sticker-${sticker.id}'),
                    path: _session.stickerDirectory == null
                        ? null
                        : '${_session.stickerDirectory}/${sticker.id}.png',
                    onDelete: () => _confirmRemoveSticker(sticker),
                  ),
              ],
            ),
          ),
      ],
    ),
  ];

  List<Widget> _toolbarPage(AppSettings settings) => [
    NativeGlassGroup(
      dividerIndent: 0,
      children: [
        ScreenshotToolbarEditor(
          value: settings.screenshotToolbar,
          onChanged: (value) =>
              _session.edit(() => settings.screenshotToolbar = value),
          reserved: settings.globalShortcutSlots,
          systemSlots: _session.systemShortcutSlots,
        ),
      ],
    ),
  ];

  String? get _gifWidthError {
    final text = _gifMaximumWidth.text.trim();
    if (text.isEmpty) return null;
    final parsed = int.tryParse(text);
    if (parsed == null || parsed <= 0) {
      return '请输入大于 0 的整数像素宽度，留空表示不限制。';
    }
    return null;
  }
}

class _StickerThumbnail extends StatefulWidget {
  const _StickerThumbnail({
    super.key,
    required this.path,
    required this.onDelete,
  });
  final String? path;
  final VoidCallback? onDelete;

  @override
  State<_StickerThumbnail> createState() => _StickerThumbnailState();
}

class _StickerThumbnailState extends State<_StickerThumbnail> {
  bool _hovered = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) => Focus(
    onFocusChange: (value) =>
        setState(() => _focused = value && FocusVisibility.fromKeyboard),
    onKeyEvent: (_, event) {
      if (event is KeyDownEvent &&
          widget.onDelete != null &&
          (event.logicalKey == LogicalKeyboardKey.delete ||
              event.logicalKey == LogicalKeyboardKey.backspace)) {
        widget.onDelete!();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    },
    child: MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Container(
        width: StickerMetrics.thumbnail,
        height: StickerMetrics.thumbnail,
        decoration: _focused
            ? ShapeDecoration(
                shape: RoundedSuperellipseBorder(
                  borderRadius: BorderRadius.circular(
                    GlassMetrics.readingFaceRadius,
                  ),
                  side: BorderSide(
                    color: NativeGlassTheme.accentOf(context),
                    width: GlassMetrics.focusRingWidth,
                  ),
                ),
              )
            : null,
        child: Stack(
          children: [
            Positioned.fill(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(
                  GlassMetrics.readingFaceRadius,
                ),
                child: widget.path == null
                    ? const SizedBox()
                    : Image.file(
                        File(widget.path!),
                        fit: BoxFit.contain,
                        errorBuilder: (context, error, stackTrace) =>
                            ColoredBox(
                              color: Theme.of(context)
                                  .colorScheme
                                  .surfaceContainerHighest,
                              child: const Center(
                                child: LineIcon(
                                  LucideIcons.imageOff,
                                  size: GlassMetrics.icon,
                                ),
                              ),
                            ),
                      ),
              ),
            ),
            if (_hovered || _focused)
              Positioned(
                top: 0,
                right: 0,
                child: Semantics(
                  label: '删除贴纸',
                  button: true,
                  child: AppTooltip(
                    message: '删除贴纸',
                    child: InkWell(
                      onTap: widget.onDelete,
                      borderRadius: BorderRadius.circular(
                        GlassMetrics.minTouchTarget / 2,
                      ),
                      child: const SizedBox.square(
                        dimension: GlassMetrics.minTouchTarget,
                        child: Center(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: Color(0x99000000),
                              shape: BoxShape.circle,
                            ),
                            child: SizedBox.square(
                              dimension: 16,
                              child: LineIcon(
                                LucideIcons.x,
                                size: 12,
                                color: Colors.white,
                              ),
                            ),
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
    ),
  );
}
