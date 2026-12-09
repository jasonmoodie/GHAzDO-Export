#requires -Version 7.0
param(
    [string] $PlaywrightModulePath = 'playwright',
    [string] $BrowserExecutablePath = ''
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '..\scripts\Reporting.ps1')
. (Join-Path $PSScriptRoot 'Fixtures.ps1')
$temporaryDirectory = Join-Path ([IO.Path]::GetTempPath()) "ghazdo-browser-$([guid]::NewGuid().ToString('N'))"
try {
    $complete = Write-AdoReport -Run (Get-TestRun) -OutputPath (Join-Path $temporaryDirectory 'complete')
    $partial = Write-AdoReport -Run (Get-TestRun -Partial) -OutputPath (Join-Path $temporaryDirectory 'partial')
    $empty = Write-AdoReport -Run (Get-TestRun -Empty) -OutputPath (Join-Path $temporaryDirectory 'empty')
    $volume = Write-AdoReport -Run (Get-TestRun -Volume) -OutputPath (Join-Path $temporaryDirectory 'volume')
    $partialEmpty = Write-AdoReport -Run (Get-TestRun -Partial -Empty) -OutputPath (Join-Path $temporaryDirectory 'partial-empty')
    $closedRun = Get-TestRun
    $closedRun.Alerts = @($closedRun.Alerts | Where-Object State -In 'fixed', 'dismissed')
    $closed = Write-AdoReport -Run $closedRun -OutputPath (Join-Path $temporaryDirectory 'closed')
    if (-not $BrowserExecutablePath) { $BrowserExecutablePath = '--default' }
    & node (Join-Path $PSScriptRoot 'browser-report.cjs') $PlaywrightModulePath $BrowserExecutablePath $complete $partial $empty $volume $partialEmpty $closed
    if ($LASTEXITCODE -ne 0) { throw 'Browser report validation failed.' }
}
finally {
    if (Test-Path -LiteralPath $temporaryDirectory) {
        Remove-Item -LiteralPath $temporaryDirectory -Recurse -Force
    }
}
