import 'package:flutter_test/flutter_test.dart';
import 'package:transnap/src/common/constants/protocol/preference_keys.dart';
import 'package:transnap/src/common/utils/language_detection.dart';

LanguageCandidates candidates(
  List<(String, double?)> ranked, [
  Set<String> unchangedScripts = const {},
]) => (
  candidates: [
    for (final (code, confidence) in ranked)
      (code: code, confidence: confidence),
  ],
  unchangedScripts: unchangedScripts,
);

void main() {
  test('识别器无候选时按码位比较汉字和拉丁词，兼容字、扩展 A 到 I 及繁体偏好均生效', () {
    for (final code in [
      0x3400,
      0x4e00,
      0x20000,
      0x2a700,
      0x2b740,
      0x2b820,
      0x2ceb0,
      0x30000,
      0x31350,
      0x2ebf0,
      0xf900,
      0x2f800,
    ]) {
      final rare = String.fromCharCode(code);
      expect(
        LanguageDetection.resolve(candidates([]), '$rare API', ['en']),
        'zh-Hans',
      );
      expect(
        LanguageDetection.resolve(candidates([]), rare, ['zh-TW', 'zh-CN']),
        'zh-Hant',
      );
      expect(
        LanguageDetection.resolve(candidates([]), '$rare one two', ['zh-CN']),
        isNull,
      );
    }
    for (final other in ['', '123', '！？', '😀', '\u{323B0}']) {
      expect(
        LanguageDetection.resolve(candidates([]), other, ['zh-CN']),
        isNull,
      );
    }
    expect(
      LanguageDetection.resolve(
        candidates([('pt', 0.4), ('fr', 0.3), ('it', 0.2), ('en', 0.1)]),
        'maçã',
        ['en'],
      ),
      'pt',
    );
  });

  test('首位置信度达到 0.5 直接采用；不足时依次取用户语言候选、唯一拉丁用户语言（没有拉丁用户语言时为英语）、前 3 名中第一个常用语言，都不满足时不判定', () {
    const user = ['zh-CN', 'en'];
    expect(
      LanguageDetection.resolve(
        candidates([('en', 0.13), ('nl', 0.11), ('id', 0.10)]),
        'hello',
        user,
      ),
      'en',
    );
    expect(
      LanguageDetection.resolve(candidates([('fr', 0.90)]), 'Bonjour', user),
      'fr',
    );
    expect(
      LanguageDetection.resolve(
        candidates([('pl', 0.29), ('nl', 0.09), ('ro', 0.09)]),
        'ok',
        user,
      ),
      'en',
    );
    expect(
      LanguageDetection.resolve(
        candidates([('pl', 0.29), ('nl', 0.09), ('ro', 0.09)]),
        'ok',
        ['en', 'fr'],
      ),
      isNull,
    );
    expect(
      LanguageDetection.resolve(
        candidates([('en', 0.34), ('nl', 0.20), ('ro', 0.12)]),
        'pot',
        ['zh-CN'],
      ),
      'en',
    );
    expect(
      LanguageDetection.resolve(
        candidates([('pt', 0.48), ('es', 0.30), ('it', 0.10)]),
        'maçã',
        ['zh-CN'],
      ),
      'pt',
    );
    expect(
      LanguageDetection.resolve(
        candidates([('tr', 0.39), ('pt', 0.34), ('fr', 0.08)]),
        'maçã',
        ['zh-CN'],
      ),
      'pt',
    );
    expect(
      LanguageDetection.resolve(
        candidates([('tr', 0.39), ('pl', 0.2), ('ro', 0.1), ('pt', 0.09)]),
        'maçã',
        ['zh-CN'],
      ),
      isNull,
    );
    expect(
      LanguageDetection.resolve(
        candidates([('fi', 0.49), ('et', 0.30), ('nl', 0.10)]),
        'PNG',
        ['zh-CN'],
      ),
      'en',
    );
    expect(
      LanguageDetection.resolve(
        candidates([('fi', 0.50), ('en', 0.34), ('nl', 0.08)]),
        'PNG',
        ['zh-CN'],
      ),
      'fi',
    );
    expect(
      LanguageDetection.resolve(
        candidates([('nl', 0.26), ('en', 0.14), ('pt', 0.10)]),
        'GIF',
        [],
      ),
      'en',
    );
    expect(
      LanguageDetection.resolve(
        candidates([('fr', 0.27), ('es', 0.20), ('en', 0.11)]),
        'PDF',
        ['zh-CN', 'ja'],
      ),
      'en',
    );
    expect(
      LanguageDetection.resolve(
        candidates([('nl', 0.26), ('en', 0.14), ('pt', 0.10)]),
        'GIF',
        ['zh-CN', 'fr'],
      ),
      'fr',
    );
    expect(
      LanguageDetection.resolve(
        candidates([('tr', 0.31), ('pl', 0.20), ('ro', 0.10)]),
        'analyze',
        ['zh-CN', 'fr', 'de'],
      ),
      isNull,
    );
    expect(LanguageDetection.resolve(candidates([]), 'hello', user), isNull);
  });

  test('判定为中文时，原文按用户首个中文的书写体系转换后不变则改用该体系，否则保留识别结果', () {
    const user = ['zh-CN', 'en'];
    expect(
      LanguageDetection.resolve(
        candidates([('zh-Hant', 0.80), ('zh-Hans', 0.20)], {'Hans', 'Hant'}),
        '你好',
        user,
      ),
      'zh-Hans',
    );
    expect(
      LanguageDetection.resolve(
        candidates([('zh-Hant', 0.99)], {'Hant'}),
        '這是繁體中文',
        user,
      ),
      'zh-Hant',
    );
    expect(
      LanguageDetection.resolve(
        candidates([('zh-Hans', 0.99)], {'Hans', 'Hant'}),
        '你好',
        ['zh-TW'],
      ),
      'zh-Hant',
    );
    expect(
      LanguageDetection.resolve(
        candidates([('zh-Hans', 0.99)], {'Hans'}),
        '这是简体中文',
        ['en'],
      ),
      'zh-Hans',
    );
  });

  test('汉字数不少于拉丁词数且候选没有中日韩语言时，按用户中文写法判为中文', () {
    String? resolve(
      String text,
      List<(String, double?)> ranked,
      List<String> user,
    ) => LanguageDetection.resolve(candidates(ranked), text, user);

    const english = [('en', 0.98), ('tr', 0.0)];
    expect(resolve('打开 GitHub 页面', english, ['zh-CN']), 'zh-Hans');
    expect(resolve('打開 GitHub 頁面', english, ['en', 'zh-TW']), 'zh-Hant');
    expect(
      resolve('GIF 格式', [('nl', 0.29), ('en', 0.16)], ['zh-CN']),
      'zh-Hans',
    );
    expect(resolve('use 中文 now', english, ['zh-CN']), 'zh-Hans');
    expect(resolve('one 𰻞 two', english, ['zh-CN']), 'en');
    expect(resolve('one 𰻞 two 汉', english, ['zh-CN']), 'zh-Hans');
    expect(resolve('𰻞', english, ['zh-CN']), 'zh-Hans');
    expect(resolve('please use 中文 now', english, ['zh-CN']), 'en');
    expect(resolve('打开 GitHub 页面', english, ['en', 'fr']), 'en');
    expect(resolve('東京 API', [('ja', 0.9), ('en', 0.05)], ['zh-CN']), 'ja');
  });

  test('候选不带置信度时首位按达标处理，中文简繁规则不变', () {
    expect(
      LanguageDetection.resolve(
        candidates([('ja', null), ('en', null)]),
        '設定を開く',
        ['zh-CN', 'en'],
      ),
      'ja',
    );
    expect(
      LanguageDetection.resolve(
        candidates([('zh-Hant', null)], {'Hans', 'Hant'}),
        '你好',
        ['zh-CN'],
      ),
      'zh-Hans',
    );
  });

  test('权重：全部可识别语言为 1，常用语言为 3，英文为 20，用户语言为 30；无法识别的用户语言忽略', () {
    final hints = LanguageDetection.hints(['zh-CN', 'pt-BR', 'zh-HK', 'xx']);
    expect(hints['zh-Hans'], LanguageDetection.userWeight);
    expect(hints['zh-Hant'], LanguageDetection.userWeight);
    expect(hints['pt'], LanguageDetection.userWeight);
    expect(hints['en'], LanguageDetection.englishWeight);
    expect(hints['it'], LanguageDetection.popularWeight);
    expect(hints['ro'], LanguageDetection.baseWeight);
    expect(hints.containsKey('xx'), isFalse);
    expect(hints.length, LanguageDetection.all.length);
    expect(LanguageDetection.hints(['en'])['en'], LanguageDetection.userWeight);
  });

  test('用户语言只取已保存的主要、次要与输入语言，识别时把权重交给候选来源', () async {
    expect(LanguageDetection.preferred({}), isEmpty);
    final preferred = LanguageDetection.preferred({
      PreferenceKeys.primaryLanguage: 'zh-CN',
      PreferenceKeys.inputSecondaryLanguage: 'fr',
      PreferenceKeys.fontSet: 'neutral',
    });
    expect(preferred, ['zh-CN', 'fr']);
    Map<String, double>? received;
    final detected = await LanguageDetection.detect('Bonjour', preferred, (
      text,
      hints,
    ) async {
      received = hints;
      return candidates([('fr', 0.9)]);
    });
    expect(detected, 'fr');
    expect(received!['fr'], LanguageDetection.userWeight);
  });
}
