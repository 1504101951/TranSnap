abstract final class TutorialMethods {
  static const finishTutorial = 'finishTutorial';

  static const closeTutorial = 'closeTutorial';

  static const openTutorial = 'openTutorial';

  static const setTutorialStep = 'setTutorialStep';

  static const tutorialEvent = 'tutorialEvent';

  static const tutorialTranslate = 'tutorialTranslate';

  static const tutorialShowSelectionCard = 'tutorialShowSelectionCard';
}

abstract final class TutorialSteps {
  static const titles = [
    '个性化',
    '翻译服务与语言',
    '输入翻译',
    '划词翻译',
    '截图与工具栏',
    '截图与识图翻译',
    '录制与实时翻译',
    'MCP 接入',
  ];

  static const input = 'input';

  static const selection = 'selection';

  static const ocr = 'ocr';

  static const recording = 'recording';
}

abstract final class TutorialMotionMetrics {
  static const mcpDemoAsset = 'docs/media/feature-mcp-control.gif';
  static const mcpDemoRadius = 10.0;

  static const selectSweepDuration = Duration(milliseconds: 2400);
}
