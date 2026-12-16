import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:transnap/src/common/constants/screenshot/screenshot_actions.dart';
import 'package:transnap/src/common/constants/screenshot/screenshot_enums.dart';
import 'package:transnap/src/common/constants/style/glass_metrics.dart';
import 'package:transnap/src/common/preferences/drawing_preferences.dart';
import 'package:transnap/src/common/preferences/drawing_style.dart';
import 'package:transnap/src/common/preferences/screenshot_toolbar_preferences.dart';
import 'package:transnap/src/common/utils/geometry.dart';
import 'package:transnap/src/common/widgets/feedback/toolbar_feedback.dart';
import 'package:transnap/src/screenshot/drawing/draft_annotations.dart';
import 'package:transnap/src/screenshot/editor/annotation_hits.dart';
import 'package:transnap/src/screenshot/editor/beautify.dart';
import 'package:transnap/src/screenshot/editor/crop_rules.dart';
import 'package:transnap/src/screenshot/editor/edit_document.dart';
import 'package:transnap/src/screenshot/editor/text_box_rules.dart';
import 'package:transnap/src/screenshot/recording/recording_rules.dart';
import 'package:transnap/src/screenshot/stickers/sticker_placement.dart';
import 'package:transnap/src/screenshot/toolbar/toolbar_feedback_rules.dart';
import 'package:transnap/src/screenshot/toolbar/toolbar_rules.dart';

