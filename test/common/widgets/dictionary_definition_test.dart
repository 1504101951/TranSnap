import 'package:flutter_test/flutter_test.dart';
import 'package:transnap/src/common/widgets/dictionary/dictionary_definition.dart';

void main() {
  const headword = DefinitionLineKind.headword;
  const pos = DefinitionLineKind.partOfSpeech;
  const sense = DefinitionLineKind.sense;
  const example = DefinitionLineKind.example;
  const plain = DefinitionLineKind.plain;

  test('英汉词典：词条与音标、字母编号词性、义项、例句各成一行，同行中英文不拆开', () {
    const text =
        'pot 1 | BrE pɒt, AmE pɑt | A. noun ① Cooking (container for cooking) 锅 guō'
        '▸ pots and pans 锅碗瓢盆▸ for the pot 用于烹饪的 ② (container) 罐 guàn '
        'B. transitive verb ① (in snooker) 击…入袋 jī… rù dài ‹ball›'
        'C. intransitive verb ① (make pottery) 制作陶器 zhìzuò táoqì';
    expect(parseDefinition(text), const [
      DefinitionLine(headword, 'pot 1', phonetic: 'BrE pɒt, AmE pɑt'),
      DefinitionLine(pos, 'A. noun'),
      DefinitionLine(sense, '① Cooking (container for cooking) 锅 guō'),
      DefinitionLine(example, 'pots and pans 锅碗瓢盆'),
      DefinitionLine(example, 'for the pot 用于烹饪的'),
      DefinitionLine(sense, '② (container) 罐 guàn'),
      DefinitionLine(pos, 'B. transitive verb'),
      DefinitionLine(sense, '① (in snooker) 击…入袋 jī… rù dài ‹ball›'),
      DefinitionLine(pos, 'C. intransitive verb'),
      DefinitionLine(sense, '① (make pottery) 制作陶器 zhìzuò táoqì'),
    ]);
  });

  test('英汉词典：没有字母编号的单一词性与分节标题单独成行', () {
    const text =
        'take-off | BrE ˈteɪkɒf, AmE ˈteɪkˌɔf | noun ① Aviation 起飞 qǐfēi'
        '▸ take-off speed 起飞速度 ② Sport 起跳 qǐtiào '
        'PHRASAL VERBS pot on transitive verb [pot sth on] 把…移栽到大花盆';
    expect(parseDefinition(text), const [
      DefinitionLine(
        headword,
        'take-off',
        phonetic: 'BrE ˈteɪkɒf, AmE ˈteɪkˌɔf',
      ),
      DefinitionLine(pos, 'noun'),
      DefinitionLine(sense, '① Aviation 起飞 qǐfēi'),
      DefinitionLine(example, 'take-off speed 起飞速度'),
      DefinitionLine(sense, '② Sport 起跳 qǐtiào'),
      DefinitionLine(pos, 'PHRASAL VERBS'),
      DefinitionLine(plain, 'pot on transitive verb [pot sth on] 把…移栽到大花盆'),
    ]);
  });

  test('汉语词典：开头的词条与拼音单独成行，拼音后紧跟汉字也能分开，义项编号仍分行', () {
    expect(parseDefinition('盖棺定论 gài guān dìng lùn见“盖棺论定”。'), const [
      DefinitionLine(headword, '盖棺定论', phonetic: 'gài guān dìng lùn'),
      DefinitionLine(plain, '见“盖棺论定”。'),
    ]);
    expect(parseDefinition('苹果 píngguǒ 名 落叶乔木，叶子椭圆形。'), const [
      DefinitionLine(headword, '苹果', phonetic: 'píngguǒ'),
      DefinitionLine(plain, '名 落叶乔木，叶子椭圆形。'),
    ]);
    const sentence = '苹果 是一种水果。';
    expect(parseDefinition(sentence), const [DefinitionLine(plain, sentence)]);
    expect(parseDefinition('瞤 rún （瞤）〈文〉①动 眼皮跳动。 ②动 肌肉抽搐。'), const [
      DefinitionLine(headword, '瞤', phonetic: 'rún'),
      DefinitionLine(plain, '（瞤）〈文〉'),
      DefinitionLine(sense, '①动 眼皮跳动。'),
      DefinitionLine(sense, '②动 肌肉抽搐。'),
    ]);
  });

  test('未识别格式不丢内容：普通句子与句中大写缩写保持一行', () {
    const text = 'Member of NATO since 1949, allied with the U.S. on defense.';
    expect(parseDefinition(text), const [DefinitionLine(plain, text)]);
  });

  test('义项拆出编号与拼音：圈码转为数字，拼音只取汉字之后带声调的连续词，不吞后面的英文', () {
    List<(String, bool)> parts(String text) =>
        parseSense(text).parts.map((part) => (part.text, part.pinyin)).toList();

    expect(parseSense('① (setting) 环境 huánjìng').number, '1');
    expect(parseSense('⑳ 书').number, '20');
    expect(parseSense('书 shū').number, isNull);
    expect(parts('① (setting) 环境 huánjìng'), [
      ('(setting) 环境', false),
      ('huánjìng', true),
    ]);
    expect(parts('② 背景，环境 bèijǐng, huánjìng'), [
      ('背景，环境', false),
      ('bèijǐng, huánjìng', true),
    ]);
    expect(parts('① 击…入袋 jī… rù dài ‹ball›'), [
      ('击…入袋', false),
      ('jī… rù dài', true),
      ('‹ball›', false),
    ]);
    expect(parts('③ 电话簿 diànhuàbù informal'), [
      ('电话簿', false),
      ('diànhuàbù', true),
      ('informal', false),
    ]);
    expect(parts('④ 我的书 wǒ de shū'), [('我的书', false), ('wǒ de shū', true)]);
    expect(parts('⑤ at the café bar'), [('at the café bar', false)]);
    expect(parts('①动 眼皮跳动。'), [('动 眼皮跳动。', false)]);
  });
}
