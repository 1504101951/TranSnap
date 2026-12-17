import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../common/widgets/icon/line_icon.dart';
import '../../common/constants/style/glass_metrics.dart';
import '../../common/constants/protocol/mcp_constants.dart';
import '../../common/constants/protocol/method_names.dart';
import '../../common/widgets/glass/native_glass.dart';
import 'mcp_platforms.dart';

class McpSettingsPage extends StatelessWidget {
  const McpSettingsPage({
    super.key,
    required this.previewFrameRate,
    required this.onPreviewFrameRateChanged,
    required this.controlMode,
    required this.onControlModeChanged,
    required this.channel,
    this.createService = McpPlatformsCard.defaultService,
    this.onHelperPathChanged,
  });

  final int previewFrameRate;
  final ValueChanged<int> onPreviewFrameRateChanged;
  final McpControlMode controlMode;
  final ValueChanged<McpControlMode> onControlModeChanged;
  final MethodChannel channel;
  final ValueChanged<String?>? onHelperPathChanged;
  final McpPlatformService Function(String helperPath) createService;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      NativeGlassGroup(
        dividerIndent: 0,
        children: [
          McpControlModeRow(
            controlMode: controlMode,
            onControlModeChanged: onControlModeChanged,
          ),
          NativeGlassSettingRow(
            title: '预览帧率（帧/秒）',
            child: NativeGlassSegments<int>(
              value: previewFrameRate,
              options: McpConstants.previewFrameRates,
              onChanged: onPreviewFrameRateChanged,
            ),
          ),
        ],
      ),
      McpPlatformsCard(
        channel: channel,
        createService: createService,
        onHelperPathChanged: onHelperPathChanged,
      ),
    ],
  );
}

class McpPlatformsCard extends StatefulWidget {
  const McpPlatformsCard({
    super.key,
    required this.channel,
    this.createService = defaultService,
    this.onHelperPathChanged,
  });

  final MethodChannel channel;
  final McpPlatformService Function(String helperPath) createService;
  final ValueChanged<String?>? onHelperPathChanged;

  static McpPlatformService defaultService(String helperPath) =>
      McpPlatformService(helperPath: helperPath);

  @override
  State<McpPlatformsCard> createState() => _McpPlatformsCardState();
}

class _McpPlatformsCardState extends State<McpPlatformsCard> {
  McpPlatformService? _service;
  bool _loadingHelper = true;
  String? _loadError;

  final Map<String, McpInstallState> _states = {};

  final Map<String, String> _errors = {};

  final Set<String> _restartHints = {};

  final Map<String, String> _workingActions = {};

  @override
  void initState() {
    super.initState();
    _loadHelper();
  }

  Future<void> _loadHelper() async {
    setState(() {
      _loadingHelper = true;
      _loadError = null;
    });
    try {
      final path = await widget.channel.invokeMethod<String>(
        MethodNames.mcpHelperPath,
      );
      if (!mounted) return;
      if (path == null || path.isEmpty) {
        setState(() {
          _loadingHelper = false;
          _loadError = '未获取到 MCP helper 路径';
        });
        return;
      }
      setState(() {
        _service = widget.createService(path);
        _loadingHelper = false;
        _loadError = null;
      });
      widget.onHelperPathChanged?.call(path);
      for (final platform in mcpPlatforms) {
        _detect(platform);
      }
    } on McpPlatformException catch (error) {
      if (!mounted) return;
      setState(() {
        _loadingHelper = false;
        _loadError = error.message;
      });
    } on PlatformException catch (error) {
      if (!mounted) return;
      setState(() {
        _loadingHelper = false;
        _loadError = error.message ?? '无法读取 MCP helper 路径';
      });
    }
  }

  Future<void> _detect(McpPlatform platform) async {
    McpInstallState state;
    try {
      state = await _service!.detect(platform);
    } on McpPlatformException catch (error) {
      state = McpInstallState.failed;
      _errors[platform.id] = error.message;
    }
    if (mounted) setState(() => _states[platform.id] = state);
  }

