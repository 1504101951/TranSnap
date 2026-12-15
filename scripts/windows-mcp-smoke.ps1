param(
  [Parameter(Mandatory)] [string] $Executable,
  [switch] $Running
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$helper = Join-Path (Split-Path -Parent $Executable) 'transnap-mcp.exe'
$start = [Diagnostics.ProcessStartInfo]::new($helper)
$start.UseShellExecute = $false
$start.RedirectStandardInput = $true
$start.RedirectStandardOutput = $true
$start.StandardInputEncoding = [Text.UTF8Encoding]::new($false)
$start.StandardOutputEncoding = [Text.UTF8Encoding]::new($false)
$client = [Diagnostics.Process]::Start($start)

function Invoke-McpRequest([int] $Id, [string] $Method, [hashtable] $Arguments) {
  $request = @{ jsonrpc = '2.0'; id = $Id; method = $Method; params = $Arguments }
  $client.StandardInput.WriteLine(($request | ConvertTo-Json -Compress -Depth 8))
  $client.StandardInput.Flush()
  $line = $client.StandardOutput.ReadLineAsync().WaitAsync([TimeSpan]::FromSeconds(15)).GetAwaiter().GetResult()
  if (-not $line) { throw "助手未返回 $Method 结果" }
  $response = $line | ConvertFrom-Json
  if ($response.jsonrpc -ne '2.0' -or $response.id -ne $Id) { throw "无效的 $Method 响应" }
  return $response.result
}

try {
  $init = Invoke-McpRequest 1 'initialize' @{ protocolVersion = '2025-06-18' }
  if ($init.serverInfo.name -ne 'transnap' -or $init.protocolVersion -ne '2025-06-18') { throw '协议初始化失败' }
  $list = Invoke-McpRequest 2 'tools/list' @{}
  if (($list.tools.name -join ',') -ne 'app,capture,snapshot,act,drag') { throw '工具清单不一致' }
  $result = Invoke-McpRequest 3 'tools/call' @{ name = 'app'; arguments = @{ action = 'displays' } }
  $text = $result.content[0].text
  if (-not $Running) {
    if (-not $result.isError -or $text -notlike '*not running*') { throw '主程序未启动时应返回明确错误' }
  } elseif ($result.isError -or $text -notmatch '^display_index\tstandard_image_width\t' -or $text -notmatch '\n0\t\d+\t\d+\t\d+\t\d+') {
    throw '无法通过已校验的本机管道读取显示器尺寸'
  }
  Write-Host "MCP 协议验证通过，应用运行中 $Running"
} finally {
  $client.StandardInput.Close()
  if (-not $client.WaitForExit(5000)) { $client.Kill() }
  $client.Dispose()
}
