enum DocumentExport {
  bilingual('双语 Markdown', 'md'),
  translation('仅译文 Markdown', 'md'),
  text('纯文本（仅译文）', 'txt');

  const DocumentExport(this.label, this.extension);
  final String label;
  final String extension;
}