  Future<void> _perform(
    McpPlatform platform,
    String actionKey,
    Future<void> Function(McpPlatform) action,
  ) async {
    if (_workingActions.containsKey(platform.id)) return;
    setState(() {
      _workingActions[platform.id] = actionKey;
      _errors.remove(platform.id);
      _restartHints.remove(platform.id);
    });
    try {
      await action(platform);
      if (platform.restartHint != null) _restartHints.add(platform.id);
    } on McpPlatformException catch (error) {
      _errors[platform.id] = error.message;
    }
    if (!mounted) return;
    setState(() {
      _workingActions.remove(platform.id);
      _states[platform.id] = McpInstallState.checking;
    });
    await _detect(platform);
  }

  Future<void> _confirmRemove(McpPlatform platform) async {
    final confirmed = await NativeGlassDialog.confirm(
      context: context,
      title: '从 ${platform.name} 删除 TranSnap？',
      message: '只移除该平台中的 transnap 条目，可随时重新安装。',
      confirmLabel: '删除',
      destructive: true,
    );
    if (confirmed && mounted) {
      await _perform(platform, 'remove', _service!.remove);
    }
  }

  Widget _textButton(
    Key key,
    Widget label,
    VoidCallback? onPressed, {
    bool busy = false,
  }) => GlassButton.text(
    buttonKey: key,
    busy: busy,
    onPressed: onPressed,
    child: label,
  );

  Widget _platformRow(McpPlatform platform) {
    final theme = Theme.of(context);
    final caption = theme.textTheme.bodySmall;
    final state = _states[platform.id] ?? McpInstallState.checking;
    final workingAction = _workingActions[platform.id];
    final idle = workingAction == null;
    final registered =
        state == McpInstallState.installed ||
        state == McpInstallState.pathChanged;
    final canInstall =
        idle && (registered || state == McpInstallState.notInstalled);
    final error = _errors[platform.id];
    final restartHint = platform.restartHint;
    return Column(
      key: ValueKey('mcp-platform-${platform.id}'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 60),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(platform.name),
                    NativeGlassStatus(
                      tone: switch (state) {
                        McpInstallState.installed => NativeGlassStatusTone.done,
                        McpInstallState.pathChanged =>
                          NativeGlassStatusTone.pending,
                        McpInstallState.checking =>
                          NativeGlassStatusTone.checking,
                        McpInstallState.failed ||
                        McpInstallState.missing ||
                        McpInstallState.notInstalled =>
                          NativeGlassStatusTone.absent,
                      },
                      label: state.label(platform),
                    ),
                    if (restartHint != null &&
                        _restartHints.contains(platform.id))
                      Text(restartHint, style: caption),
                  ],
                ),
              ),
              _textButton(
                ValueKey('mcp-install-${platform.id}'),
                Text(switch (state) {
                  McpInstallState.failed => '重新检测',
                  _ when registered => '重新安装',
                  _ => '安装',
                }),
                switch (state) {
                  McpInstallState.failed => () {
                    setState(() {
                      _errors.remove(platform.id);
                      _states[platform.id] = McpInstallState.checking;
                    });
                    _detect(platform);
                  },
                  _ when canInstall => () => _perform(
                    platform,
                    'install',
                    _service!.install,
                  ),
                  _ => null,
                },
                busy: workingAction == 'install',
              ),
              const SizedBox(width: GlassMetrics.actionGap),
              _textButton(
                ValueKey('mcp-remove-${platform.id}'),
                const Text('删除'),
                idle && registered ? () => _confirmRemove(platform) : null,
                busy: workingAction == 'remove',
              ),
            ],
          ),
        ),
        if (error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: GlassMetrics.space8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                LineIcon(
                  LucideIcons.circleAlert,
                  size: GlassMetrics.statusIcon,
                  color: theme.colorScheme.error,
                ),
                const SizedBox(width: GlassMetrics.space4),
                Expanded(
                  child: Text(
                    error,
                    key: ValueKey('mcp-error-${platform.id}'),
                    style: caption?.copyWith(color: theme.colorScheme.error),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => NativeGlassGroup(
    title: '接入平台',
    bottomSpacing: 0,
    dividerIndent: 0,
    children: [
      if (_loadError != null)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: GlassMetrics.space8),
          child: NativeGlassBanner(
            message: _loadError!,
            actionLabel: '重试加载',
            onAction: _loadHelper,
          ),
        )
      else if (_service == null && _loadingHelper)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: GlassMetrics.space12),
          child: const NativeGlassStatus(
            tone: NativeGlassStatusTone.checking,
            label: '正在检测接入平台…',
          ),
        )
      else
        for (final platform in mcpPlatforms) _platformRow(platform),
    ],
  );
}

