import 'dart:async';

import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../common/constants/protocol/channel_names.dart';
import '../common/constants/protocol/method_names.dart';
import '../common/constants/protocol/payload_keys.dart';
import '../common/constants/protocol/platform_capabilities.dart';
import '../common/constants/speech.dart';
import '../common/constants/style/glass_metrics.dart';
import '../common/constants/style/app_colors.dart';
import '../common/preferences/speech_preferences.dart';
import '../common/widgets/glass/glass_empty_state.dart';
import '../common/widgets/glass/glass_icon_button.dart';
import '../common/widgets/glass/native_glass.dart';
import '../common/widgets/icon/line_icon.dart';
import '../common/widgets/recognition/markdown_view.dart';
import '../common/widgets/window/result_export.dart';
import '../common/widgets/window/result_window.dart';
import '../history/recordings/meeting.dart';
import '../history/recordings/meeting_dialogs.dart';

class MeetingApp extends StatelessWidget {
  const MeetingApp({super.key, required this.capabilities});
  final Set<PlatformCapability> capabilities;

  @override
  Widget build(BuildContext context) =>
      NativeGlassApp(title: '录音', home: _MeetingWindow(capabilities));
}

class _MeetingWindow extends StatefulWidget {
  const _MeetingWindow(this.capabilities);
  final Set<PlatformCapability> capabilities;

  @override
  State<_MeetingWindow> createState() => _MeetingWindowState();
}

