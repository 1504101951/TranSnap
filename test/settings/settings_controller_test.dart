import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:transnap/src/common/constants/protocol/channel_names.dart';
import 'package:transnap/src/common/constants/protocol/error_codes.dart';
import 'package:transnap/src/common/constants/protocol/method_names.dart';
import 'package:transnap/src/common/ports/service_verifier.dart';
import 'package:transnap/src/common/preferences/service_config.dart';
import 'package:transnap/src/common/preferences/language_direction.dart';
import 'package:transnap/src/common/constants/protocol/preference_keys.dart';
import 'package:transnap/src/common/constants/screenshot/screenshot_enums.dart';
import 'package:transnap/src/platform/settings_platform.dart';
import 'package:transnap/src/common/preferences/app_settings.dart';
import 'package:transnap/src/settings/settings_controller.dart';
import 'package:transnap/src/translation/providers/service_verifier.dart';

import '../support/mock_channel.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late File saved;
  late SettingsController controller;

  setUp(() {
    directory = Directory.systemTemp.createTempSync('settings-controller-');
    saved = File('${directory.path}/preferences/settings.json');
    saved.parent.createSync();
    controller = SettingsController(
      initial: AppSettings(primaryLanguage: 'zh-CN'),
      platform: _FileSettingsPlatform(saved),
      onSaved: (_) {},
    );
  });
  tearDown(() => directory.deleteSync(recursive: true));

  test('外部草稿、协议快照和通知接收方不能绕过提交修改有效配置', () async {
    final initial = AppSettings(
      primaryLanguage: 'zh-CN',
      excludedApps: {'com.example.editor': '编辑器'},
    );
    controller = SettingsController(
      initial: initial,
      platform: _FileSettingsPlatform(saved),
      onSaved: (published) {
        published.primaryLanguage = 'ja';
        published.excludedApps.clear();
      },
    );
    initial.primaryLanguage = 'en';
    initial.excludedApps.clear();
    final draft = controller.current;
    draft.automatic = true;
    draft.excludedApps.clear();
    final snapshot = await controller.handle(
      const MethodCall(DartEngineMethodNames.getSettings),
    ) as Map;
    (snapshot[PreferenceKeys.excludedApps] as Map).clear();

    expect(controller.current.primaryLanguage, 'zh-CN');
    expect(controller.current.automatic, isFalse);
    expect(controller.current.excludedApps, {'com.example.editor': '编辑器'});
    expect(snapshot['revision'], 0);
    expect(saved.existsSync(), isFalse);

    final committed = await controller.handle(
      MethodCall(MethodNames.saveRecordingOptions, {
        PreferenceKeys.recordingDelay: 5,
        PreferenceKeys.recordingClickEffectEnabled: true,
      }),
    ) as Map;
    expect(committed['revision'], 1);
    expect(controller.current.recordingDelay, 5);
    expect(controller.current.primaryLanguage, 'zh-CN');
    expect(controller.current.excludedApps, {'com.example.editor': '编辑器'});
    final persisted = jsonDecode(saved.readAsStringSync()) as Map;
    expect(persisted[PreferenceKeys.primaryLanguage], 'zh-CN');
    expect(persisted[PreferenceKeys.excludedApps], {
      'com.example.editor': '编辑器',
    });
  });

  test('录制选项：截图工具栏保存延时与点击特效开关，样式与其他设置保持不变，非法延时不提交（#129、#143）', () async {
    final committed = await controller.handle(
      MethodCall(MethodNames.saveRecordingOptions, {
        PreferenceKeys.recordingDelay: 5,
        PreferenceKeys.recordingClickEffectEnabled: true,
      }),
    ) as Map;
    expect(committed['revision'], 1);
    expect(controller.current.recordingDelay, 5);
    expect(controller.current.recordingClickEffectEnabled, isTrue);
    expect(
      controller.current.recordingClickEffect,
      RecordingClickEffect.optical,
    );
    expect(controller.current.primaryLanguage, 'zh-CN');
    await expectLater(
      controller.handle(
        MethodCall(MethodNames.saveRecordingOptions, {
          PreferenceKeys.recordingDelay: 4,
          PreferenceKeys.recordingClickEffectEnabled: false,
        }),
      ),
      throwsFormatException,
    );
    expect(controller.current.recordingDelay, 5);
    expect(controller.current.recordingClickEffectEnabled, isTrue);
  });

  test('全局快捷键与截图工具栏格位相同时保存成功并写入同一修订', () async {
    final toolbarSlot = {
      ...controller.current.toMap(),
      'revision': 0,
      PreferenceKeys.shortcut: {
        'key': 'Digit1',
        'modifiers': ['meta'],
        'label': '1',
      },
    };
    final committed = await controller.handle(
      MethodCall(DartEngineMethodNames.saveSettings, toolbarSlot),
    ) as Map;
    expect(committed['revision'], 1);
    expect(controller.current.shortcut?.key, 'Digit1');
    expect(
      AppSettings.fromMap(jsonDecode(saved.readAsStringSync()) as Map)
          .shortcut
          ?.key,
      'Digit1',
    );
  });

  test('保存服务凭据后，设置快照只列出服务 ID，不含凭据内容', () async {
    final service = ServiceConfig(
      id: 'model',
      kind: 'openai',
      name: 'Test',
      baseUrl: 'https://example.com/v1',
      model: 'test-model',
    );
    final draft = controller.current..services.add(service);
    final committed = await controller.handle(
      MethodCall(DartEngineMethodNames.saveSettings, {
        ...draft.toMap(),
        'revision': 0,
        'credentials': {
          service.id: {'apiKey': 'private-key'},
        },
      }),
    ) as Map;
    final reloaded = await controller.handle(
      const MethodCall(DartEngineMethodNames.getSettings),
    ) as Map;
    for (final snapshot in [committed, reloaded]) {
      expect(snapshot[MethodNames.credentialIds], [service.id]);
      expect(jsonEncode(snapshot), isNot(contains('private-key')));
    }
    expect(saved.readAsStringSync(), isNot(contains('private-key')));
  });

  test('凭据索引文件不可读时提交仍返回新修订，恢复后下一次保存继续成功', () async {
    final index = File('${directory.path}/credential-ids');
    controller = SettingsController(
      initial: AppSettings(primaryLanguage: 'zh-CN'),
      platform: _FileSettingsPlatform(saved, index: index),
      onSaved: (_) {},
    );
    final first = await controller.handle(
      MethodCall(DartEngineMethodNames.saveSettings, {
        ...controller.current.toMap(),
        'revision': 0,
        PreferenceKeys.automatic: false,
      }),
    ) as Map;
    expect(first['revision'], 1);
    expect(first['error'], contains('凭据状态'));
    expect(first.containsKey(MethodNames.credentialIds), isFalse);
    expect(
      jsonDecode(await saved.readAsString())[PreferenceKeys.automatic],
      isFalse,
    );
    await index.writeAsString('');
    final second = await controller.handle(
      MethodCall(DartEngineMethodNames.saveSettings, {
        ...controller.current.toMap(),
        'revision': first['revision'],
        PreferenceKeys.automatic: true,
      }),
    ) as Map;
    expect(second['revision'], 2);
    expect(second['error'], isNull);
    expect(second[MethodNames.credentialIds], isEmpty);
    expect(controller.current.automatic, isTrue);
  });

  test('检查期间可保存语言变化，旧语言结果失效，未保存的服务草稿仍可用', () async {
    final pending = _PendingVerifier();
    controller = SettingsController(
      initial: AppSettings(primaryLanguage: 'zh-CN'),
      platform: _FileSettingsPlatform(saved),
      onSaved: (_) {},
      verifier: pending,
    );
    final service = controller.handle(
      const MethodCall(DartEngineMethodNames.testService, {
        'config': {
          'id': 'api',
          'kind': 'openai',
          'name': 'model',
          'baseUrl': 'https://example.org',
          'model': 'example',
        },
        'credentials': <String, String>{},
      }),
    );
    final packs = controller.handle(
      const MethodCall(DartEngineMethodNames.checkSystemTranslation),
    );
    final updated =
        await controller
                .handle(
                  MethodCall(DartEngineMethodNames.saveSettings, {
                    ...controller.current.toMap(),
                    'revision': 0,
                    PreferenceKeys.primaryLanguage: 'ja',
                  }),
                )
                .timeout(const Duration(seconds: 2))
            as Map;
    expect(updated['revision'], 1);
    expect(controller.current.primaryLanguage, 'ja');
    final current = controller.handle(
      const MethodCall(DartEngineMethodNames.checkSystemTranslation),
    );
    expect(await current, 'ja');
    pending.result.complete('旧配置的结果');
    expect(await packs, isNull);
    expect(await service, '旧配置的结果');
  });

  for (final change in ['其他设置', '模型变更', '服务删除']) {
    test('连接测试期间保存$change，仅被测服务配置变化时丢弃结果', () async {
      const config = ServiceConfig(
        id: 'api',
        kind: 'openai',
        name: 'model',
        baseUrl: 'https://example.org',
        model: 'before',
      );
      final pending = _PendingVerifier();
      controller = SettingsController(
        initial: AppSettings(primaryLanguage: 'zh-CN', services: [config]),
        platform: _FileSettingsPlatform(saved),
        onSaved: (_) {},
        verifier: pending,
      );
      final service = controller.handle(
        MethodCall(DartEngineMethodNames.testService, {
          'config': {...config.toMap(), 'model': 'draft'},
          'credentials': <String, String>{},
        }),
      );
      await controller
          .handle(
            MethodCall(DartEngineMethodNames.saveSettings, {
              ...controller.current.toMap(),
              'revision': 0,
              PreferenceKeys.automatic: false,
              PreferenceKeys.services: [
                if (change != '服务删除')
                  {...config.toMap(), if (change == '模型变更') 'model': 'after'},
              ],
            }),
          )
          .timeout(const Duration(seconds: 2));
      pending.result.complete('测试成功');
      expect(await service, change == '其他设置' ? '测试成功' : null);
    });
  }

  test('存储目录不可用时不发布配置，修复目录后下一次提交成功', () async {
    saved.parent.deleteSync();
    final obstruction = File(saved.parent.path)..writeAsStringSync('occupied');
    await expectLater(
      controller.handle(
        MethodCall(MethodNames.saveRecordingOptions, {
          PreferenceKeys.recordingDelay: 5,
          PreferenceKeys.recordingClickEffectEnabled: true,
        }),
      ),
      throwsA(isA<FileSystemException>()),
    );
    expect(controller.current.recordingDelay, 0);
    final failed = await controller.handle(
      const MethodCall(DartEngineMethodNames.getSettings),
    ) as Map;
    expect(failed['revision'], 0);
    expect(saved.existsSync(), isFalse);

    obstruction.deleteSync();
    saved.parent.createSync();
    final recovered = await controller.handle(
      MethodCall(MethodNames.saveRecordingOptions, {
        PreferenceKeys.recordingDelay: 5,
        PreferenceKeys.recordingClickEffectEnabled: true,
      }),
    ) as Map;
    expect(recovered['revision'], 1);
    expect(controller.current.recordingDelay, 5);
    expect(
      jsonDecode(saved.readAsStringSync())[PreferenceKeys.recordingDelay],
      5,
    );
  });

  test('同一修订的并发草稿只接受首个提交，过期草稿不覆盖系统文件', () async {
    final first = controller.handle(
      MethodCall(DartEngineMethodNames.saveSettings, {
        ...controller.current.toMap(),
        'revision': 0,
        PreferenceKeys.gifFramesPerSecond: 24,
      }),
    );
    final conflict = expectLater(
      controller.handle(
        MethodCall(DartEngineMethodNames.saveSettings, {
          ...controller.current.toMap(),
          'revision': 0,
          PreferenceKeys.gifFramesPerSecond: 20,
        }),
      ),
      throwsA(
        isA<PlatformException>().having(
          (error) => error.code,
          'code',
          ErrorCodes.settingsConflict,
        ),
      ),
    );
    expect((await first as Map)['revision'], 1);
    await conflict;
    expect(controller.current.gifFramesPerSecond, 24);
    expect(
      jsonDecode(saved.readAsStringSync())[PreferenceKeys.gifFramesPerSecond],
      24,
    );
  });

  test('连续提交按顺序读取最新状态，失败校验不占用修订', () async {
    final changes = await Future.wait([
      controller.handle(
        MethodCall(MethodNames.saveRecordingOptions, {
          PreferenceKeys.recordingDelay: 5,
          PreferenceKeys.recordingClickEffectEnabled: true,
        }),
      ),
      controller.handle(
        const MethodCall(DartEngineMethodNames.selectFontSet, 'bookish'),
      ),
    ]);
    expect((changes[0] as Map)[PreferenceKeys.recordingDelay], 5);
    expect((changes[1] as Map)[PreferenceKeys.recordingDelay], 5);
    expect((changes[1] as Map)[PreferenceKeys.fontSet], 'bookish');
    expect((changes[1] as Map)['revision'], 2);

    await expectLater(
      controller.handle(
        MethodCall(DartEngineMethodNames.saveSettings, {
          ...controller.current.toMap(),
          'revision': 2,
          PreferenceKeys.gifFramesPerSecond: 31,
        }),
      ),
      throwsA(
        isA<PlatformException>().having(
          (error) => error.code,
          'code',
          ErrorCodes.invalidSettings,
        ),
      ),
    );
    final next = await controller.handle(
      MethodCall(DartEngineMethodNames.saveSettings, {
        ...controller.current.toMap(),
        'revision': 2,
        PreferenceKeys.gifFramesPerSecond: 30,
      }),
    ) as Map;
    expect(next['revision'], 3);
    expect(controller.current.gifFramesPerSecond, 30);
  });

  group('系统翻译语言包检查', () {
    const methods = MethodChannel(ChannelNames.platform);

    void nativeStatuses(Map<String, String> statuses) {
      mockChannel(methods, (call) async {
        final pairs = (call.arguments as Map)['pairs'] as List;
        return [
          for (final pair in pairs)
            statuses['${pair[0]}>${pair[1]}'] ?? 'installed',
        ];
      });
    }

    Future<Object?> testApple(String primary, [String? secondary]) =>
        SettingsController(
          initial: AppSettings(
            primaryLanguage: primary,
            secondaryLanguage: secondary,
          ),
          platform: _FileSettingsPlatform(saved),
          verifier: const DefaultTranslationServiceVerifier(),
          onSaved: (_) {},
        ).handle(
          const MethodCall(DartEngineMethodNames.checkSystemTranslation),
        );

    test('设置次要语言时检查双向，只列出未安装的语言对并给出下载位置', () async {
      nativeStatuses({'en>zh-CN': 'supported'});
      await expectLater(
        testApple('zh-CN', 'en'),
        throwsA(
          isA<PlatformException>()
              .having((error) => error.code, 'code', ErrorCodes.testFailed)
              .having(
                (error) => error.message,
                'message',
                '缺少语言包：English → 简体中文。请到「系统设置 → 通用 → 语言与地区 → 翻译语言」下载。',
              ),
        ),
      );
    });

    test('不支持的语言对优先于未安装提示', () async {
      nativeStatuses({
        'zh-CN>zh-TW': 'unsupported',
        'zh-TW>zh-CN': 'unsupported',
      });
      await expectLater(
        testApple('zh-CN', 'zh-TW'),
        throwsA(
          isA<PlatformException>().having(
            (error) => error.message,
            'message',
            '系统翻译不支持：简体中文 → 繁體中文、繁體中文 → 简体中文。',
          ),
        ),
      );
    });

    test('未设置次要语言时检查英文译为主要语言，全部安装时返回已安装说明', () async {
      nativeStatuses({});
      expect(await testApple('ja'), '语言包已安装：English → 日本語');
    });

    test('主要语言为英文且未设置次要语言时没有可检查的语言对', () async {
      nativeStatuses({'en>en': 'unsupported'});
      expect(await testApple('en'), '主要语言为英文且未设置次要语言，翻译时按原文语言检查语言包。');
    });
  });
}