class McpControlModeRow extends StatefulWidget {
  const McpControlModeRow({
    super.key,
    required this.controlMode,
    required this.onControlModeChanged,
  });

  final McpControlMode controlMode;
  final ValueChanged<McpControlMode> onControlModeChanged;

  @override
  State<McpControlModeRow> createState() => _McpControlModeRowState();
}

class _McpControlModeRowState extends State<McpControlModeRow> {
  Future<void> _selectControlMode(McpControlMode mode) async {
    if (!mounted || mode == widget.controlMode) return;
    if (mode == McpControlMode.full) {
      final confirmed = await NativeGlassDialog.confirm(
        context: context,
        title: '开启完全允许模式？',
        message:
            '模型打开、关闭或操控应用时不再逐个弹窗确认。'
            '屏蔽应用、排除应用、系统核心进程及危险快捷键仍受保护，可随时点预览小窗或状态栏停止。',
        confirmLabel: '开启完全允许',
        destructive: true,
      );
      if (!mounted || !confirmed || mode == widget.controlMode) return;
    }
    widget.onControlModeChanged(mode);
  }

  @override
  Widget build(BuildContext context) => NativeGlassSettingRow(
    title: '允许操控电脑',
    child: NativeGlassSegments<McpControlMode>(
      key: const ValueKey('mcp-control-mode'),
      value: widget.controlMode,
      options: const {
        McpControlMode.off: '关闭',
        McpControlMode.ask: '确认后允许',
        McpControlMode.full: '完全允许',
      },
      onChanged: _selectControlMode,
    ),
  );
}

class McpCopyConfigButton extends StatefulWidget {
  const McpCopyConfigButton({super.key, required this.helperPath});

  final String? helperPath;

  @override
  State<McpCopyConfigButton> createState() => _McpCopyConfigButtonState();
}

class _McpCopyConfigButtonState extends State<McpCopyConfigButton> {
  Timer? _feedback;

  Future<void> _copy() async {
    final config = const JsonEncoder.withIndent('  ').convert({
      McpConstants.serversKey: {
        McpConstants.serverName: {
          McpConstants.commandKey: widget.helperPath!,
          McpConstants.argsKey: <String>[],
        },
      },
    });
    await Clipboard.setData(ClipboardData(text: config));
    if (!mounted) return;
    _feedback?.cancel();
    setState(() {
      _feedback = Timer(GlassMetrics.feedbackDuration, () {
        setState(() => _feedback = null);
      });
    });
  }

  @override
  void dispose() {
    _feedback?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => GlassButton.text(
    buttonKey: const ValueKey('mcp-copy-config'),
    onPressed: widget.helperPath == null ? null : _copy,
    child: IndexedStack(
      alignment: Alignment.center,
      index: _feedback == null ? 0 : 1,
      children: const [Text('复制客户端配置'), Text('已复制')],
    ),
  );
}
