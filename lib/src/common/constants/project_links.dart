abstract final class ProjectLinks {
  static const repository = 'https://github.com/1504101951/TranSnap';
  static const _latest = '$repository/releases/latest/download';
  static const macOSAppcast = 'appcast-macos.xml';
  static const windowsAppcast = 'appcast-windows.xml';

  static String appcast({required bool windows}) =>
      '$_latest/${windows ? windowsAppcast : macOSAppcast}';
}
