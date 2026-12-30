import '../../common/constants/style/glass_metrics.dart';
import '../../common/widgets/feedback/toolbar_feedback.dart';

final class ToolbarFeedbackState {
  const ToolbarFeedbackState({
    this.message,
    this.tone = ToolbarFeedbackTone.neutral,
    this.autoDismiss = false,
    this.awaitsRepeat = false,
    this.hovered = false,
  });

  static const hidden = ToolbarFeedbackState();

  final String? message;
  final ToolbarFeedbackTone tone;
  final bool autoDismiss;
  final bool awaitsRepeat;
  final bool hovered;

  bool get failed => tone == ToolbarFeedbackTone.error;
}

abstract final class ToolbarFeedbackRules {
  static ToolbarFeedbackState show(
    ToolbarFeedbackState previous,
    String? message, {
    ToolbarFeedbackTone tone = ToolbarFeedbackTone.neutral,
    bool autoDismiss = true,
    bool awaitsRepeat = false,
  }) => message == null
      ? ToolbarFeedbackState.hidden
      : ToolbarFeedbackState(
          message: message,
          tone: tone,
          autoDismiss: autoDismiss,
          awaitsRepeat: awaitsRepeat,
          hovered: previous.hovered,
        );

  static ToolbarFeedbackState hover(ToolbarFeedbackState state, bool hovered) =>
      ToolbarFeedbackState(
        message: state.message,
        tone: state.tone,
        autoDismiss: state.autoDismiss,
        awaitsRepeat: state.awaitsRepeat,
        hovered: hovered,
      );

  static Duration? dismissAfter(ToolbarFeedbackState state) {
    if (state.message == null ||
        !state.autoDismiss ||
        (state.failed && state.hovered)) {
      return null;
    }
    return state.failed || state.awaitsRepeat
        ? GlassMetrics.errorFeedbackDuration
        : GlassMetrics.feedbackDuration;
  }
}
