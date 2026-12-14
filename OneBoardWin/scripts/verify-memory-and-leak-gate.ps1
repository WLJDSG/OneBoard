<#
.SYNOPSIS
    OneBoard Windows Phase 5 自动化性能与内存回归门禁脚本。
.DESCRIPTION
    1. 运行全量 xUnit 回归测试（含 100 次启停零泄漏与共享内存测试）；
    2. 启动 Release 版 OneBoard.exe 采样空载基线 JSON；
    3. 严格校核冷启动 <= 1500ms 与空载 PrivateMemoryMb <= 50MB 门禁，超标直接返回非零退出码。
#>
param(
    [double]$MaxIdlePrivateMemoryMb = 50.0,
    [double]$MaxManagedStartupMs = 1500.0,
    [string]$ReportPath = "OneBoardWin\installer\output\phase5-gate-report.json"
)

$ErrorActionPreference = "Stop"

Write-Host "[1/3] Running full OneBoardWin xUnit regression suite..."
dotnet test OneBoardWin\OneBoardWin.sln -c Release --logger "console;verbosity=minimal"

$baselineFile = Join-Path ([System.IO.Path]::GetTempPath()) "oneboard-phase5-baseline.json"
if (Test-Path $baselineFile) { Remove-Item $baselineFile -Force }

Write-Host "[2/3] Sampling idle host startup & PrivateMemorySize64 baseline..."
dotnet run --project OneBoardWin\src\OneBoard.App\OneBoard.App.csproj -c Release --no-build -- `
    --sample-baseline --exit-after-ms 3000 --output $baselineFile

if (-not (Test-Path $baselineFile)) {
    throw "Baseline file was not generated at $baselineFile"
}

$baseline = Get-Content $baselineFile -Raw | ConvertFrom-Json
$memPassed = ($baseline.privateMemoryMb -le $MaxIdlePrivateMemoryMb)
$startupPassed = ($baseline.managedStartupMs -le $MaxManagedStartupMs)

$report = [ordered]@{
    checkedAtUtc = (Get-Date).ToUniversalTime().ToString("o")
    privateMemoryMb = $baseline.privateMemoryMb
    workingSetMb = $baseline.workingSetMb
    managedStartupMs = $baseline.managedStartupMs
    maxIdlePrivateMemoryMb = $MaxIdlePrivateMemoryMb
    maxManagedStartupMs = $MaxManagedStartupMs
    memoryGatePassed = $memPassed
    startupGatePassed = $startupPassed
    overallPassed = ($memPassed -and $startupPassed)
}

$reportDir = Split-Path -Parent $ReportPath
if ($reportDir -and -not (Test-Path $reportDir)) {
    New-Item -ItemType Directory -Force -Path $reportDir | Out-Null
}
$report | ConvertTo-Json -Depth 4 | Set-Content -Path $ReportPath -Encoding UTF8

Write-Host "[3/3] Phase 5 Gate Report ($ReportPath):"
Get-Content $ReportPath

if (-not $report.overallPassed) {
    throw "Phase 5 performance/memory gate FAILED! PrivateMemory=$($baseline.privateMemoryMb)MB (limit $MaxIdlePrivateMemoryMb MB), Startup=$($baseline.managedStartupMs)ms (limit $MaxManagedStartupMs ms)."
}

Write-Host "Phase 5 performance & memory gate PASSED."
