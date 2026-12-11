[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidOverwritingBuiltInCmdlets', '', Justification = 'Subprocess-only HTTP stub prevents live requests during public-command tests.')]
[CmdletBinding()]
param(
    [string] $OutputPath,
    [ValidateSet('Complete', 'Partial', 'Empty', 'DiscoveryFailure', 'Unauthorized')]
    [string] $Scenario = 'Complete'
)

$env:ADO_PAT = 'fixture-token-not-a-real-credential'
$env:OUTPUT_CSV_FILE = ''
[cultureinfo]::CurrentCulture = [cultureinfo]::GetCultureInfo('en-GB')
$fixtureState = @{ Scenario = $Scenario; AlertCalls = 0 }
function Invoke-WebRequest {
    param($Uri, $Headers, $Method, [switch] $SkipHttpErrorCheck, $TimeoutSec)
    if (-not $Headers.Authorization -or $Method -ne 'Get' -or -not $SkipHttpErrorCheck -or $TimeoutSec -ne 120) {
        throw 'Unexpected HTTP invocation in the fixture.'
    }
    if ($Uri -match '/_apis/projects') {
        if ($fixtureState.Scenario -eq 'DiscoveryFailure') { return @{ StatusCode = 403; Headers = @{}; Content = '{}' } }
        $body = @{ value = @(@{ id = 'p1'; name = 'Project One' }) }
    }
    elseif ($Uri -match '/pullrequests\?') {
        $body = @{ value = @() }
        if ($Uri -match '\$skip=0$') {
            $body.value = @(@{ pullRequestId = 7; sourceRefName = 'refs/heads/copilot-autofix/alert-1'; status = 'active'; creationDate = '2026-06-15T00:00:00Z' })
        }
    }
    elseif ($Uri -match '/_apis/git/repositories') {
        $body = @{ value = @(@{ id = 'r1'; name = 'Repository One' }) }
    }
    elseif ($Uri -match '/enablement\?') {
        if ($fixtureState.Scenario -eq 'Unauthorized') { return @{ StatusCode = 403; Headers = @{}; Content = '{"message":"do not echo server payload"}' } }
        $body = @{ codeSecurityFeatures = @{ codeSecurityEnabled = $true; autofixEnabled = $true }; secretProtectionFeatures = @{ secretProtectionEnabled = $true; blockPushes = $true } }
    }
    else {
        $fixtureState.AlertCalls++
        if ($fixtureState.Scenario -eq 'Unauthorized' -or ($fixtureState.Scenario -eq 'Partial' -and $fixtureState.AlertCalls -gt 1)) {
            return @{ StatusCode = 403; Headers = @{}; Content = '{"message":"do not echo server payload"}' }
        }
        $body = @{ value = @() }
        if ($fixtureState.Scenario -ne 'Empty') {
            $seen = [DateTimeOffset]::UtcNow
            $body.value = @(@{
                alertId = 1; title = 'Fixture alert'; alertType = 'code'; severity = 'high'; state = 'active'
                firstSeenDate = $seen.ToString('o'); lastSeenDate = $seen.ToOffset([TimeSpan]::FromHours(2)).ToString('o')
                introducedDate = '2025-12-01T04:30:45.1234567+04:30'; tools = @(@{ name = 'CodeQL' })
            })
        }
    }
    $responseHeaders = @{}
    if ($fixtureState.Scenario -eq 'Partial' -and $Uri -match '/alerts\?') { $responseHeaders['x-ms-continuationtoken'] = @('page 2') }
    return @{ StatusCode = 200; Headers = $responseHeaders; Content = (ConvertTo-Json -InputObject $body -Depth 6) }
}

$global:LASTEXITCODE = 37
& (Join-Path $PSScriptRoot '..\Export-Alerts.ps1') -Organization TestOrg -Authentication Pat -OutputPath $OutputPath
exit $LASTEXITCODE
