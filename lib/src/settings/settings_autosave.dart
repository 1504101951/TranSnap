import 'package:flutter/services.dart';

import '../common/constants/protocol/error_codes.dart';

enum AutosaveLoad { ignore, conflict, apply }

final class AutosaveState {
  const AutosaveState({
    this.saving = false,
    this.dirty = false,
    this.conflicted = false,
    this.failed = false,
    this.message,
    this.revision = 0,
    this.editGeneration = 0,
  });

  final bool saving;
  final bool dirty;
  final bool conflicted;
  final bool failed;
  final String? message;
  final int revision;
  final int editGeneration;

  bool get settled => !dirty && !conflicted;
  bool get retryable => failed && dirty;
  bool get showsBanner =>
      conflicted || retryable || (message != null && !saving);

  AutosaveState _with({
    bool? saving,
    bool? dirty,
    bool? conflicted,
    bool? failed,
    String? Function()? message,
    int? revision,
    int? editGeneration,
  }) => AutosaveState(
    saving: saving ?? this.saving,
    dirty: dirty ?? this.dirty,
    conflicted: conflicted ?? this.conflicted,
    failed: failed ?? this.failed,
    message: message == null ? this.message : message(),
    revision: revision ?? this.revision,
    editGeneration: editGeneration ?? this.editGeneration,
  );
}

abstract final class AutosaveRules {
  static const remoteChangeMessage = '设置已在菜单中更新。重新加载将放弃当前未保存的编辑。';

  static AutosaveState edited(AutosaveState state) =>
      state._with(dirty: true, editGeneration: state.editGeneration + 1);

  static bool canSave(AutosaveState state, {required bool adjusting}) =>
      state.dirty && !state.conflicted && !adjusting;

  static AutosaveState saveStarted(AutosaveState state) =>
      state._with(saving: true, failed: false, message: () => null);

  static AutosaveState saved(
    AutosaveState state, {
    required int revision,
    required int generation,
  }) => state._with(
    revision: revision,
    dirty: generation == state.editGeneration ? false : null,
    message: state.conflicted ? null : () => null,
  );

  static AutosaveState saveFailed(AutosaveState state, Object error) =>
      state._with(
        conflicted:
            error is PlatformException &&
                error.code == ErrorCodes.settingsConflict
            ? true
            : null,
        message: () => switch (error) {
          PlatformException(:final message) => message,
          FormatException(:final message) => message,
          _ => '自动保存失败，请重试。',
        },
        failed: true,
      );

  static AutosaveState saveFinished(AutosaveState state) =>
      state._with(saving: false);

  static AutosaveLoad loadDecision(AutosaveState state, int revision) {
    if (revision < state.revision) return AutosaveLoad.ignore;
    if (!state.dirty) return AutosaveLoad.apply;
    return revision == state.revision
        ? AutosaveLoad.ignore
        : AutosaveLoad.conflict;
  }

  static AutosaveState remoteConflict(AutosaveState state) => state._with(
    conflicted: true,
    failed: true,
    message: () => remoteChangeMessage,
  );

  static AutosaveState loaded(
    AutosaveState state, {
    required int revision,
    required String? error,
  }) => state._with(
    revision: revision,
    conflicted: false,
    message: () => error,
    failed: error != null,
  );

  static AutosaveState report(
    AutosaveState state,
    String? message, {
    bool failed = true,
  }) => state._with(message: () => message, failed: failed);

  static AutosaveState cleared(AutosaveState state) =>
      state._with(message: () => null, failed: false);

  static AutosaveState pageOpened(AutosaveState state) =>
      state.settled ? cleared(state) : state;

  static AutosaveState discardEdits(AutosaveState state) =>
      state._with(dirty: false);

  static AutosaveState restoreDirty(AutosaveState state, bool dirty) =>
      state._with(dirty: dirty);
}
