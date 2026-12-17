enum Pronunciation {
  words('仅单词'),
  all('单词和句子'),
  off('关闭');

  const Pronunciation(this.label);
  final String label;

  bool enabled(bool word) => this == all || this == words && word;
}
