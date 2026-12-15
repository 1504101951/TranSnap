param(
  [Parameter(Mandatory)] [string] $Installer
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$directory = Join-Path ([IO.Path]::GetTempPath()) ("TranSnap test " + [guid]::NewGuid())
$application = Join-Path $directory 'TranSnap.exe'
$entry = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\com.coolyang.transnap_is1'
$shortcut = Join-Path ([Environment]::GetFolderPath('Programs')) 'TranSnap.lnk'
$data = Join-Path $env:APPDATA 'TranSnap'
if ((Test-Path $entry) -or (Test-Path $shortcut) -or (Get-Process TranSnap -ErrorAction SilentlyContinue)) {
  throw '发现已有 TranSnap 安装或进程，跳过会覆盖现有安装的测试。'
}

function Invoke-Setup([string] $Path, [string] $Arguments) {
  $process = Start-Process -FilePath $Path -PassThru -ArgumentList $Arguments
  if (-not $process.WaitForExit(120000)) { throw '安装或卸载超时' }
  if ($process.ExitCode -ne 0) { throw "安装或卸载失败，退出码 $($process.ExitCode)" }
}

function Wait-InstalledApp {
  $deadline = [DateTime]::UtcNow.AddSeconds(30)
  do {
    $running = Get-Process TranSnap -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $application }
    if ($running -and $running.MainWindowHandle -ne [IntPtr]::Zero -and $running.Responding -and
        (Test-Path "$data\preferences.json") -and (Test-Path "$data\translation_history.sqlite") -and
        -not $running.HasExited) {
      return $running
    }
    Start-Sleep -Milliseconds 250
  } while ([DateTime]::UtcNow -lt $deadline)
  throw '安装后未出现可响应的窗口，或未创建偏好与历史数据库。'
}

$quiet = '/VERYSILENT /SUPPRESSMSGBOXES /NORESTART'
$install = "$quiet /SP- /DIR=""$directory"""
Invoke-Setup $Installer $install
$first = Wait-InstalledApp
if (-not (Test-Path $shortcut) -or -not (Test-Path $entry) -or -not (Test-Path "$directory\transnap-mcp.exe")) {
  throw '未建立开始菜单、当前用户卸载项或 MCP 助手'
}
Invoke-Setup $Installer $install
$second = Wait-InstalledApp
if (-not $first.HasExited -or $first.Id -eq $second.Id) { throw '覆盖安装没有重新启动应用' }
$uninstaller = (Get-ItemProperty -LiteralPath $entry -Name UninstallString).UninstallString.Trim('"')
if ((Split-Path -Parent $uninstaller) -ne $directory) { throw '卸载项指向了其他目录' }
Invoke-Setup $uninstaller $quiet
if (-not $second.HasExited -or (Test-Path $application) -or (Test-Path $entry) -or (Test-Path $shortcut)) {
  throw '卸载后仍有进程、注册项、程序文件或快捷方式'
}
if (-not (Test-Path "$data\preferences.json") -or -not (Test-Path "$data\translation_history.sqlite")) {
  throw '静默卸载误删设置或历史'
}
Write-Host '按用户安装、自动启动、覆盖安装、卸载及数据保留检查通过。'
