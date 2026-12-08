abstract final class McpConstants {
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
