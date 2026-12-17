param(
  [Parameter(Mandatory)] [string] $Compiler,
  [string] $ReleaseDir = 'build/windows/x64/runner/Release',
  [string] $OutputDir = 'dist'
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$compilerFile = Get-Item -LiteralPath $Compiler
$release = (Resolve-Path -LiteralPath $ReleaseDir).Path
$output = (New-Item -ItemType Directory -Path $OutputDir -Force).FullName
$pubspec = Get-Content -Raw -LiteralPath (Join-Path $PSScriptRoot '../pubspec.yaml')
if ($pubspec -notmatch '(?m)^version:\s*(\d+\.\d+\.\d+)\+(\d+)\s*$') {
  throw 'pubspec.yaml 必须使用 主版本.次版本.修订号+构建号。'
}
$version = $Matches[1]
$fileVersion = "$version.$($Matches[2])"
if ($env:GITHUB_REF_TYPE -eq 'tag' -and $env:GITHUB_REF_NAME -ne "v$version") {
  throw "标签 $env:GITHUB_REF_NAME 与 pubspec.yaml 版本 $version 不一致"
}
$app = Join-Path $release 'TranSnap.exe'
$helper = Join-Path $release 'transnap-mcp.exe'
foreach ($path in @($app, $helper, 'flutter_windows.dll', 'data/app.so', 'data/icudtl.dat',
                    'data/flutter_assets/AssetManifest.bin', 'data/flutter_assets/NativeAssetsManifest.json',
                    'sherpa-onnx-c-api.dll', 'onnxruntime.dll',
                    'WinSparkle.dll', 'auto_updater_winsparkle_plugin.dll',
                    'sqlite3.dll', 'msvcp140.dll', 'vcruntime140.dll', 'vcruntime140_1.dll')) {
  $file = if ([IO.Path]::IsPathRooted($path)) { $path } else { Join-Path $release $path }
  if (-not (Test-Path -LiteralPath $file -PathType Leaf) -or (Get-Item -LiteralPath $file).Length -eq 0) {
    throw "发布文件缺失或为空 $file"
  }
}
foreach ($binary in Get-ChildItem -LiteralPath $release -File) {
  if ($binary.Extension -notin '.exe', '.dll') { continue }
  $pe = [Reflection.PortableExecutable.PEReader]::new($binary.OpenRead())
  try {
    if ($pe.PEHeaders.CoffHeader.Machine -ne [Reflection.PortableExecutable.Machine]::Amd64) {
      throw "发布目录包含非 x64 程序或依赖 $($binary.Name)"
    }
  } finally {
    $pe.Dispose()
  }
}
$info = (Get-Item -LiteralPath $app).VersionInfo
$compiled = "$($info.FileMajorPart).$($info.FileMinorPart).$($info.FileBuildPart).$($info.FilePrivatePart)"
if ($fileVersion -ne $compiled) { throw "程序版本 $compiled 与 pubspec.yaml $fileVersion 不匹配" }

& $compilerFile.FullName "/DAppVersion=$version" "/DFileVersion=$fileVersion" "/DReleaseDir=$release" "/O$output" (Join-Path $PSScriptRoot 'windows-installer.iss')
if ($LASTEXITCODE -ne 0) { throw "Inno Setup 编译失败，退出码 $LASTEXITCODE" }
$installer = Join-Path $output 'TranSnap-Setup.exe'
$hash = (Get-FileHash -Algorithm SHA256 -LiteralPath $installer).Hash.ToLowerInvariant()
[IO.File]::WriteAllText("$installer.sha256", "$hash  TranSnap-Setup.exe`n", [Text.Encoding]::ASCII)
Write-Host "已生成 $installer，SHA-256 $hash"
