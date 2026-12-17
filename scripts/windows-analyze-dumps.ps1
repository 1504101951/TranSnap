$ErrorActionPreference = 'Stop'
$dumps = Get-ChildItem build/smoke/dumps -Filter '*.dmp' -File
if (-not $dumps) {
  Write-Host '未找到 TranSnap 崩溃转储'
  return
}

$cdb = Join-Path ${env:ProgramFiles(x86)} 'Windows Kits/10/Debuggers/x64/cdb.exe'
if (-not (Test-Path $cdb)) {
  $setup = Join-Path $env:RUNNER_TEMP 'winsdksetup.exe'
  Invoke-WebRequest 'https://download.microsoft.com/download/d05f36da-93d2-4b21-9f1a-555b094f7469/KIT_BUNDLE_WINDOWSSDK_MEDIACREATION/winsdksetup.exe' -OutFile $setup
  if ((Get-FileHash $setup -Algorithm SHA256).Hash -ne 'cd2f2d69a1913b70e77d52ffd3295bd30e19b3f865a59c3f9b6fae8d852e961d') {
    throw 'Windows SDK 10.0.26100.4188 SHA-256 不一致'
  }
  $process = Start-Process $setup -Wait -PassThru -ArgumentList '/quiet /norestart /features OptionId.WindowsDesktopDebuggers'
  if ($process.ExitCode -notin 0, 3010) { throw "调试工具安装失败 $($process.ExitCode)" }
}

$engine = (flutter --version --machine | ConvertFrom-Json).engineRevision
if ($engine -notmatch '^[0-9a-f]{40}$') { throw '无法确定 Flutter 引擎版本' }
$symbols = Join-Path $env:RUNNER_TEMP $engine
$archive = "$symbols.zip"
Invoke-WebRequest "https://storage.googleapis.com/flutter_infra_release/flutter/$engine/windows-x64-release/windows-x64-flutter.zip" -OutFile $archive
Expand-Archive $archive -DestinationPath $symbols -Force
$pdb = Get-Item "$symbols/flutter_windows.dll.pdb"
Write-Host "Flutter $engine $($pdb.FullName)"
$symbolPath = "$symbols;srv*$env:RUNNER_TEMP/symcache*https://msdl.microsoft.com/download/symbols"
foreach ($dump in $dumps) {
  $log = Join-Path $dump.DirectoryName "$($dump.BaseName).log"
  & $cdb -z $dump.FullName -y $symbolPath -logo $log -c '.reload /f flutter_windows.dll; lmvm flutter_windows; !analyze -v; .ecxr; r; kv; ~*k; q'
  if ($LASTEXITCODE -ne 0) { throw "cdb 分析失败 $($dump.Name) $LASTEXITCODE" }
}
