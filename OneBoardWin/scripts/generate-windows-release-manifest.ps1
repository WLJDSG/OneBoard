<#
.SYNOPSIS
    生成 WLJDSG/OneBoard-Releases 使用的 releases-windows.json 与 SHA256SUMS.txt（与 macOS releases.json 完全隔离）。
#>
param(
    [Parameter(Mandatory = $true)]
    [string]$Version,
    [Parameter(Mandatory = $true)]
    [string]$ArtifactsDir,
    [string]$BaseDownloadUrl = "",
    [string]$Notes = "OneBoard for Windows release",
    [string]$OutputJsonPath = ""
)

$ErrorActionPreference = "Stop"

$cleanVersion = $Version.TrimStart("v", "V")
$tag = "win-v$cleanVersion"
if ([string]::IsNullOrWhiteSpace($OutputJsonPath)) {
    $OutputJsonPath = Join-Path $ArtifactsDir "releases-windows.json"
}

function Get-AssetInfo([string]$arch) {
    $installer = Get-ChildItem -Path $ArtifactsDir -Filter "OneBoard-Setup-$arch-*.exe" -ErrorAction SilentlyContinue | Select-Object -First 1
    $portable = Get-ChildItem -Path $ArtifactsDir -Filter "OneBoard-Portable-win-$arch*.zip" -ErrorAction SilentlyContinue | Select-Object -First 1

    if (-not $installer -and -not $portable) {
        return $null
    }

    $prefix = if ([string]::IsNullOrWhiteSpace($BaseDownloadUrl)) { "" } else { $BaseDownloadUrl.TrimEnd("/") + "/" }
    return [ordered]@{
        arch = $arch
        installerUrl = if ($installer) { "$prefix$($installer.Name)" } else { "" }
        installerSha256 = if ($installer) { (Get-FileHash -Path $installer.FullName -Algorithm SHA256).Hash.ToLowerInvariant() } else { "" }
        portableZipUrl = if ($portable) { "$prefix$($portable.Name)" } else { $null }
        portableZipSha256 = if ($portable) { (Get-FileHash -Path $portable.FullName -Algorithm SHA256).Hash.ToLowerInvariant() } else { $null }
    }
}

$assets = @()
foreach ($arch in @("x64", "arm64")) {
    $info = Get-AssetInfo $arch
    if ($null -ne $info) {
        $assets += $info
    }
}

$manifest = [ordered]@{
    version = $cleanVersion
    tag = $tag
    publishedAt = (Get-Date).ToUniversalTime().ToString("o")
    notes = $Notes
    assets = $assets
}

$manifest | ConvertTo-Json -Depth 6 | Set-Content -Path $OutputJsonPath -Encoding UTF8

$sumLines = @()
Get-ChildItem -Path $ArtifactsDir -File | Where-Object { $_.Extension -in @(".exe", ".zip") } | Sort-Object Name | ForEach-Object {
    $hash = (Get-FileHash -Path $_.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
    $sumLines += "$hash  $($_.Name)"
}
$sumLines | Set-Content -Path (Join-Path $ArtifactsDir "SHA256SUMS.txt") -Encoding UTF8

Write-Host "Generated $OutputJsonPath and SHA256SUMS.txt for $tag."