class _MeetingWindowState extends State<_MeetingWindow> {
  static const _channel = MethodChannel(ChannelNames.settings);
  String? _id;
  Meeting? _meeting;
  late RecognitionOptions _options;
  late SpeechCapabilities _capabilities;
  bool _canSummarize = false;
  String? _error;
  String? _job;
  bool _summary = false;
  int _generation = 0;
  int _playRequest = 0;
  bool _playing = false;
  int _position = 0;
  int? _dragging;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _channel.setMethodCallHandler((call) async {
      if (call.method == MethodNames.recordingsChanged) await _load();
    });
    unawaited(_load());
  }

  @override
  void dispose() {
    _timer?.cancel();
    _channel.setMethodCallHandler(null);
    super.dispose();
  }

  Future<void> _load() async {
    final current = ++_generation;
    try {
      _id ??= await _channel.invokeMethod<String>(MethodNames.meetingInfo);
      if (!mounted || _id == null || _generation != current) return;
      final data = await _channel.invokeMapMethod<String, Object?>(
        DartEngineMethodNames.meetingView,
        {'id': _id},
      );
      if (!mounted || data == null || _generation != current) return;
      final item = Meeting.fromMap(data);
      final speech = data[PayloadKeys.meetingSpeech] as Map;
      final models = speech['models'] as Map;
      if (_meeting?.info.title != item.info.title) {
        await _channel.invokeMethod<void>(MethodNames.setWindowTitle, {
          'title': '${item.info.title} · ${meetingTime(item.info.duration)}',
        });
      }
      if (!mounted || _generation != current) return;
      setState(() {
        _meeting = item;
        _canSummarize = speech['summary'] == true;
        _capabilities = SpeechCapabilities(
          widget.capabilities,
          Map<String, String>.from(speech['languages'] as Map),
          hasOpenAI: speech['openAI'] == true,
          localInstalled:
              (models[SpeechModel.local.name] as Map?)?['installed'] == true,
        );
        _options = RecognitionOptions.fromMap(data['recognition'] as Map);
      });
    } on PlatformException catch (error) {
      if (mounted && current == _generation) {
        setState(() => _error = error.message ?? error.code);
      }
    }
  }

  Future<void> _play({bool? play, int? position}) async {
    _timer?.cancel();
    final request = ++_playRequest;
    try {
      final result = await _channel.invokeMapMethod<String, Object>(
        MethodNames.meetingPlayback,
        {'id': _id, 'play': ?play, 'position': ?position},
      );
      if (!mounted || request != _playRequest || result == null) return;
      setState(() {
        _position = (result['position'] as int).clamp(
          0,
          _meeting!.info.duration,
        );
        _playing = result['playing'] as bool;
        _dragging = null;
      });
      if (_playing) _timer = Timer(const Duration(milliseconds: 200), _play);
    } on PlatformException catch (error) {
      if (!mounted || request != _playRequest) return;
      setState(() {
        _playing = false;
        _dragging = null;
        _error = error.message ?? error.code;
      });
    }
  }

  Future<void> _request(
    String method, [
    Map<String, Object> args = const {},
  ]) async {
    final edit = method == DartEngineMethodNames.meetingEdit;
    if (!edit && _job != null) return;
    setState(() {
      if (!edit) _job = method;
      _error = null;
    });
    try {
      await _channel.invokeMethod<void>(method, {'id': _id, ...args});
      if (mounted) await _load();
    } on PlatformException catch (error) {
      if (mounted) setState(() => _error = error.message ?? error.code);
    } finally {
      if (mounted && !edit) setState(() => _job = null);
    }
  }

  Future<void> _remove(String title) async {
    if (!await confirmMeetingRemoval(context, title) || !mounted) return;
    try {
      await _channel.invokeMethod<void>(DartEngineMethodNames.removeMeetings, {
        'id': _id,
      });
    } on PlatformException catch (error) {
      if (mounted) setState(() => _error = error.message ?? error.code);
    }
  }

  Future<void> _transcribe() async {
    await _load();
    if (!mounted) return;
    final engines = _capabilities.options
        .where(_capabilities.engines.contains)
        .toList();
    var engine = _options.engine;
    var language = _capabilities.language(engine, _options.language);
    final choice = await NativeGlassDialog.show<RecognitionOptions>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => NativeGlassDialog(
          title: const Text('转文字'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                NativeGlassDropdown<SpeechEngine>(
                  label: '识别引擎',
                  value: engine,
                  items: {
                    for (final item in _capabilities.options)
                      if (item == engine || engines.contains(item))
                        item: _capabilities.label(item),
                  },
                  onChanged: engines.isEmpty
                      ? null
                      : (value) => update(() {
                          engine = value;
                          language = _capabilities.language(value, language);
                        }),
                ),
                NativeGlassDropdown<String>(
                  label: '识别语言',
                  value: language,
                  items: _capabilities.languages(engine),
                  onChanged: engines.isEmpty
                      ? null
                      : (value) => update(() => language = value),
                ),
                if (_capabilities.unavailable(engine) case final reason?)
                  NativeGlassBanner(message: reason)
                else if (engine == SpeechEngine.openAI)
                  const GlassText.caption('声音会上传到该服务'),
                if (_meeting!.segments.isNotEmpty)
                  const GlassText.caption('重新转写将覆盖原转写，保留已有总结。'),
              ],
            ),
          ),
          actions: [
            GlassButton.text(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            GlassButton.primary(
              onPressed: !engines.contains(engine)
                  ? null
                  : () => Navigator.pop(
                      context,
                      RecognitionOptions(engine, language, _options.model),
                    ),
              child: const Text('转文字'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || choice == null) return;
    setState(() => _summary = false);
    await _request(DartEngineMethodNames.transcribeMeeting, choice.toMap());
  }

  Future<void> _export(Meeting meeting, MeetingExport format) async {
    final title = meeting.info.title.replaceAll(
      RegExp(r'[\\/:*?"<>|\x00-\x1f]'),
      '-',
    );
    try {
      if (format == MeetingExport.audio) {
        await _channel.invokeMethod<String>(MethodNames.exportMeetingAudio, {
          'id': _id,
          'suggestedName': '$title.m4a',
        });
        return;
      }
      final summary = format == MeetingExport.summary;
      final extension = format == MeetingExport.text ? 'txt' : 'md';
      await _channel.invokeMethod<String>(MethodNames.saveTextFile, {
        'suggestedName': '$title-${summary ? '总结' : '转写'}.$extension',
        'text': summary
            ? meeting.summary
            : meeting.transcript(markdown: format == MeetingExport.markdown),
      });
    } on PlatformException catch (error) {
      if (mounted) setState(() => _error = error.message ?? error.code);
    }
  }

  Widget _player(Meeting item) {
    final colors = Theme.of(context).colorScheme;
    final style = TextStyle(
      fontSize: GlassMetrics.captionFont,
      color: colors.onSurfaceVariant,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final position = _dragging ?? _position;
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 4, 24, 12),
      child: Row(
        spacing: 10,
        children: [
          GlassIconButton(
            visual: 28,
            radius: 7,
            iconSize: 16,
            material: true,
            tooltip: _playing ? '暂停' : '播放',
            icon: LineIcon(_playing ? LucideIcons.pause : LucideIcons.play),
            onPressed: () => _play(play: !_playing),
          ),
          Text(meetingTime(position), style: style),
          Expanded(
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 4,
                inactiveTrackColor: colors.onSurface.withValues(alpha: 0.1),
              ),
              child: Slider(
                value: position.toDouble(),
                max: item.info.duration.toDouble(),
                onChangeStart: (_) {
                  _timer?.cancel();
                  _playRequest++;
                },
                onChanged: (value) => setState(() => _dragging = value.round()),
                onChangeEnd: (value) => _play(position: value.round()),
              ),
            ),
          ),
          Text(meetingTime(item.info.duration), style: style),
        ],
      ),
    );
  }

  Widget _body(Meeting item, bool busy) {
    if (_summary) {
      if (item.summaryError != null || item.summary != null) {
        return SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (item.summaryError case final reason?)
                NativeGlassBanner(message: reason),
              if (item.summary case final text?)
                SelectionArea(child: MarkdownView(source: text)),
            ],
          ),
        );
      }
      if (item.summaryPending ||
          _job == DartEngineMethodNames.summarizeMeeting) {
        return const Center(child: CircularProgressIndicator());
      }
      return const GlassEmptyState(
        icon: LucideIcons.sparkles,
        title: '还没有总结',
        prefix: '点底部的「总结」生成',
      );
    }
    final parts = item.segments
        .where((part) => part.spoken || part.pending || part.error != null)
        .toList();
    if (parts.isEmpty) {
      return GlassEmptyState(
        icon: LucideIcons.fileText,
        title: item.segments.isEmpty ? '还没有转写' : '录音中未检测到人声',
        prefix: '点底部的「转文字」生成',
      );
    }
    final dark = Theme.of(context).brightness == Brightness.dark;
    final hasBanner = item.speakerError != null;
    return ListView.separated(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      itemCount: parts.length + (hasBanner ? 1 : 0),
      separatorBuilder: (_, _) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6),
        child: Divider(
          height: 0.5,
          thickness: 0.5,
          color: AppColors.hairline(dark),
        ),
      ),
      itemBuilder: (context, index) {
        if (hasBanner && index == 0) {
          return NativeGlassBanner(
            message: item.speakerError!,
            actionLabel: '重试',
            onAction: busy
                ? null
                : () => _request(DartEngineMethodNames.retrySpeakers),
          );
        }
        final part = parts[index - (hasBanner ? 1 : 0)];
        return _Segment(
          key: ValueKey((part.source, part.start)),
          segment: part,
          active: _playing && _position >= part.start && _position < part.end,
          seek: () => _play(position: part.start, play: true),
          retry: busy
              ? null
              : () => _request(DartEngineMethodNames.retryTranscript, {
                  'source': part.source.name,
                  'start': part.start,
                }),
          rename: (name) => _request(DartEngineMethodNames.meetingEdit, {
            'name': name,
            'speaker': ?part.speaker,
            'source': part.source.name,
          }),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final item = _meeting;
    if (item == null) {
      return Scaffold(
        body: Center(
          child: _error == null
              ? const CircularProgressIndicator()
              : NativeGlassBanner(message: _error!),
        ),
      );
    }
    final dark = Theme.of(context).brightness == Brightness.dark;
    final summarizing =
        item.info.status == MeetingStatus.summarizing ||
        _job == DartEngineMethodNames.summarizeMeeting;
    final transcribing = item.transcribing || _job != null && !summarizing;
    final busy = summarizing || transcribing;
    final canCopy = _summary ? item.summary?.isNotEmpty == true : item.hasText;
    return Scaffold(
      body: Column(
        children: [
          _player(item),
          NativeGlassSegments<bool>(
            value: _summary,
            options: const {false: '转写', true: '总结'},
            onChanged: (value) => setState(() => _summary = value),
          ),
          if (_error case final error?)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: NativeGlassBanner(
                message: error,
                actionLabel: '关闭',
                onAction: () => setState(() => _error = null),
              ),
            ),
          Expanded(
            child: Container(
              margin: const EdgeInsets.fromLTRB(24, 12, 24, 16),
              decoration: BoxDecoration(
                color: AppColors.face(dark),
                borderRadius: BorderRadius.circular(
                  GlassMetrics.readingFaceRadius,
                ),
                border: Border.all(color: AppColors.hairline(dark), width: 0.5),
              ),
              clipBehavior: Clip.antiAlias,
              child: SizedBox.expand(child: _body(item, busy)),
            ),
          ),
          ResultWindowBar(
            leading: [
              ResultTextButton(
                label: '转文字',
                icon: LucideIcons.fileText,
                busy: transcribing,
                onPressed: busy ? null : _transcribe,
              ),
              ResultTextButton(
                label: item.summary == null ? '总结' : '重新总结',
                icon: LucideIcons.sparkles,
                busy: summarizing,
                tooltip: _canSummarize
                    ? '转写文字会发送给总结服务'
                    : SpeechDefaults.noModel,
                onPressed: busy || !_canSummarize || !item.hasText
                    ? null
                    : () {
                        setState(() => _summary = true);
                        unawaited(
                          _request(DartEngineMethodNames.summarizeMeeting),
                        );
                      },
              ),
              ResultTextButton(
                label: '删除',
                icon: LucideIcons.trash2,
                onPressed: () => _remove(item.info.title),
              ),
            ],
            trailing: [
              ResultTextButton(
                label: '复制',
                icon: LucideIcons.copy,
                onPressed: canCopy
                    ? () => Clipboard.setData(
                        ClipboardData(
                          text: _summary ? item.summary! : item.transcript(),
                        ),
                      )
                    : null,
              ),
              ResultExport(
                actions: {
                  '音频（M4A）': () => _export(item, MeetingExport.audio),
                  '转写（Markdown）': item.hasText
                      ? () => _export(item, MeetingExport.markdown)
                      : null,
                  '转写（纯文本）': item.hasText
                      ? () => _export(item, MeetingExport.text)
                      : null,
                  '总结（Markdown）': item.summary == null
                      ? null
                      : () => _export(item, MeetingExport.summary),
                },
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Segment extends StatefulWidget {
  const _Segment({
    super.key,
    required this.segment,
    required this.active,
    required this.seek,
    required this.rename,
    required this.retry,
  });
  final TranscriptSegment segment;
  final bool active;
  final VoidCallback seek;
  final ValueChanged<String> rename;
  final VoidCallback? retry;
  @override
  State<_Segment> createState() => _SegmentState();
}

class _SegmentState extends State<_Segment> {
  bool _hover = false;
  bool _editing = false;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final colors = Theme.of(context).colorScheme;
    final accent = NativeGlassTheme.accentOf(context);
    final muted = AppColors.onSurfaceTertiary(dark);
    final item = widget.segment;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.seek,
        child: Container(
          decoration: BoxDecoration(
            color: widget.active ? accent.withValues(alpha: 0.08) : null,
            borderRadius: BorderRadius.circular(8),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 12,
            children: [
              SizedBox(
                width: 44,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    item.time,
                    style: TextStyle(
                      fontSize: GlassMetrics.captionFont,
                      color: widget.active ? accent : muted,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (_editing)
                      CallbackShortcuts(
                        bindings: {
                          const SingleActivator(
                            LogicalKeyboardKey.escape,
                          ): () =>
                              setState(() => _editing = false),
                        },
                        child: NativeGlassInputBox(
                          child: TextFormField(
                            initialValue: item.person,
                            autofocus: true,
                            maxLines: 1,
                            onFieldSubmitted: (value) {
                              final name = value.trim();
                              if (name.isNotEmpty && name != item.person) {
                                widget.rename(name);
                              }
                              setState(() => _editing = false);
                            },
                          ),
                        ),
                      )
                    else
                      MouseRegion(
                        onEnter: (_) => setState(() => _hover = true),
                        onExit: (_) => setState(() => _hover = false),
                        child: GestureDetector(
                          onTap: () => setState(() => _editing = true),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            spacing: 4,
                            children: [
                              Flexible(
                                child: Text(
                                  item.person,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: GlassMetrics.captionFont,
                                    fontWeight: FontWeight.w600,
                                    color: colors.onSurfaceVariant,
                                  ),
                                ),
                              ),
                              if (_hover)
                                LineIcon(
                                  LucideIcons.pencil,
                                  size: 12,
                                  color: muted,
                                ),
                            ],
                          ),
                        ),
                      ),
                    if (item.error case final reason?)
                      NativeGlassBanner(
                        message: reason,
                        actionLabel: '重试',
                        onAction: widget.retry,
                      )
                    else
                      Text(
                        item.text ?? '转写中…',
                        style: TextStyle(
                          fontSize: GlassMetrics.itemFont,
                          height: 22 / GlassMetrics.itemFont,
                          color: colors.onSurface,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
