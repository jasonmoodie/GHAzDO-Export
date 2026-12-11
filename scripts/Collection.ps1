function Get-AdoOrganizationName {
    param([string] $Organization)

    $name = $Organization.Trim()
    if ($name -match '^https://dev\.azure\.com/([^/?#]+)/?$') {
        $name = $Matches[1]
    }
    if ($name -notmatch '^[A-Za-z0-9][A-Za-z0-9-]*$') {
        throw 'Specify an Azure DevOps organization name or https://dev.azure.com/Organization URL.'
    }
    return $name
}

function Get-AdoAuthorizationHeader {
    param([ValidateSet('AzureCli', 'Pat')][string] $Authentication)

    if ($Authentication -eq 'AzureCli') {
        $token = $null
        if (Get-Command az -ErrorAction SilentlyContinue) {
            # Native stderr can contain account details; report only our own diagnostic.
            try {
                $token = & az account get-access-token --resource '499b84ac-1321-427f-aa17-267ca6975798' --query accessToken --output tsv 2>$null
                if ($LASTEXITCODE -ne 0) { $token = $null }
            }
            catch {
                Write-Verbose 'Azure CLI token acquisition failed.'
            }
        }
        if ($token -is [string] -and -not [string]::IsNullOrWhiteSpace($token) -and $token.Trim() -notmatch '\s') {
            return @{ Authorization = "Bearer $($token.Trim())" }
        }
        if ([string]::IsNullOrWhiteSpace($env:ADO_PAT)) {
            throw 'Azure CLI token acquisition failed. Run az login, or set ADO_PAT and use -Authentication Pat.'
        }
        Write-Warning 'Azure CLI token acquisition failed; falling back to the identity associated with ADO_PAT.'
    }
    if ([string]::IsNullOrWhiteSpace($env:ADO_PAT)) {
        throw 'PAT authentication requires the ADO_PAT environment variable.'
    }
    $encoded = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes(":$env:ADO_PAT"))
    return @{ Authorization = "Basic $encoded" }
}

function Invoke-AdoRequest {
    param([string] $Uri, [hashtable] $Headers)

    for ($attempt = 0; $attempt -lt 4; $attempt++) {
        try {
            $response = Invoke-WebRequest -Uri $Uri -Headers $Headers -Method Get -SkipHttpErrorCheck -TimeoutSec 120 -ErrorAction Stop
        }
        catch {
            throw 'Azure DevOps request failed before a response was received. Check network connectivity and retry.'
        }
        $status = [int] $response.StatusCode
        if ($status -ge 200 -and $status -lt 300) {
            try {
                $body = ConvertFrom-Json -InputObject $response.Content -AsHashtable -ErrorAction Stop
            }
            catch {
                throw 'Azure DevOps returned an invalid JSON response.'
            }
            return @{ Body = $body; Headers = $response.Headers }
        }
        if ($status -notin 429, 502, 503, 504 -or $attempt -eq 3) {
            throw "Azure DevOps request failed (HTTP $status). Verify organization access and Advanced Security read permissions."
        }
        $delay = [math]::Pow(2, $attempt + 1)
        $retryAfter = @($response.Headers['Retry-After'])[0]
        $seconds = 0
        $retryDate = [DateTimeOffset]::MinValue
        if ([int]::TryParse([string] $retryAfter, [ref] $seconds)) {
            $delay = [math]::Max($delay, $seconds)
        }
        elseif ([DateTimeOffset]::TryParse([string] $retryAfter, [ref] $retryDate)) {
            $delay = [math]::Max($delay, [math]::Ceiling(($retryDate - [DateTimeOffset]::UtcNow).TotalSeconds))
        }
        Write-Warning "Azure DevOps returned HTTP $status; retrying in $delay seconds (retry $($attempt + 1)/3)."
        Start-Sleep -Seconds $delay
    }
}

function Get-AdoPagedItem {
    param([string] $Uri, [hashtable] $Headers)

    $token = $null
    $seenTokens = [Collections.Generic.HashSet[string]]::new()
    do {
        $pageUri = $Uri
        if ($token) { $pageUri += '&continuationToken=' + [Uri]::EscapeDataString($token) }
        $response = Invoke-AdoRequest -Uri $pageUri -Headers $Headers
        if ($response.Body -isnot [Collections.IDictionary] -or -not $response.Body.Contains('value') -or $response.Body.value -isnot [Collections.IList]) {
            throw 'Azure DevOps returned a list response without an items array.'
        }
        $token = [string] (@($response.Headers['x-ms-continuationtoken'])[0])
        if ($token -and -not $seenTokens.Add($token)) {
            throw 'Azure DevOps repeated a continuation token; collection stopped to avoid an infinite loop.'
        }
        foreach ($item in $response.Body.value) {
            if ($item -isnot [Collections.IDictionary]) { throw 'Azure DevOps returned a list item that is not an object.' }
            $item
        }
    } while ($token)
}

