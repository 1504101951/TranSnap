import 'package:material_ui/material_ui.dart';

import '../../constants/style/app_colors.dart';
import '../../constants/style/glass_metrics.dart';
import '../glass/native_glass.dart';
import '../../utils/han.dart';

enum DefinitionLineKind { headword, partOfSpeech, sense, example, plain }

class DefinitionLine {
  const DefinitionLine(this.kind, this.text, {this.phonetic});
  final DefinitionLineKind kind;
  final String text;
  final String? phonetic;

  @override
  bool operator ==(Object other) =>
      other is DefinitionLine &&
      other.kind == kind &&
      other.text == text &&
      other.phonetic == phonetic;

  @override
  int get hashCode => Object.hash(kind, text, phonetic);

  @override
  String toString() => 'DefinitionLine($kind, $text, $phonetic)';
}

final _header = RegExp(r'^([^|]+)\|([^|]+)\|');

final _boundary = RegExp(
  '(?=[①-⑳▸])'
  r'|(?<=^|[\s›])(?=[A-Z]\. [a-z])'
  r'|(?<=^|\s)(?=(?:PHRASAL VERBS|PHRASES|IDIOMS|DERIVATIVES)\b)',
);

final _section = RegExp(
  r'^(PHRASAL VERBS|PHRASES|IDIOMS|DERIVATIVES)\s+(.+)$',
  dotAll: true,
);

List<DefinitionLine> parseDefinition(String definition) {
  final text = definition.trim();
  final lines = <DefinitionLine>[];
  var rest = text;
  final header = _header.firstMatch(text);
  final entry = header ?? _hanHeader.firstMatch(text);
  if (entry != null) {
    lines.add(
      DefinitionLine(
        DefinitionLineKind.headword,
        entry[1]!.trim(),
        phonetic: entry[2]!.trim(),
      ),
    );
    rest = text.substring(entry.end);
  }
  final segments = rest
      .split(_boundary)
      .map((segment) => segment.trim())
      .where((segment) => segment.isNotEmpty)
      .toList();
  for (var index = 0; index < segments.length; index++) {
    final segment = segments[index];
    final section = _section.firstMatch(segment);
    if (section != null) {
      lines
        ..add(DefinitionLine(DefinitionLineKind.partOfSpeech, section[1]!))
        ..add(DefinitionLine(DefinitionLineKind.plain, section[2]!.trim()));
      continue;
    }
    final kind = switch (segment) {
      _ when segment.startsWith('▸') => DefinitionLineKind.example,
      _ when RegExp('^[①-⑳]').hasMatch(segment) => DefinitionLineKind.sense,
      _
          when RegExp(r'^[A-Z]\. [a-z]').hasMatch(segment) ||
              (header != null &&
                  index == 0 &&
                  !Han.character.hasMatch(segment) &&
                  segment.split(' ').length <= 3) =>
        DefinitionLineKind.partOfSpeech,
      _ => DefinitionLineKind.plain,
    };
    final shown = kind == DefinitionLineKind.example
        ? segment.substring(1).trim()
        : segment;
    lines.add(DefinitionLine(kind, shown));
  }
  return lines;
}

const _toned = 'āáǎàēéěèīíǐìōóǒòūúǔùǖǘǚǜńňǹḿ';
const _pinyinWord = "[a-zA-Zü'’-]*[$_toned][a-zA-Zü'’$_toned-]*";

final _pinyin = RegExp(
  '(?<=[${Han.ranges}）…])\\s+($_pinyinWord…?(?:[,，]?\\s+(?:$_pinyinWord|de|le|zhe|zi)(?![a-z])…?)*)',
  unicode: true,
);

final _hanHeader = RegExp(
  '^([${Han.ranges}，]+)\\s+($_pinyinWord(?:[,，]?\\s+(?:$_pinyinWord|de|le|zhe|zi)(?![a-z]))*)\\s*',
  unicode: true,
);

