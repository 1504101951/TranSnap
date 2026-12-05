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
  static const input = 'input';

  static const selection = 'selection';

  static const ocr = 'ocr';

  static const recording = 'recording';
}

abstract final class TutorialMotionMetrics {
  static const selectSweepDuration = Duration(milliseconds: 2400);
}
