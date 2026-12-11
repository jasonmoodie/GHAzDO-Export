#requires -Version 7.0
<#
.SYNOPSIS
Collects Azure DevOps Advanced Security alerts and builds local HTML reports.
.DESCRIPTION
Uses an Azure CLI session by default, or ADO_PAT for PAT authentication.
Reports contain sensitive security findings. Store and share them accordingly.
A partial collection writes reports and exits with code 1. Complete runs exit 0.
.EXAMPLE
.\Export-Alerts.ps1 -Organization MyOrg
.EXAMPLE
.\Export-Alerts.ps1 -Organization MyOrg -Project Web,API -Authentication Pat -OpenReport
#>
[CmdletBinding()]
param(
    [string] $Organization = $env:ADO_ORGANIZATION,
    [string[]] $Project,
    [ValidateNotNullOrEmpty()]
    [string] $OutputPath = (Join-Path $PSScriptRoot 'reports'),
    [ValidateSet('AzureCli', 'Pat')]
    [string] $Authentication = 'AzureCli',
    [switch] $OpenReport
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'scripts\Collection.ps1')
. (Join-Path $PSScriptRoot 'scripts\Reporting.ps1')

try {
    $organizationName = Get-AdoOrganizationName -Organization $Organization
    $headers = Get-AdoAuthorizationHeader -Authentication $Authentication
    $run = Get-AdoAlertCollection -Organization $organizationName -Project $Project -Headers $headers
    $runDirectory = Write-AdoReport -Run $run -OutputPath $OutputPath -CsvPath $env:OUTPUT_CSV_FILE
    Write-Information "Reports saved to: $runDirectory" -InformationAction Continue
    Write-Information "Alerts: $($run.Alerts.Count); Autofix pull requests: $($run.AutofixPullRequests.Count); repositories read completely: $(@($run.Repositories | Where-Object Complete).Count)/$($run.Repositories.Count)" -InformationAction Continue
    if ($OpenReport) {
        Start-Process -FilePath (Join-Path $runDirectory 'security-overview.html')
    }
    if ($run.Errors.Count -gt 0) {
        Write-Warning "PARTIAL collection: $($run.Errors.Count) coverage error(s). Review the coverage section in any HTML report."
        exit 1
    }
    exit 0
}
catch {
    Write-Error -Message $_.Exception.Message -ErrorAction Continue
    exit 1
}