void main() {
  const image = Size(400, 300);

  group('ToolbarFeedbackRules', () {
    test('清空消息回到隐藏状态并丢弃悬停，新消息沿用上一条的悬停状态', () {
      const hovered = ToolbarFeedbackState(
        message: '失败',
        tone: ToolbarFeedbackTone.error,
        autoDismiss: true,
        hovered: true,
      );
      expect(
        identical(
          ToolbarFeedbackRules.show(hovered, null),
          ToolbarFeedbackState.hidden,
        ),
        isTrue,
      );
      expect(ToolbarFeedbackRules.show(hovered, '再次失败').hovered, isTrue);
    });

    test('错误提示悬停或不自动消失时不计时，其余按语气选择时长', () {
      final error = ToolbarFeedbackRules.show(
        ToolbarFeedbackState.hidden,
        '失败',
        tone: ToolbarFeedbackTone.error,
      );
      expect(
        ToolbarFeedbackRules.dismissAfter(error),
        GlassMetrics.errorFeedbackDuration,
      );
      expect(
        ToolbarFeedbackRules.dismissAfter(
          ToolbarFeedbackRules.hover(error, true),
        ),
        isNull,
      );
      expect(
        ToolbarFeedbackRules.dismissAfter(
          ToolbarFeedbackRules.show(error, '常驻', autoDismiss: false),
        ),
        isNull,
      );
      final success = ToolbarFeedbackRules.show(
        ToolbarFeedbackRules.hover(ToolbarFeedbackState.hidden, true),
        '已复制',
        tone: ToolbarFeedbackTone.success,
      );
      expect(
        ToolbarFeedbackRules.dismissAfter(success),
        GlassMetrics.feedbackDuration,
      );
    });
  });

  group('CropRules', () {
    test('拖出的选区短边小于 8 倍像素比时不提交，恰好等于时提交', () {
      expect(
        CropRules.committedSelection(
          Offset.zero,
          const Offset(15.9, 40),
          ratio: null,
          image: image,
          pixelRatio: 2,
        ),
        isNull,
      );
      expect(
        CropRules.committedSelection(
          Offset.zero,
          const Offset(16, 16),
          ratio: null,
          image: image,
          pixelRatio: 2,
        ),
        const Rect.fromLTWH(0, 0, 16, 16),
      );
    });

    test('方向键移动选区不越出图片，调整大小时不小于最小边长', () {
      const crop = Rect.fromLTWH(395, 0, 5, 300);
      expect(
        CropRules.nudge(
          const Rect.fromLTWH(390, 290, 10, 10),
          const Offset(1, 1),
          large: true,
          resize: false,
          ratio: null,
          image: image,
        ),
        const Rect.fromLTWH(390, 290, 10, 10),
      );
      expect(
        CropRules.nudge(
          const Rect.fromLTWH(0, 0, 10, 10),
          const Offset(-1, 0),
          large: true,
          resize: true,
          ratio: null,
          image: image,
        ),
        const Rect.fromLTWH(0, 0, 8, 10),
      );
      expect(
        CropRules.nudge(
          crop,
          const Offset(1, 0),
          large: false,
          resize: false,
          ratio: null,
          image: image,
        ).left,
        395,
      );
    });

    test('点击落在选区外扩 4 倍像素比的范围内才选中选区', () {
      const crop = Rect.fromLTWH(100, 100, 50, 50);
      expect(CropRules.tapSelects(crop, const Offset(96.5, 120), 1), isTrue);
      expect(CropRules.tapSelects(crop, const Offset(95.5, 120), 1), isFalse);
    });
  });

  group('TextBoxRules', () {
    test('字号步进在列表两端停止，当前字号不在列表时从第二档起算；就近取档等距时取较大一档', () {
      expect(TextBoxRules.steppedFont(14, -1), isNull);
      expect(TextBoxRules.steppedFont(48, 1), isNull);
      expect(TextBoxRules.steppedFont(20, 1), 24);
      expect(TextBoxRules.nearestVisualFont(20.9), 18);
      expect(TextBoxRules.nearestVisualFont(21), 24);
    });

    test('拖动宽度小于最小文本框宽度视为点击放置', () {
      expect(
        TextBoxRules.isClickPlacement(const Rect.fromLTWH(0, 0, 47.9, 1), 2),
        isTrue,
      );
      expect(
        TextBoxRules.isClickPlacement(const Rect.fromLTWH(0, 0, 48, 1), 2),
        isFalse,
      );
    });

    test('新文本框靠近右边缘时左移，宽度不小于最小宽度', () {
      final box = TextBoxRules.newBox(
        const Offset(399, 10),
        image: image,
        pixelRatio: 1,
        imageFont: 18,
      );
      expect(box.left, image.width - ScreenshotDefaults.textBoxMinWidth);
      expect(box.width, ScreenshotDefaults.textBoxMinWidth);
    });
  });

  group('AnnotationHits', () {
    final outline = EditAnnotation(
      id: 'outline',
      kind: AnnotationKind.rectangle,
      bounds: Rect.fromLTWH(100, 100, 100, 100),
    );

    test('线框矩形只在描边附近命中，内部不命中', () {
      expect(
        AnnotationHits.shape(
          [outline],
          const Offset(103, 150),
          1,
        )?.annotation.id,
        'outline',
      );
      expect(
        AnnotationHits.shape([outline], const Offset(150, 150), 1),
        isNull,
      );
    });

    test('文字命中外扩 4 像素，重叠时取最上层', () {
      final lower = EditAnnotation(
        id: 'lower',
        kind: AnnotationKind.text,
        bounds: Rect.fromLTWH(0, 0, 50, 20),
      );
      final upper = EditAnnotation(
        id: 'upper',
        kind: AnnotationKind.text,
        bounds: Rect.fromLTWH(10, 0, 50, 20),
      );
      expect(
        AnnotationHits.text([lower, upper], const Offset(20, 10))?.id,
        'upper',
      );
      expect(AnnotationHits.text([lower], const Offset(53.5, 10))?.id, 'lower');
      expect(AnnotationHits.text([lower], const Offset(54.5, 10)), isNull);
    });
  });

  group('RecordingRules', () {
    test('区域录制向下取整选区并携带延时，实时翻译与长截图不带延时', () {
      final region = RecordingRules.prepareArguments(
        id: 1,
        kind: CaptureTarget.region,
        scrolling: false,
        live: false,
        delay: 3,
        application: null,
        crop: const Rect.fromLTWH(1.7, 2.2, 10.9, 20.5),
      );
      expect(region, {
        'id': 1,
        'kind': 'region',
        'scrolling': false,
        'live': false,
        'delay': 3,
        'x': 1.0,
        'y': 2.0,
        'width': 10.0,
        'height': 20.0,
      });
      final live = RecordingRules.prepareArguments(
        id: 1,
        kind: CaptureTarget.application,
        scrolling: false,
        live: true,
        delay: 3,
        application: {'applicationID': 'app'},
        crop: Rect.zero,
      );
      expect(live.containsKey('delay'), isFalse);
      expect(live['applicationID'], 'app');
    });

    test('窗口框按截图像素比缩放并扣除截图所在屏幕原点', () {
      expect(
        RecordingRules.windows(
          {
            'width': 800,
            'displayWidth': 400,
            'captureDisplayX': 100,
            'captureDisplayY': 50,
          },
          {
            'windows': [
              {'x': 110, 'y': 60, 'width': 20, 'height': 10},
            ],
          },
        ),
        [const Rect.fromLTWH(20, 20, 40, 20)],
      );
    });

    test('200% 主屏预览跨到左侧 125% 显示器时按物理坐标定位窗口', () {
      expect(
        RecordingRules.windows(
          {
            'width': 2000,
            'displayWidth': 1600,
            'captureDisplayX': -1600,
            'captureDisplayY': -80,
          },
          {
            'sourceScale': 2,
            'windows': [
              {'x': -128, 'y': 0, 'width': 480, 'height': 100},
            ],
          },
        ),
        [const Rect.fromLTWH(1744, 100, 960, 200)],
      );
    });

    test('窗口目标未选应用或应用列表加载中时不能开始录制', () {
      expect(
        RecordingRules.canStart(
          target: CaptureTarget.application,
          application: null,
          loadingApplications: false,
        ),
        isFalse,
      );
      expect(
        RecordingRules.canStart(
          target: CaptureTarget.region,
          application: null,
          loadingApplications: true,
        ),
        isFalse,
      );
      expect(
        RecordingRules.canStart(
          target: CaptureTarget.region,
          application: null,
          loadingApplications: false,
        ),
        isTrue,
      );
    });
  });

  group('ToolbarRules', () {
    test('展开行优先决定激活按钮，否则取当前工具', () {
      expect(
        ToolbarRules.activeId(ToolbarExpandedRow.ratio, ScreenshotTool.text),
        ScreenshotActions.ratio,
      );
      expect(
        ToolbarRules.activeId(null, ScreenshotTool.text),
        ScreenshotActions.text,
      );
    });

    test('属性托盘关闭且其按钮不在工具栏中时保留收起动画，减少动态效果时不保留', () {
      final toolbar = ScreenshotToolbarPreferences();
      const open = (parent: 'p', kind: 'attributes', cells: ['orphan']);
      const previous = (closing: null, open: open, lastActiveId: 'p');
      ToolbarTrays sync({required bool reduced}) => ToolbarRules.syncTrays(
        previous,
        reduced: reduced,
        active: 'p',
        group: null,
        children: const [],
        attributes: const [],
        hasStrips: false,
        toolbar: toolbar,
      );
      expect(sync(reduced: false).closing, open);
      expect(sync(reduced: true).closing, isNull);
    });
  });

  group('DraftAnnotations', () {
    test('零长度箭头与不足一像素宽的矩形都丢弃', () {
      final arrow = EditAnnotation(
        id: 'preview',
        kind: AnnotationKind.arrow,
        start: Offset.zero,
        end: Offset.zero,
        bounds: Rect.zero,
      );
      final thin = EditAnnotation(
        id: 'preview',
        kind: AnnotationKind.rectangle,
        bounds: Rect.fromLTWH(0, 0, 0.9, 30),
      );
      expect(DraftAnnotations.isEmpty(arrow), isTrue);
      expect(DraftAnnotations.isEmpty(thin), isTrue);
    });

    test('圆形草稿取短边为正方形，线宽按像素比放大', () {
      final drawing = DrawingPreferences().copyWith(shape: ShapeVariant.circle);
      final draft = DraftAnnotations.draft(
        ScreenshotTool.rect,
        Offset.zero,
        const Offset(40, 10),
        drawing: drawing,
        style: const DrawingStyle(strokeWidth: 3),
        textStyle: const DrawingStyle(),
        imageFont: 18,
        pixelRatio: 2,
        strokePoints: const [],
        strokeBounds: Rect.zero,
      )!;
      expect(draft.bounds, const Rect.fromLTWH(0, 0, 10, 10));
      expect(draft.strokeWidth, 6);
    });
  });

  group('StickerPlacement', () {
    test('贴纸按像素比放大后等比缩小到选区内并居中', () {
      expect(
        StickerPlacement.bounds(
          const Rect.fromLTWH(0, 0, 100, 50),
          const Size(100, 100),
          2,
        ),
        const Rect.fromLTWH(25, 0, 50, 50),
      );
    });

    test('有美化背景时贴纸可拖到内边距范围，否则限制在整张图片', () {
      const crop = Rect.fromLTWH(10, 10, 100, 100);
      expect(
        StickerPlacement.area(
          beautify: const BeautifyStyle(
            background: (color: Color(0xFF000000), gradient: null),
            padding: 20,
          ),
          crop: crop,
          image: image,
          pixelRatio: 2,
        ),
        crop.inflate(40),
      );
      expect(
        StickerPlacement.area(
          beautify: null,
          crop: crop,
          image: image,
          pixelRatio: 2,
        ),
        Offset.zero & image,
      );
    });
  });

  group('CropRules & ratioRect 边界保护', () {
    test('右边缘狭窄合法选区与极小图像在调整和移动时不会抛出 clamp 异常', () {
      const hd = Size(1920, 1080);
      const edgeCrop = Rect.fromLTWH(1915, 100, 5, 100);
      final resized = CropRules.nudge(
        edgeCrop,
        const Offset(1, 0),
        large: false,
        resize: true,
        ratio: null,
        image: hd,
      );
      expect(resized.left, 1915);
      expect(resized.right, 1920);
      expect(resized.width, 5);

      const tinyImage = Size(4, 4);
      const tinyCrop = Rect.fromLTWH(0, 0, 4, 4);
      final tinyResized = CropRules.nudge(
        tinyCrop,
        const Offset(-1, -1),
        large: false,
        resize: true,
        ratio: null,
        image: tinyImage,
      );
      expect(tinyResized, const Rect.fromLTWH(0, 0, 4, 4));

      const oversized = Rect.fromLTWH(0, 0, 10, 10);
      final moved = CropRules.nudge(
        oversized,
        const Offset(2, 2),
        large: false,
        resize: false,
        ratio: null,
        image: tinyImage,
      );
      expect(moved.topLeft, Offset.zero);
    });

    test('ratioRect 在 anchor 超出图像边界时夹紧坐标并保证非负尺寸', () {
      final result = ratioRect(
        anchor: const Offset(500, 350),
        toward: const Offset(600, 420),
        ratio: 16 / 9,
        byHeight: false,
        bounds: const Size(400, 300),
        minSide: 8,
      );
      expect(result.width, greaterThanOrEqualTo(0));
      expect(result.height, greaterThanOrEqualTo(0));
      expect(result.right, lessThanOrEqualTo(400));
      expect(result.bottom, lessThanOrEqualTo(300));
    });
  });
}