function Get-AdoSkipPagedItem {
    param([string] $Uri, [hashtable] $Headers, [string] $KeyName, [int] $PageSize = 500)

    # Git list APIs such as pull requests page with $top/$skip and may cap $top, so read until an empty page.
    # Newest-first lists shift when an item is created between requests, so a page can repeat items already read.
    $skip = 0
    $seenKeys = [Collections.Generic.HashSet[string]]::new()
    while ($true) {
        $response = Invoke-AdoRequest -Uri "$Uri&`$top=$PageSize&`$skip=$skip" -Headers $Headers
        if ($response.Body -isnot [Collections.IDictionary] -or -not $response.Body.Contains('value') -or $response.Body.value -isnot [Collections.IList]) {
            throw 'Azure DevOps returned a list response without an items array.'
        }
        $items = $response.Body.value
        if ($items.Count -eq 0) { return }
        $newItems = 0
        foreach ($item in $items) {
            if ($item -isnot [Collections.IDictionary]) { throw 'Azure DevOps returned a list item that is not an object.' }
            $key = [string] $item[$KeyName]
            if ([string]::IsNullOrWhiteSpace($key)) { throw "Azure DevOps returned a list item without a $KeyName value." }
            if (-not $seenKeys.Add($key)) { continue }
            $newItems++
            $item
        }
        if ($newItems -eq 0) {
            throw 'Azure DevOps repeated a full page of list items while paging; collection stopped to avoid an infinite loop.'
        }
        # Advance by every position read, including repeats, because skip counts positions in the shifted list.
        $skip += $items.Count
    }
}

function Test-AdoAutofixPullRequest {
    param([Collections.IDictionary] $PullRequest)

    if ([string] $PullRequest.sourceRefName -like 'refs/heads/copilot-autofix/*') { return $true }
    foreach ($label in @($PullRequest.labels)) {
        if ($label -is [Collections.IDictionary] -and [string] $label.name -eq 'Copilot Autofix') { return $true }
    }
    return $false
}

function ConvertTo-AdoEnablement {
    param($Settings)

    if ($Settings -isnot [Collections.IDictionary]) {
        throw 'Azure DevOps returned an invalid feature enablement response.'
    }
    # Only explicit booleans count; anything else is reported as unknown rather than disabled.
    $flag = {
        param([string] $Group, [string] $Name)
        $features = $Settings[$Group]
        if ($features -is [Collections.IDictionary] -and $features[$Name] -is [bool]) { return $features[$Name] }
        return $null
    }
    return [ordered]@{
        SecretProtection = & $flag 'secretProtectionFeatures' 'secretProtectionEnabled'
        PushProtection = & $flag 'secretProtectionFeatures' 'blockPushes'
        CodeSecurity = & $flag 'codeSecurityFeatures' 'codeSecurityEnabled'
        CodeQLDefaultSetup = & $flag 'codeSecurityFeatures' 'codeQLEnabled'
        DependencyScanning = & $flag 'codeSecurityFeatures' 'dependencyScanningInjectionEnabled'
        Autofix = & $flag 'codeSecurityFeatures' 'autofixEnabled'
        MalwareAlerts = & $flag 'codeSecurityFeatures' 'malwareAlertsEnabled'
    }
}

