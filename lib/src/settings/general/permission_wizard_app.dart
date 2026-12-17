import '../../common/constants/style/glass_metrics.dart';
import '../../common/constants/speech.dart';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../common/widgets/glass/native_glass.dart';

import '../../common/constants/protocol/channel_names.dart';
import '../../common/constants/protocol/method_names.dart';

class PermissionWizardApp extends StatefulWidget {
  const PermissionWizardApp({
    super.key,
    this.channel = const MethodChannel(ChannelNames.settings),
  });

  final MethodChannel channel;

  @override
  State<PermissionWizardApp> createState() => _PermissionWizardAppState();
}

class _PermissionWizardAppState extends State<PermissionWizardApp>
    with WidgetsBindingObserver {
  bool _accessibility = false;

  bool _screenAccess = false;
  bool _microphone = false;
  Set<SoundSource> _speech = {};

  String? _busyMethod;

  bool get _busy => _busyMethod != null;

  String? _message;

  bool get _canEnter => _speech.isEmpty
      ? _accessibility && _screenAccess
      : (!_speech.contains(SoundSource.microphone) || _microphone) &&
            (!_speech.contains(SoundSource.system) || _screenAccess);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.channel.setMethodCallHandler((call) async {
      if (call.method == MethodNames.permissionStatusChanged) {
        await _refresh();
      }
    });
    _refresh();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _refresh();
    }
  }

  Future<void> _refresh() async {
    try {
      final status = await widget.channel.invokeMapMethod<Object?, Object?>(
        MethodNames.permissionWizardStatus,
      );
      if (!mounted || status == null) return;
      setState(() {
        _accessibility = status['accessibility'] == true;
        _screenAccess = status['screenAccess'] == true;
        _speech = {
          for (final source in status['speechPermissions'] as List? ?? const [])
            SoundSource.values.byName(source as String),
        };
        _microphone = status['microphone'] == true;
        if (_canEnter) _message = null;
      });
    } on PlatformException catch (error) {
      if (!mounted) return;
      setState(() => _message = error.message ?? '无法读取权限状态');
    }
  }

  Future<void> _request(bool alreadyGranted, String method) async {
    if (_busy) return;
    if (alreadyGranted) {
      setState(() => _message = null);
      await _refresh();
      return;
    }
    setState(() {
      _busyMethod = method;
      _message = null;
    });
    try {
      await widget.channel.invokeMethod<void>(method);
      await _refresh();
    } on PlatformException catch (error) {
      if (mounted) setState(() => _message = error.message ?? '申请权限失败，请重试。');
    } finally {
      if (mounted) setState(() => _busyMethod = null);
    }
  }

  Future<void> _skip() async {
    if (_busy) return;
    if (_speech.isEmpty) {
      await widget.channel.invokeMethod<void>(
        MethodNames.finishPermissionWizard,
      );
    }
    await widget.channel.invokeMethod<void>(MethodNames.closePermissionWizard);
  }

  Future<void> _enter() async {
    if (_busy || !_canEnter) return;
    if (_speech.isEmpty) {
      await widget.channel.invokeMethod<void>(
        MethodNames.finishPermissionWizard,
      );
    }
    await widget.channel.invokeMethod<void>(MethodNames.closePermissionWizard);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.channel.setMethodCallHandler(null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return NativeGlassApp(
      title: '授权',
      home: NativeGlassWindowPage(
        child: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(GlassMetrics.pagePadding),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        GlassText.pageTitle(
                          _speech.isEmpty ? '使用前需要两项权限' : '授权声音采集',
                        ),
                        const SizedBox(height: GlassMetrics.space8),
                        Text(
                          _speech.isEmpty
                              ? '授权后 TranSnap 会出现在系统列表中。都完成后即可进入应用。'
                              : '只申请所选声音来源的权限。授权后请重新启动字幕或录音。',
                        ),
                        const SizedBox(height: GlassMetrics.space20),
                        NativeGlassGroup(
                          dividerIndent: 0,
                          children: [
                            if (_speech.isEmpty)
                              _PermissionRow(
                                title: '辅助功能',
                                granted: _accessibility,
                                buttonLabel: '授权辅助功能',
                                busy:
                                    _busyMethod ==
                                    MethodNames.openAccessibility,
                                onPressed: _busy
                                    ? null
                                    : () => _request(
                                        _accessibility,
                                        MethodNames.openAccessibility,
                                      ),
                              ),
                            if (_speech.contains(SoundSource.microphone))
                              _PermissionRow(
                                title: '麦克风',
                                granted: _microphone,
                                buttonLabel: '申请麦克风权限',
                                busy:
                                    _busyMethod ==
                                    MethodNames.requestMicrophoneAccess,
                                onPressed: _busy
                                    ? null
                                    : () => _request(
                                        _microphone,
                                        MethodNames.requestMicrophoneAccess,
                                      ),
                              ),
                            if (_speech.isEmpty ||
                                _speech.contains(SoundSource.system))
                              _PermissionRow(
                                title: '屏幕录制',
                                granted: _screenAccess,
                                buttonLabel: '申请录屏权限',
                                busy:
                                    _busyMethod ==
                                    MethodNames.requestScreenAccess,
                                onPressed: _busy
                                    ? null
                                    : () => _request(
                                        _screenAccess,
                                        MethodNames.requestScreenAccess,
                                      ),
                              ),
                          ],
                        ),
                        if (_message != null)
                          NativeGlassBanner(message: _message!),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: GlassMetrics.space16),
                Row(
                  children: [
                    GlassButton.text(
                      onPressed: _busy ? null : _skip,
                      child: const Text('稍后'),
                    ),
                    const Spacer(),
                    GlassButton.primary(
                      onPressed: _busy || !_canEnter ? null : _enter,
                      child: Text(_speech.isEmpty ? '进入应用' : '完成'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PermissionRow extends StatelessWidget {
  const _PermissionRow({
    required this.title,
    required this.granted,
    required this.buttonLabel,
    required this.onPressed,
    this.busy = false,
  });

  final String title;
  final bool granted;
  final String buttonLabel;
  final VoidCallback? onPressed;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(
        minHeight: GlassMetrics.captionRowHeight,
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                GlassText.body(title),
                NativeGlassStatus.permission(granted: granted),
              ],
            ),
          ),
          GlassButton.secondary(
            busy: busy,
            onPressed: granted ? null : onPressed,
            child: Text(granted ? '已完成' : buttonLabel),
          ),
        ],
      ),
    );
  }
}
