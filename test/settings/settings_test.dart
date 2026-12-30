import 'dart:async';
import 'dart:convert';
import 'dart:ui' show Color;

import 'package:flutter/foundation.dart';
import 'package:transnap/src/common/constants/style/appearance_modes.dart';
import 'package:transnap/src/common/utils/color_hex.dart';
import 'package:transnap/src/common/preferences/service_config.dart';
import 'package:transnap/src/common/constants/protocol/preference_keys.dart';
import 'package:transnap/src/common/constants/protocol/shortcut_keys.dart';
import 'package:transnap/src/common/constants/screenshot/screenshot_enums.dart';
import 'package:transnap/src/common/constants/translation/text_mode.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:transnap/src/common/preferences/app_settings.dart';
import 'package:transnap/src/translation/selection/selection_session.dart';
import 'package:transnap/src/common/preferences/language_direction.dart';

import '../translation/selection/selection_session_test.dart'
    show RecordingProvider;

void main() {
  const storedPreferences = {
    PreferenceKeys.primaryLanguage: 'zh-CN',
    PreferenceKeys.glassOpacity: GlassOpacity.defaultOpacity,
  };

  test('普通设置不读取密钥，凭据修改只合并对应服务，删除保留删除标记', () async {
    const saved = ServiceConfig(
      id: 'saved',
      kind: 'baidu',
      name: '百度',
      baseUrl: 'https://fanyi-api.baidu.com',
    );
    final untouched = await prepareCredentialChanges(
      previous: [saved],
      current: [saved],
      drafts: {'saved': {}},
      readCredentials: (_) async => throw StateError('普通设置不应读取密钥'),
    );
    expect(untouched, isEmpty);
    await expectLater(
      prepareCredentialChanges(
        previous: [saved],
        current: [
          const ServiceConfig(
            id: 'saved',
            kind: 'deepseek',
            name: 'DeepSeek',
            baseUrl: 'https://api.deepseek.com',
            model: 'test',
          ),
        ],
        drafts: {},
        readCredentials: (_) async => throw StateError('跨协议不应读取旧密钥'),
      ),
      throwsFormatException,
    );
    final changed = await prepareCredentialChanges(
      previous: [saved],
      current: [saved],
      drafts: {
        'saved': {'apiKey': 'new'},
      },
      readCredentials: (_) async => {'appId': 'app', 'apiKey': 'old'},
    );
    expect(changed, {
      'saved': {'appId': 'app', 'apiKey': 'new'},
    });
    final removed = await prepareCredentialChanges(
      previous: [saved],
      current: [],
      drafts: {},
      readCredentials: (_) async => throw StateError('删除不应在 Dart 读取密钥'),
    );
    expect(removed, {'saved': null});
    await expectLater(
      prepareCredentialChanges(
        previous: [],
        current: [saved],
        drafts: {},
        readCredentials: (_) async => throw StateError('新服务没有旧密钥'),
      ),
      throwsFormatException,
    );
  });

  test('secondary language can be cleared and remains absent after saving', () {
    final settings = AppSettings(
      primaryLanguage: 'zh-CN',
      secondaryLanguage: 'en',
    );
    settings.secondaryLanguage = null;
    settings.validate();
    final restored = AppSettings.fromMap(settings.toMap());
    expect(restored.secondaryLanguage, isNull);
    expect(restored.direction.resolve('zh-CN').targetLanguage, 'zh-CN');
  });
  test('服务配置只持久化非敏感字段，默认项必须存在，地址拒绝凭据与远程 HTTP', () {
    const service = ServiceConfig(
      id: 'baidu-personal',
      kind: 'baidu',
      name: '我的百度',
      baseUrl: 'https://fanyi-api.baidu.com',
    );
    final settings = AppSettings(
      primaryLanguage: 'zh-CN',
      secondaryLanguage: 'en',
      services: [service],
      defaultServiceId: service.id,
    );
    final restored = AppSettings.fromMap(settings.toMap());
    expect(restored.defaultServiceId, service.id);
    expect(restored.services.single.name, '我的百度');
    final serialized = jsonEncode(settings.toMap());
    expect(serialized, isNot(contains('apiKey')));
    expect(serialized, isNot(contains('appId')));
    expect(settings.validate, returnsNormally);
    settings.services.clear();
    expect(settings.validate, throwsFormatException);
    for (final address in [
      'http://example.com',
      'https://user:secret@example.com',
      'https://example.com?key=secret',
      'https://example.com#secret',
    ]) {
      expect(
        () => ServiceConfig(
          id: 'invalid',
          kind: 'google',
          name: 'Google',
          baseUrl: address,
        ).validate(),
        throwsFormatException,
      );
    }
    expect(
      () => service.validateCredentials({'apiKey': 'dummy'}),
      throwsFormatException,
    );
    expect(
      () => service.validateCredentials({'apiKey': 'dummy', 'appId': 'app'}),
      returnsNormally,
    );
  });

  test('输入翻译语言：未设置时复制全局两项，设置后与全局隔离，次要语言「不设置」可往返（#99）', () {
    final legacy = AppSettings.fromMap({
      ...storedPreferences,
      'secondaryLanguage': 'en',
    });
    expect(legacy.inputPrimaryLanguage, 'zh-CN');
    expect(legacy.inputSecondaryLanguage, 'en');
    legacy
      ..inputSecondaryLanguage = null
      ..secondaryLanguage = 'ja';
    final restored = AppSettings.fromMap(legacy.toMap());
    expect(restored.secondaryLanguage, 'ja');
    expect(restored.inputSecondaryLanguage, isNull);
    expect(restored.inputDirection.secondaryCode, isNull);
    expect(restored.validate, returnsNormally);
    restored.inputSecondaryLanguage = 'zh-CN';
    expect(restored.validate, throwsFormatException);
  });

  test('提示词缺省为默认值、思考缺省全部关闭，修改后可往返保存，空提示词被拒绝', () {
    final settings = AppSettings(primaryLanguage: 'zh-CN');
    expect(settings.prompts, defaultPrompts);
    expect(settings.prompts.keys, containsAll(TextMode.values));
    expect(settings.thinking, {
      for (final mode in TextMode.values) mode: false,
    });
    settings.prompts[TextMode.translate] = '只改翻译';
    settings.prompts[TextMode.polish] = '只改润色';
    settings.thinking[TextMode.polish] = true;
    final restored = AppSettings.fromMap(settings.toMap());
    expect(restored.prompts[TextMode.translate], '只改翻译');
    expect(restored.prompts[TextMode.polish], '只改润色');
    expect(
      restored.prompts[TextMode.explain],
      defaultPrompts[TextMode.explain],
    );
    expect(restored.thinking, {
      TextMode.translate: false,
      TextMode.polish: true,
      TextMode.correct: false,
      TextMode.explain: false,
    });
    expect(restored.validate, returnsNormally);
    restored.prompts[TextMode.polish] = '  ';
    expect(restored.validate, throwsFormatException);
  });

  test('全局快捷键未设置可往返保存；已设置的任意两个相同被拒绝，未设置的不参与比较', () {
    const modifiers = ShortcutModifiers.control | ShortcutModifiers.alt;
    const Shortcut translate = (key: 'KeyT', modifiers: modifiers, label: 'T');
    const Shortcut input = (key: 'KeyR', modifiers: modifiers, label: 'R');
    const Shortcut screenshot = (key: 'KeyS', modifiers: modifiers, label: 'S');
    AppSettings settings({
      Shortcut? shortcut,
      Shortcut? inputShortcut,
      Shortcut? screenshotShortcut,
    }) => AppSettings(
      primaryLanguage: 'zh-CN',
      shortcut: shortcut,
      inputShortcut: inputShortcut,
      screenshotShortcut: screenshotShortcut,
    );
    final unset = AppSettings.fromMap(settings().toMap());
    expect(unset.validate, returnsNormally);
    expect(
      [unset.shortcut, unset.inputShortcut, unset.screenshotShortcut],
      [null, null, null],
    );
    final complete = AppSettings.fromMap(
      settings(
        shortcut: translate,
        inputShortcut: input,
        screenshotShortcut: screenshot,
      ).toMap(),
    );
    expect(complete.validate, returnsNormally);
    expect(
      [complete.shortcut, complete.inputShortcut, complete.screenshotShortcut],
      [translate, input, screenshot],
    );
    final cleared = AppSettings.fromMap((complete..shortcut = null).toMap());
    expect(cleared.validate, returnsNormally);
    expect(cleared.shortcut, isNull);
    expect(cleared.inputShortcut, input);
    for (final duplicate in [
      settings(shortcut: translate, inputShortcut: translate),
      settings(shortcut: translate, screenshotShortcut: translate),
      settings(inputShortcut: translate, screenshotShortcut: translate),
    ]) {
      expect(duplicate.validate, throwsFormatException);
    }
  });

  test('系统翻译是内置默认服务：可作默认并往返，未知 ID 与 apple 类型的配置服务被拒绝', () {
    final settings = AppSettings(
      primaryLanguage: 'zh-CN',
      defaultServiceId: ServiceConfig.systemId,
    );
    expect(settings.validate, returnsNormally);
    final restored = AppSettings.fromMap(settings.toMap());
    expect(restored.defaultServiceId, ServiceConfig.systemId);
    expect(restored.services, isEmpty);
    expect(
      AppSettings(
        primaryLanguage: 'zh-CN',
        defaultServiceId: 'apple-missing',
      ).validate,
      throwsFormatException,
    );
    const apple = ServiceConfig(
      id: 'apple-local',
      kind: 'apple',
      name: '系统翻译',
      baseUrl: 'https://example.com',
    );
    expect(apple.validate, throwsFormatException);
    const remote = ServiceConfig(
      id: 'remote',
      kind: 'openai',
      name: 'OpenAI',
      baseUrl: '',
      model: 'gpt-test',
    );
    expect(remote.validate, throwsFormatException);
  });

  test('模型服务允许 API Key 留空，Google 与百度仍须填写（#123）', () {
    for (final kind in ['openai', 'deepseek', 'anthropic']) {
      final model = ServiceConfig(
        id: kind,
        kind: kind,
        name: kind,
        baseUrl: 'http://localhost:11434/v1',
        model: 'local-model',
      );
      expect(() => model.validateCredentials(const {}), returnsNormally);
    }
    for (final (kind, credentials) in [
      ('google', const <String, String>{}),
      ('baidu', const {'apiKey': 'k'}),
    ]) {
      final service = ServiceConfig(
        id: kind,
        kind: kind,
        name: kind,
        baseUrl: 'https://example.com',
      );
      expect(
        () => service.validateCredentials(credentials),
        throwsFormatException,
      );
    }
  });

  test('主次语言方向支持多语言、繁体中文以及无法识别的文本', () {
    const direction = LanguageDirection(primaryCode: 'fr', secondaryCode: 'en');
    expect(direction.resolve('fr-CA').targetLanguage, 'en');
    expect(direction.resolve('ja').targetLanguage, 'fr');
    expect(direction.resolve(null).targetLanguage, 'fr');
    expect(
      LanguageDirection.systemDefault(languageCode: 'zh-Hant-HK').primaryCode,
      'zh-TW',
    );
  });

  test('相同语言与无系统修饰键的快捷键不能保存', () {
    final settings = AppSettings(
      primaryLanguage: 'en',
      secondaryLanguage: 'en-US',
    );
    expect(settings.validate, throwsFormatException);
    settings
      ..secondaryLanguage = 'zh-CN'
      ..inputSecondaryLanguage = 'zh-CN';
    settings.shortcut = (
      key: 'KeyT',
      modifiers: ShortcutModifiers.shift,
      label: 'T',
    );
    expect(settings.validate, throwsFormatException);
    settings.shortcut = (
      key: ShortcutKeys.escape,
      modifiers: ShortcutModifiers.control,
      label: 'Esc',
    );
    expect(settings.validate, throwsFormatException);
    settings.shortcut = (
      key: 'KeyT',
      modifiers: ShortcutModifiers.control,
      label: 'T',
    );
    expect(settings.validate, returnsNormally);
  });

  test('语言识别期间关闭选区不会发送请求，下一选区使用已保存方向', () async {
    final detection = Completer<String?>();
    final provider = RecordingProvider();
    final session = SelectionSession(
      provider: provider,
      detectLanguage: (_) => detection.future,
      language: const LanguageDirection(primaryCode: 'fr', secondaryCode: 'en'),
    );
    session.begin(sessionId: 'old', text: 'Bonjour à tous.');
    final pending = session.activate();
    session.dismiss();
    detection.complete('fr');
    await pending;
    expect(provider.requests, isEmpty);
    session.begin(sessionId: 'new', text: 'Bonjour à tous.');
    await session.activate();
    expect(provider.requests.single.targetLanguage, 'en');
    session.dispose();
  });

  test('关闭自动按钮及排除应用可以随同快捷键一起保存和恢复', () {
    final settings = AppSettings(
      primaryLanguage: 'ja',
      secondaryLanguage: 'en',
      automatic: false,
      shortcut: (
        key: 'KeyR',
        modifiers: ShortcutModifiers.control | ShortcutModifiers.meta,
        label: 'R',
      ),
      excludedApps: {'com.apple.TextEdit': '文本编辑'},
    );
    final restored = AppSettings.fromMap(settings.toMap());
    expect(restored.automatic, isFalse);
    expect(restored.excludedApps, {'com.apple.TextEdit': '文本编辑'});
    expect(settings.toMap()[PreferenceKeys.shortcut], {
      'key': 'KeyR',
      'modifiers': ['control', 'meta'],
      'label': 'R',
    });
    expect(restored.shortcut, settings.shortcut);
    expect(restored.direction.resolve('ja').targetLanguage, 'en');
  });

  test('没有保存值时：macOS 只用快捷键，Windows 显示划词按钮', () {
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    for (final (platform, automatic) in [
      (TargetPlatform.macOS, false),
      (TargetPlatform.windows, true),
    ]) {
      debugDefaultTargetPlatformOverride = platform;
      expect(AppSettings.fromMap(storedPreferences).automatic, automatic);
      expect(
        AppSettings.fromMap({
          ...storedPreferences,
          PreferenceKeys.automatic: !automatic,
        }).automatic,
        !automatic,
      );
    }
  });

  test('录屏点击特效默认开启、样式默认光学涟漪，6 种样式与开关可往返保存，未知样式拒绝（#143）', () {
    final defaults = AppSettings.fromMap(storedPreferences);
    expect(defaults.recordingClickEffectEnabled, isTrue);
    expect(defaults.recordingClickEffect, RecordingClickEffect.optical);
    expect(RecordingClickEffect.values, hasLength(6));

    for (final effect in RecordingClickEffect.values) {
      final settings = AppSettings(
        primaryLanguage: 'zh-CN',
        recordingClickEffectEnabled: false,
        recordingClickEffect: effect,
      );
      final restored = AppSettings.fromMap(settings.toMap());
      expect(restored.recordingClickEffect, effect);
      expect(restored.recordingClickEffectEnabled, isFalse);
    }

    expect(
      () => AppSettings.fromMap({
        ...storedPreferences,
        PreferenceKeys.recordingClickEffect: 'rainbowNeon',
      }),
      throwsFormatException,
    );
  });

  test('强调色偏好默认跟随系统，支持全部 6 种经典色往返保存，未知值拒绝（#144）', () {
    final defaults = AppSettings.fromMap(storedPreferences);
    expect(defaults.accentColor, AccentColors.system);

    for (final color in AccentColors.values) {
      final settings = AppSettings(
        primaryLanguage: 'zh-CN',
        accentColor: color,
      );
      expect(settings.validate, returnsNormally);
      final restored = AppSettings.fromMap(settings.toMap());
      expect(restored.accentColor, color);
    }

    final invalid = AppSettings(
      primaryLanguage: 'zh-CN',
      accentColor: 'neonPink',
    );
    expect(invalid.validate, throwsFormatException);
  });

  test('前景色偏好默认自动，接受自动、白色、黑色与大写 #RRGGBB，其余拒绝（#144）', () {
    expect(
      AppSettings.fromMap(storedPreferences).accentForeground,
      AccentForegrounds.auto,
    );
    for (final value in ['auto', 'white', 'black', '#00FF00']) {
      final settings = AppSettings(
        primaryLanguage: 'zh-CN',
        accentForeground: value,
      );
      expect(settings.validate, returnsNormally, reason: value);
      expect(AppSettings.fromMap(settings.toMap()).accentForeground, value);
    }
    for (final value in ['#00ff00', 'gray']) {
      final settings = AppSettings(
        primaryLanguage: 'zh-CN',
        accentForeground: value,
      );
      expect(settings.validate, throwsFormatException, reason: value);
    }
  });

  test('自定义强调色只接受大写 #RRGGBB，并推导浅、深两套颜色（#144）', () {
    for (final value in ['#2EA3D6', '#000000', '#FFFFFF']) {
      final settings = AppSettings(
        primaryLanguage: 'zh-CN',
        accentColor: value,
      );
      expect(settings.validate, returnsNormally, reason: value);
    }
    for (final value in ['#2ea3d6', '#2EA3D', '2EA3D6']) {
      final settings = AppSettings(
        primaryLanguage: 'zh-CN',
        accentColor: value,
      );
      expect(settings.validate, throwsFormatException, reason: value);
    }
    final custom = AccentColors.pairOf('#2EA3D6')!;
    expect(custom.light, const Color(0xFF2EA3D6));
    expect(
      AccentColors.pairOf('#000000')!.dark.toARGB32(),
      const Color(0xFF595959).toARGB32(),
    );
    expect(AccentColors.pairOf('#FFFFFF')!.dark.toARGB32(), 0xFFFFFFFF);
    expect(
      AccentColors.pairOf(AccentColors.blue),
      AccentColors.swatches[AccentColors.blue],
    );
    expect(AccentColors.pairOf(AccentColors.system), isNull);
    expect(colorHex(const Color(0xFF2EA3D6)), '#2EA3D6');
  });
}
