function Get-TestAlert {
    param([int] $Id = 1, [string] $Severity = 'critical', [string] $State = 'active')
    return @{
        alertId = $Id; alertType = 'dependency'; title = "Finding $Id"
        severity = $Severity; state = $State; firstSeenDate = '2026-01-01T00:00:00Z'
        lastSeenDate = '2026-01-09T00:00:00Z'; introducedDate = '2025-12-01T00:00:00Z'
        gitRef = 'refs/heads/main'; confidence = 'high'; tools = @(@{ name = 'Scanner A' }, @{ name = 'Scanner B' })
    }
}

function Get-TestRun {
    param([switch] $Partial, [switch] $Empty, [switch] $Volume)

    $rows = [Collections.Generic.List[object]]::new()
    if (-not $Empty) {
        $definitions = @(
            @{ Severity = 'critical'; State = 'active'; Date = '2026-01-01T00:00:00Z'; Type = 'dependency' }
            @{ Severity = 'high'; State = 'active'; Date = '2026-01-05T00:00:00Z'; Type = 'code' }
            @{ Severity = 'low'; State = 'fixed'; Date = '2026-01-02T00:00:00Z'; Type = 'dependency' }
            @{ Severity = 'medium'; State = 'dismissed'; Date = '2026-01-02T00:00:00Z'; Type = 'code' }
            @{ Severity = 'new-severity'; State = 'active'; Date = ''; Type = 'secret' }
            @{ Severity = 'medium'; State = 'active'; Date = '2027-01-01T00:00:00Z'; Type = 'code' }
            @{ Severity = 'high'; State = 'active'; Date = 'invalid'; Type = 'secret' }
            @{ Severity = ''; State = 'new-state'; Date = ''; Type = '' }
        )
        $count = if ($Volume) { 58 } else { $definitions.Count }
        for ($i = 0; $i -lt $count; $i++) {
            $definition = $definitions[$i % $definitions.Count]
            $secondProject = $i -eq 1
            $rows.Add([pscustomobject][ordered]@{
                ProjectName = $(if ($secondProject) { 'API' } else { 'Web & UI' })
                RepositoryName = $(if ($secondProject) { 'Service' } else { 'Portal' })
                RepositoryId = $(if ($secondProject) { 'r2' } else { 'r1' })
                AlertId = $i + 1
                AlertType = $definition.Type
                Title = $(if ($i -eq 6) { '</script><img src=x onerror="globalThis.injected=true"> caf' + [char]0xe9 } else { "Finding $($i + 1)" })
                Severity = $definition.Severity
                State = $definition.State
                Tool = 'Scanner A; Scanner B'
                FirstDetectionDate = $definition.Date
                LastDetectionDate = '2026-01-09T00:00:00Z'
                IntroductionDate = ''
                GitRef = 'refs/heads/main'
                Confidence = 'high'
                AlertUrl = "https://dev.azure.com/TestOrg/p1/_git/r1/alerts?alertId=$($i + 1)"
                FixedDate = $(if ($definition.State -eq 'fixed') { '2026-01-08T00:00:00Z' } else { '' })
                DismissalType = $(if ($definition.State -eq 'dismissed') { 'acceptedRisk' } else { '' })
            })
        }
    }
    return [ordered]@{
        Organization = 'TestOrg'; CollectionStartedAt = '2026-01-09T23:59:50Z'; CollectedAt = '2026-01-10T00:00:00Z'; RequestedProjects = @()
        Projects = @(@{ Id = 'p1'; Name = 'Web & UI' }, @{ Id = 'p2'; Name = 'API' })
        Repositories = @(
            @{ Id = 'r1'; ProjectName = 'Web & UI'; Name = 'Portal'; Complete = $true; AutofixPullRequestsRead = (-not $Partial)
                Enablement = [ordered]@{ SecretProtection = $true; PushProtection = $true; CodeSecurity = $true; CodeQLDefaultSetup = $true; DependencyScanning = $true; Autofix = $true; MalwareAlerts = $null } }
            @{ Id = 'r2'; ProjectName = 'API'; Name = 'Service'; Complete = (-not $Partial); Enablement = $null }
            @{ Id = 'r3'; ProjectName = 'API'; Name = 'Empty repository'; Complete = (-not $Partial)
                Enablement = [ordered]@{ SecretProtection = $true; PushProtection = $false; CodeSecurity = $false; CodeQLDefaultSetup = $false; DependencyScanning = $false; Autofix = $false; MalwareAlerts = $false } }
        )
        Alerts = $rows
        AutofixPullRequests = @(
            foreach ($pull in @(@(11, 'active', '2026-01-03T00:00:00Z'), @(12, 'completed', '2025-12-20T00:00:00Z'), @(13, 'completed', '2026-01-08T00:00:00Z'), @(14, 'abandoned', 'invalid'))) {
                [pscustomobject][ordered]@{ ProjectName = 'Web & UI'; RepositoryName = 'Portal'; RepositoryId = 'r1'; PullRequestId = $pull[0]; Status = $pull[1]; CreationDate = $pull[2]; ClosedDate = $null }
            }
        )
        Errors = @(if ($Partial) {
            foreach ($name in 'Service', 'Empty repository') {
                @{ Scope = 'Alerts'; Project = 'API'; Repository = $name; Message = 'Azure DevOps request failed (HTTP 403).' }
            }
            @{ Scope = 'Autofix pull requests'; Project = 'Web & UI'; Repository = 'Portal'; Message = 'Azure DevOps request failed (HTTP 403).' }
        })
    }
}
