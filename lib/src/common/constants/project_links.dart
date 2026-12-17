abstract final class ProjectLinks {
  static const repository = 'https://github.com/1504101951/TranSnap';
  static const issues = '$repository/issues';
  static const license = '$repository/blob/main/LICENSE';
  static const _feeds = '$repository/releases/download/appcast';
  static const macOSAppcast = 'appcast-macos.xml';
  static const windowsAppcast = 'appcast-windows.xml';

  static String appcast({required bool windows}) =>
      '$_feeds/${windows ? windowsAppcast : macOSAppcast}';
}