class _FileSettingsPlatform implements SettingsPlatform {
  _FileSettingsPlatform(this.destination, {this.index});

  final File? index;

  final File destination;
  final Map<String, Map<String, String>> _credentials = {};

  @override
  Future<void> applySettings(
    Map<String, Object> settings, {
    Map<String, Map<String, String>?> credentials = const {},
  }) async {
    await destination.writeAsString(jsonEncode(settings));
    for (final entry in credentials.entries) {
      final value = entry.value;
      if (value == null) {
        _credentials.remove(entry.key);
      } else {
        _credentials[entry.key] = Map.of(value);
      }
    }
  }

  @override
  Future<Map<String, String>> readCredentials(String id) async =>
      Map.of(_credentials[id] ?? {});

  @override
  Future<List<String>> credentialIds(List<String> ids) async {
    final stored = index;
    if (stored != null) return stored.readAsLines();
    return ids.where(_credentials.containsKey).toList();
  }
}

class _PendingVerifier implements TranslationServiceVerifier {
  final result = Completer<String>();

  @override
  Future<String> checkSystemTranslation(LanguageDirection direction) async =>
      direction.primaryCode == 'ja' ? 'ja' : result.future;

  @override
  Future<String> testService({
    required ServiceConfig config,
    required Map<String, String> credentials,
    required String prompt,
    required bool thinking,
    required bool semanticPairs,
  }) => result.future;
}
