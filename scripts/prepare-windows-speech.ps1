$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$archive = 'sherpa-onnx-v1.12.25-win-x64-shared-MD-Release-no-tts.tar.bz2'
$destination = Join-Path $PSScriptRoot '../build'
New-Item -ItemType Directory -Force $destination | Out-Null
$file = Join-Path $destination $archive
$checksum = '55896252ff8c7c5b636777f1870382dcf121342c294cae0ab493f308538d706f'
if (-not (Test-Path -LiteralPath $file -PathType Leaf) -or (Get-FileHash $file -Algorithm SHA256).Hash -ne $checksum) {
  Invoke-WebRequest "https://github.com/k2-fsa/sherpa-onnx/releases/download/v1.12.25/$archive" -OutFile $file
}
if ((Get-FileHash $file -Algorithm SHA256).Hash -ne $checksum) {
  throw 'sherpa-onnx SHA-256 不一致'
}
$root = New-Item -ItemType Directory -Force (Join-Path $destination 'sherpa-onnx')
tar -xf $file -C $root.FullName --strip-components 1
if ($LASTEXITCODE -ne 0) { throw '无法解压 sherpa-onnx' }
foreach ($path in @('include/sherpa-onnx/c-api/c-api.h', 'lib/sherpa-onnx-c-api.lib', 'lib/sherpa-onnx-c-api.dll', 'lib/onnxruntime.dll')) {
  if (-not (Test-Path (Join-Path $root.FullName $path) -PathType Leaf)) { throw "缺少 $path" }
}
