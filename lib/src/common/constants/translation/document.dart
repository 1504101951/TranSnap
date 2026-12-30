const documentImageBudget = 500 * 1000 * 1000;
const documentMaxEdge = 3072;
const documentZoomStep = 1.25;
const documentZoomLimit = 4.0;

enum DocumentExport {
  pdf('译文 PDF', 'pdf'),
  bilingual('双语 Markdown', 'md'),
  translation('仅译文 Markdown', 'md'),
  text('纯文本（仅译文）', 'txt');

  const DocumentExport(this.label, this.extension);
  final String label;
  final String extension;
}
