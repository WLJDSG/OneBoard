<#
.SYNOPSIS
    打包 OneBoard Windows 绿色便携版 (.zip) 并校验基础包体积预算（30–50MB）。
.EXAMPLE
    pwsh -File OneBoardWin/installer/pack-portable.ps1 -Runtime win-arm64 -Version 0.1.0
#>
[CmdletBinding()]
param(
    [ValidateSet("win-x64", "win-arm64")]
    [string]$Runtime = "win-x64",
    [string]$Version = "0.1.0",
    [switch]$SelfContained = $false
)

$ErrorActionPreference = "Stop"

$repoRoot = Resolve-Path (Join-Path $PSScriptRoot "..\..")
$appProj = Join-Path $repoRoot "OneBoardWin\src\OneBoard.App\OneBoard.App.csproj"
$publishDir = Join-Path $PSScriptRoot "output\publish\$Runtime"
$outputDir = Join-Path $PSScriptRoot "output"
$zipName = "OneBoard-Portable-$Runtime-$Version.zip"
$zipPath = Join-Path $outputDir $zipName

if (Test-Path $publishDir) {
    Remove-Item -Recurse -Force $publishDir
}
New-Item -ItemType Directory -Force -Path $outputDir | Out-Null

$selfContainedArg = if ($SelfContained) { "true" } else { "false" }

Write-Host "Publishing OneBoard.App ($Runtime, SelfContained=$selfContainedArg)..."
dotnet publish $appProj `
    -c Release `
    -r $Runtime `
    --self-contained $selfContainedArg `
    -p:Version=$Version `
    -o $publishDir

# 便携模式标记文件（后续由宿主识别并重定向配置目录至程序同级 data/）
Set-Content -Path (Join-Path $publishDir ".portable") -Value "portable=true" -Encoding UTF8

if (Test-Path $zipPath) {
    Remove-Item -Force $zipPath
}

Compress-Archive -Path (Join-Path $publishDir "*") -DestinationPath $zipPath -CompressionLevel Optimal

$zipInfo = Get-Item $zipPath
$sizeMb = [Math]::Round($zipInfo.Length / 1MB, 2)
$sha256 = (Get-FileHash -Path $zipPath -Algorithm SHA256).Hash.ToLowerInvariant()

Set-Content -Path "$zipPath.sha256" -Value "$sha256  $zipName" -Encoding ASCII

Write-Host "Portable package created: $zipPath"
Write-Host "Size: $sizeMb MB (Phase 0 base package target: 30-50 MB)"
Write-Host "SHA-256: $sha256"

if ($sizeMb -gt 50) {
    Write-Warning "Package size ($sizeMb MB) exceeds 50 MB base budget. Verify no heavy runtimes/models are bundled."
}