function Get-AdoAlertCollection {
    param([string] $Organization, [string[]] $Project, [hashtable] $Headers)

    $run = [ordered]@{
        Organization = $Organization
        CollectionStartedAt = [DateTimeOffset]::UtcNow.ToString('o')
        RequestedProjects = @($Project | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
        Projects = [Collections.Generic.List[object]]::new()
        Repositories = [Collections.Generic.List[object]]::new()
        Alerts = [Collections.Generic.List[object]]::new()
        AutofixPullRequests = [Collections.Generic.List[object]]::new()
        Errors = [Collections.Generic.List[object]]::new()
    }
    $base = "https://dev.azure.com/$Organization"
    $projects = [Collections.Generic.List[object]]::new()
    try {
        Get-AdoPagedItem -Uri "$base/_apis/projects?api-version=7.1&`$top=100" -Headers $Headers |
            ForEach-Object {
                if ([string]::IsNullOrWhiteSpace($_.id) -or [string]::IsNullOrWhiteSpace($_.name)) {
                    throw 'Project discovery returned a project without an ID or name.'
                }
                $projects.Add($_)
            }
    }
    catch {
        $run.Errors.Add(@{ Scope = 'Project discovery'; Project = ''; Repository = ''; Message = $_.Exception.Message })
    }
    foreach ($requested in $Project) {
        if ($requested -notin $projects.name) {
            $run.Errors.Add(@{ Scope = 'Project selection'; Project = $requested; Repository = ''; Message = 'Requested project was not discovered. Check the name, access permissions, and discovery errors.' })
        }
    }
    foreach ($currentProject in $projects) {
        if ($Project.Count -gt 0 -and $currentProject.name -notin $Project) { continue }
        $run.Projects.Add(@{ Id = $currentProject.id; Name = $currentProject.name })
        Write-Verbose "Collecting project: $($currentProject.name)"
        $projectId = [Uri]::EscapeDataString($currentProject.id)
        $repos = [Collections.Generic.List[object]]::new()
        try {
            Get-AdoPagedItem -Uri "$base/$projectId/_apis/git/repositories?api-version=7.1" -Headers $Headers |
                ForEach-Object {
                    if ([string]::IsNullOrWhiteSpace($_.id) -or [string]::IsNullOrWhiteSpace($_.name)) {
                        throw 'Repository discovery returned a repository without an ID or name.'
                    }
                    $repos.Add($_)
                }
        }
        catch {
            $run.Errors.Add(@{ Scope = 'Repository discovery'; Project = $currentProject.name; Repository = ''; Message = $_.Exception.Message })
        }
        foreach ($repo in $repos) {
            $coverage = @{ ProjectName = $currentProject.name; Name = $repo.name; Id = $repo.id; Complete = $false; Enablement = $null; AutofixPullRequestsRead = $null }
            $run.Repositories.Add($coverage)
            $repoId = [Uri]::EscapeDataString($repo.id)
            $uri = "https://advsec.dev.azure.com/$Organization/$projectId/_apis/alert/repositories/$repoId/alerts?api-version=7.2-preview.1&top=1000&criteria.onlyDefaultBranch=true&criteria.confidenceLevels=high&criteria.confidenceLevels=other"
            try {
                Get-AdoPagedItem -Uri $uri -Headers $Headers | ForEach-Object {
                    $alert = $_
                    if ([string]::IsNullOrWhiteSpace([string] $alert.alertId)) {
                        throw 'Azure DevOps returned an alert without an ID.'
                    }
                    $run.Alerts.Add([pscustomobject][ordered]@{
                        ProjectName = $currentProject.name
                        RepositoryName = $repo.name
                        RepositoryId = $repo.id
                        AlertId = $alert.alertId
                        AlertType = $alert.alertType
                        Title = $alert.title
                        Severity = $alert.severity
                        State = $alert.state
                        Tool = (@($alert.tools | ForEach-Object { $_.name }) -join '; ')
                        FirstDetectionDate = $alert.firstSeenDate
                        LastDetectionDate = $alert.lastSeenDate
                        IntroductionDate = $alert.introducedDate
                        GitRef = $alert.gitRef
                        Confidence = $alert.confidence
                        AlertUrl = "$base/$projectId/_git/$repoId/alerts?alertId=$([Uri]::EscapeDataString([string] $alert.alertId))"
                        FixedDate = $alert.fixedDate
                        DismissalType = $(if ($alert.dismissal -is [Collections.IDictionary]) { $alert.dismissal.dismissalType })
                    })
                }
                $coverage.Complete = $true
            }
            catch {
                $run.Errors.Add(@{ Scope = 'Alerts'; Project = $currentProject.name; Repository = $repo.name; Message = $_.Exception.Message })
            }
            try {
                $enablementUri = "https://advsec.dev.azure.com/$Organization/$projectId/_apis/management/repositories/$repoId/enablement?includeAllProperties=true&api-version=7.2-preview.3"
                $coverage.Enablement = ConvertTo-AdoEnablement -Settings (Invoke-AdoRequest -Uri $enablementUri -Headers $Headers).Body
            }
            catch {
                $run.Errors.Add(@{ Scope = 'Feature enablement'; Project = $currentProject.name; Repository = $repo.name; Message = $_.Exception.Message })
            }
            # Autofix requires Code Security, and organization or project Autofix settings apply to every repository in scope.
            if ($coverage.Enablement -and $coverage.Enablement.CodeSecurity -eq $true -and $coverage.Enablement.Autofix -eq $true) {
                $coverage.AutofixPullRequestsRead = $false
                $found = [Collections.Generic.List[object]]::new()
                Write-Verbose "Reading Autofix pull requests: $($currentProject.name) / $($repo.name)"
                try {
                    # minTime filters on creation date by default; the Autofix preview started in June 2026.
                    $pullRequestUri = "$base/$projectId/_apis/git/repositories/$repoId/pullrequests?searchCriteria.status=all&searchCriteria.minTime=2026-01-01T00:00:00Z&api-version=7.1"
                    Get-AdoSkipPagedItem -Uri $pullRequestUri -Headers $Headers -KeyName 'pullRequestId' | ForEach-Object {
                        if (Test-AdoAutofixPullRequest $_) {
                            $found.Add([pscustomobject][ordered]@{
                                ProjectName = $currentProject.name
                                RepositoryName = $repo.name
                                RepositoryId = $repo.id
                                PullRequestId = $_.pullRequestId
                                Status = $_.status
                                CreationDate = $_.creationDate
                                ClosedDate = $_.closedDate
                            })
                        }
                    }
                    $coverage.AutofixPullRequestsRead = $true
                }
                catch {
                    $run.Errors.Add(@{ Scope = 'Autofix pull requests'; Project = $currentProject.name; Repository = $repo.name; Message = $_.Exception.Message })
                }
                # Keep matches from pages read before a failure, as alert collection does.
                $run.AutofixPullRequests.AddRange($found)
            }
        }
    }
    $run.CollectedAt = [DateTimeOffset]::UtcNow.ToString('o')
    return $run
}
