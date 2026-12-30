import '../common/constants/protocol/method_names.dart';
import '../common/constants/screenshot/screenshot_enums.dart';
import '../common/constants/protocol/bridge_event_types.dart';

sealed class PlatformEvent {
  const PlatformEvent({required this.sessionId});

  final String sessionId;

  factory PlatformEvent.fromMap(Map<Object?, Object?> map) {
    final type = map['type'] as String;
    final sessionId = map['sessionId'] as String;
    switch (type) {
      case BridgeEventTypes.selectionCaptured:
        final seen = <String>{};
        return SelectionCaptured(
          sessionId: sessionId,
          text: map['text'] as String,
          gesture: map['gesture'] as String,
          readFailure: map['readFailure'] as String?,
          sourceAppName: map['sourceAppName'] as String?,
          captureId: map['captureId'] as String?,
          codes: [
            for (final item in (map['codes'] as List? ?? const []))
              if (seen.add(item['payload'] as String))
                (
                  symbology: item['symbology'] as String,
                  payload: item['payload'] as String,
                ),
          ],
          x: (map['x'] as num).toDouble(),
          y: (map['y'] as num).toDouble(),
        );
      case BridgeEventTypes.selectionInvalidated:
        return SelectionInvalidated(sessionId: sessionId);
      case BridgeEventTypes.outsidePressed:
        return OutsidePressed(sessionId: sessionId);
      case MethodNames.escapePressed:
        return EscapePressed(sessionId: sessionId);
      default:
        return UnknownBridgeEvent(sessionId: sessionId, type: type);
    }
  }
}

final class SelectionCaptured extends PlatformEvent {
  const SelectionCaptured({
    required super.sessionId,
    required this.text,
    required this.gesture,
    this.readFailure,
    required this.x,
    required this.y,
    this.sourceAppName,
    this.captureId,
    this.codes = const [],
  });

  final String text;
  final String gesture;

  final String? readFailure;
  final double x;
  final double y;

  final String? sourceAppName;
  final String? captureId;
  final List<RecognizedCode> codes;
}

final class SelectionInvalidated extends PlatformEvent {
  const SelectionInvalidated({required super.sessionId});
}

final class OutsidePressed extends PlatformEvent {
  const OutsidePressed({required super.sessionId});
}

final class EscapePressed extends PlatformEvent {
  const EscapePressed({required super.sessionId});
}

final class UnknownBridgeEvent extends PlatformEvent {
  const UnknownBridgeEvent({required super.sessionId, required this.type});

  final String type;
}
