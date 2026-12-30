abstract final class TutorialMethods {
  static const finishTutorial = 'finishTutorial';

  static const closeTutorial = 'closeTutorial';

  static const openTutorial = 'openTutorial';

  static const setTutorialStep = 'setTutorialStep';

  static const tutorialEvent = 'tutorialEvent';

  static const tutorialTranslate = 'tutorialTranslate';

  static const tutorialShowSelectionCard = 'tutorialShowSelectionCard';
}

enum TutorialStep {
  selection('划词翻译', usesHost: true),
  services('翻译服务与语言'),
  input('输入翻译', usesHost: true),
  toolbar('截图与工具栏'),
  ocr('截图与识图翻译', usesHost: true),
  recording('录制与实时翻译', usesHost: true),
  personalization('个性化'),
  mcp('MCP 接入');

  const TutorialStep(this.title, {this.usesHost = false});

  final String title;
  final bool usesHost;
}

abstract final class TutorialMotionMetrics {
  static const selectSweepDuration = Duration(milliseconds: 2400);
}
