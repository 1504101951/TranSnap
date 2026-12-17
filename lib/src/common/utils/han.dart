abstract final class Han {
  static const ranges =
      r'\u3400-\u4DBF\u4E00-\u9FFF\uF900-\uFAFF'
      r'\u{20000}-\u{2A6DF}\u{2A700}-\u{2EE5F}\u{2F800}-\u{2FA1F}'
      r'\u{30000}-\u{323AF}';

  static final character = RegExp('[$ranges]', unicode: true);
  static final term = RegExp('^[$ranges]{1,4}\$', unicode: true);
  static final run = RegExp('[$ranges]+', unicode: true);
}
