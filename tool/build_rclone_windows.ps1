# 仅 CI 使用：构建 Windows x64 版 rclone 可执行文件。
# 用法: pwsh -File tool/build_rclone_windows.ps1
$ErrorActionPreference = 'Stop'

$root = Split-Path -Parent $PSScriptRoot
$src = Join-Path $root 'lib_rclone-1.76.0'
$out = Join-Path $root 'windows/runtime/rclone.exe'

New-Item -ItemType Directory -Force (Split-Path $out) | Out-Null
Push-Location $src
try {
    $env:GOOS = 'windows'
    $env:GOARCH = 'amd64'
    $env:CGO_ENABLED = '0'
    go build -trimpath -ldflags '-s -w -X github.com/rclone/rclone/fs.Version=v1.76.0-qb' -o $out .
}
finally {
    Pop-Location
}

$hash = (Get-FileHash $out -Algorithm SHA256).Hash.ToLower()
"$hash  $out" | Out-File -Encoding ascii "$out.sha256"
Write-Host "已生成: $out"
