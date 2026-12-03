import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:transnap/src/common/constants/protocol/error_codes.dart';
import 'package:transnap/src/settings/settings_autosave.dart';

void main() {
  test('保存期间又有编辑时，旧编辑代的保存结果只更新修订号，不清除未保存标记', () {
    final first = AutosaveRules.edited(const AutosaveState());
    final saving = AutosaveRules.saveStarted(first);
    final editedAgain = AutosaveRules.edited(saving);
    final stale = AutosaveRules.saved(
      editedAgain,
      revision: 5,
      generation: first.editGeneration,
    );
    expect(stale.revision, 5);
    expect(stale.dirty, isTrue);
    final current = AutosaveRules.saved(
      stale,
      revision: 6,
      generation: stale.editGeneration,
    );
    expect(current.dirty, isFalse);
    expect(AutosaveRules.saveFinished(current).settled, isTrue);
  });

  test('冲突错误标记冲突且保留冲突消息；其他错误只标记失败并给出兜底文案', () {
    final dirty = AutosaveRules.edited(const AutosaveState());
    final conflict = AutosaveRules.saveFailed(
      dirty,
      PlatformException(code: ErrorCodes.settingsConflict, message: '冲突'),
    );
    expect(conflict.conflicted, isTrue);
    expect(conflict.message, '冲突');
    expect(AutosaveRules.canSave(conflict, adjusting: false), isFalse);
    expect(
      AutosaveRules.saved(conflict, revision: 1, generation: 1).message,
      '冲突',
    );
    final other = AutosaveRules.saveFailed(dirty, StateError('x'));
    expect(other.conflicted, isFalse);
    expect(other.retryable, isTrue);
    expect(other.message, '自动保存失败，请重试。');
  });

  test('加载结果：修订号更旧时忽略，有未保存编辑且修订号变化时冲突，修订号相同时忽略', () {
    const clean = AutosaveState(revision: 3);
    expect(AutosaveRules.loadDecision(clean, 2), AutosaveLoad.ignore);
    expect(AutosaveRules.loadDecision(clean, 3), AutosaveLoad.apply);
    final dirty = AutosaveRules.edited(clean);
    expect(AutosaveRules.loadDecision(dirty, 3), AutosaveLoad.ignore);
    expect(AutosaveRules.loadDecision(dirty, 4), AutosaveLoad.conflict);
    expect(
      AutosaveRules.remoteConflict(dirty).message,
      AutosaveRules.remoteChangeMessage,
    );
  });

  test('调整透明度期间暂停保存；切换子页只在无未保存编辑且无冲突时清除消息', () {
    final dirty = AutosaveRules.edited(const AutosaveState());
    expect(AutosaveRules.canSave(dirty, adjusting: true), isFalse);
    final failed = AutosaveRules.report(dirty, '失败');
    expect(AutosaveRules.pageOpened(failed).message, '失败');
    final clean = AutosaveRules.report(const AutosaveState(), '提示');
    expect(AutosaveRules.pageOpened(clean).message, isNull);
    expect(AutosaveRules.pageOpened(clean).failed, isFalse);
  });

  test('横幅：保存中不显示普通消息，但冲突与可重试失败始终显示', () {
    final message = AutosaveRules.report(
      const AutosaveState(saving: true),
      '提示',
      failed: false,
    );
    expect(message.showsBanner, isFalse);
    expect(AutosaveRules.saveFinished(message).showsBanner, isTrue);
    final retry = AutosaveRules.saveFailed(
      AutosaveRules.saveStarted(AutosaveRules.edited(const AutosaveState())),
      StateError('x'),
    );
    expect(retry.showsBanner, isTrue);
  });
}
