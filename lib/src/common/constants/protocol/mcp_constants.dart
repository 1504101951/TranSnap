import 'dart:io';

abstract final class McpConstants {
  static const defaultPreviewFrameRate = 10;
  static const previewFrameRates = {5: '5', 10: '10', 15: '15', 30: '30'};

  static int previewFrameRate(Object? value) =>
      value is int && previewFrameRates.containsKey(value)
      ? value
      : defaultPreviewFrameRate;

  static Map<String, String>? get windowsEnvironment =>
      Platform.isWindows ? Platform.environment : null;

  static const serverName = 'transnap';
  static const serversKey = 'mcpServers';
  static const commandKey = 'command';
  static const argsKey = 'args';
  static const deepSeekPluginId = 'mcp-$serverName';
  static const deepSeekPluginName = '@deepseek-ai/dsh-mcp-client';
}

enum McpControlMode {
  off,
  ask,
  full;

  static McpControlMode fromWire(Object? raw) => switch (raw) {
    'ask' => ask,
    'full' => full,
    _ => off,
  };
}
