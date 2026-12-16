import 'package:material_ui/material_ui.dart';

import '../../common/constants/style/drawing_metrics.dart';
import '../../common/constants/style/glass_metrics.dart';
import '../../common/widgets/glass/native_glass.dart';

export '../../common/widgets/color/color_picker.dart';

class StrokeWidthPicker extends StatefulWidget {
  const StrokeWidthPicker({
    super.key,
    required this.initial,
    required this.onApply,
    required this.onCancel,
  });
  final double initial;
  final ValueChanged<double> onApply;
  final VoidCallback onCancel;
  @override
  State<StrokeWidthPicker> createState() => _StrokeWidthPickerState();
}

class _StrokeWidthPickerState extends State<StrokeWidthPicker> {
  late double _value = widget.initial.roundToDouble().clamp(
    DrawingMetrics.minWidth,
    DrawingMetrics.maxWidth,
  );
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(DrawingMetrics.padding),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 200,
              child: SliderTheme(
                data: SliderTheme.of(context).copyWith(trackHeight: 2),
                child: Slider(
                  key: const Key('stroke-width-slider'),
                  min: DrawingMetrics.minWidth,
                  max: DrawingMetrics.maxWidth,
                  divisions: 19,
                  value: _value,
                  semanticFormatterCallback: (v) => '${v.round()}pt',
                  onChanged: (v) => setState(() => _value = v),
                ),
              ),
            ),
            SizedBox(width: 40, child: Text('${_value.round()}pt')),
          ],
        ),
        const SizedBox(height: GlassMetrics.space12),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            GlassButton.text(
              onPressed: widget.onCancel,
              child: const Text('取消'),
            ),
            const SizedBox(width: DrawingMetrics.gap),
            GlassButton.primary(
              buttonKey: const Key('apply-stroke-width'),
              onPressed: () => widget.onApply(_value),
              child: const Text('应用'),
            ),
          ],
        ),
      ],
    ),
  );
}