class DefinitionSense {
  const DefinitionSense(this.number, this.parts);
  final String? number;
  final List<({String text, bool pinyin})> parts;
}

DefinitionSense parseSense(String text) {
  final first = text.runes.first;
  final numbered = first >= 0x2460 && first <= 0x2473;
  final body = numbered
      ? text.substring(String.fromCharCode(first).length).trim()
      : text;
  final parts = <({String text, bool pinyin})>[];
  var end = 0;
  for (final match in _pinyin.allMatches(body)) {
    parts
      ..add((text: body.substring(end, match.start), pinyin: false))
      ..add((text: match[1]!, pinyin: true));
    end = match.end;
  }
  if (end < body.length) {
    parts.add((text: body.substring(end).trimLeft(), pinyin: false));
  }
  return DefinitionSense(numbered ? '${first - 0x2460 + 1}' : null, parts);
}

class DictionaryDefinitionView extends StatelessWidget {
  const DictionaryDefinitionView({super.key, required this.definition});
  final String definition;

  static (String, List<DefinitionLine>)? _parsed;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final tertiary = AppColors.onSurfaceTertiary(
      Theme.of(context).brightness == Brightness.dark,
    );

    TextStyle style(
      double size,
      double line,
      Color color, [
      FontWeight? weight,
    ]) => GlassFonts.resolve(context).body.copyWith(
      fontSize: size,
      height: line / size,
      color: color,
      fontWeight: weight,
    );

    if (_parsed?.$1 != definition) {
      _parsed = (definition, parseDefinition(definition));
    }
    final lines = _parsed!.$2;
    return SelectionArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final line in lines)
            switch (line.kind) {
              DefinitionLineKind.headword => Text.rich(
                TextSpan(
                  text: line.text,
                  style: style(17, 24, colors.onSurface, FontWeight.w600),
                  children: [
                    if (line.phonetic?.isNotEmpty ?? false) ...[
                      annotationGap,
                      TextSpan(
                        text: line.phonetic,
                        style: style(12, 24, tertiary, FontWeight.w400),
                      ),
                    ],
                  ],
                ),
              ),
              DefinitionLineKind.partOfSpeech => Padding(
                padding: const EdgeInsets.only(top: 10, bottom: 2),
                child: Text(line.text, style: style(12, 20, tertiary)),
              ),
              DefinitionLineKind.sense => _sense(
                parseSense(line.text),
                number: style(12, 23, tertiary, FontWeight.w600),
                text: style(14, 23, colors.onSurface),
                pinyin: style(12, 23, tertiary),
              ),
              DefinitionLineKind.example => Padding(
                padding: const EdgeInsets.only(left: numberColumn),
                child: Text(
                  line.text,
                  style: style(13, 20, colors.onSurfaceVariant),
                ),
              ),
              DefinitionLineKind.plain => Text(
                line.text,
                style: style(14, 23, colors.onSurface),
              ),
            },
        ],
      ),
    );
  }

  static const numberColumn = 18.0;
  static const annotationGap = TextSpan(
    text: ' ',
    style: TextStyle(
      fontSize: GlassMetrics.annotationGapFont,
      letterSpacing: 6,
    ),
  );

  Widget _sense(
    DefinitionSense sense, {
    required TextStyle number,
    required TextStyle text,
    required TextStyle pinyin,
  }) => Row(
    crossAxisAlignment: CrossAxisAlignment.baseline,
    textBaseline: TextBaseline.alphabetic,
    children: [
      SizedBox(
        width: numberColumn,
        child: sense.number == null ? null : Text(sense.number!, style: number),
      ),
      Expanded(
        child: Text.rich(
          TextSpan(
            style: text,
            children: [
              for (final (index, part) in sense.parts.indexed) ...[
                if (part.pinyin) annotationGap,
                TextSpan(
                  text: part.pinyin || index == 0 ? part.text : ' ${part.text}',
                  style: part.pinyin ? pinyin : null,
                ),
              ],
            ],
          ),
        ),
      ),
    ],
  );
}
