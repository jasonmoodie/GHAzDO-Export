#requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }
BeforeAll {
    . (Join-Path $PSScriptRoot '..\scripts\Collection.ps1')
    . (Join-Path $PSScriptRoot '..\scripts\Reporting.ps1')
    . (Join-Path $PSScriptRoot 'Fixtures.ps1')
}

Describe 'Local collection contracts' {
    BeforeEach {
        $script:savedPat = $env:ADO_PAT
        $env:ADO_PAT = 'test-token'
    }
    AfterEach { $env:ADO_PAT = $script:savedPat }

    It 'validates organization names and canonical URLs' {
        Get-AdoOrganizationName 'https://dev.azure.com/My-Org/' | Should -Be 'My-Org'
        { Get-AdoOrganizationName 'https://other.example/Org' } | Should -Throw
        { Get-AdoOrganizationName '' } | Should -Throw
        { Get-AdoOrganizationName '../Org' } | Should -Throw
    }

    It 'supports explicit PAT without calling Azure CLI' {
        Mock Get-Command { throw 'CLI must not be queried' } -ParameterFilter { $Name -eq 'az' }
        (Get-AdoAuthorizationHeader Pat).Authorization | Should -Be ('Basic ' + [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes(':test-token')))
    }

    It 'warns when falling back from unavailable Azure CLI to PAT' {
        Mock Get-Command { $null } -ParameterFilter { $Name -eq 'az' }
        Mock Write-Warning {}
        (Get-AdoAuthorizationHeader AzureCli).Authorization | Should -Match '^Basic '
        Assert-MockCalled Write-Warning -Times 1 -Exactly
    }

    It 'fails explicitly without either usable authentication method' {
        $env:ADO_PAT = ''
        Mock Get-Command { $null } -ParameterFilter { $Name -eq 'az' }
        { Get-AdoAuthorizationHeader AzureCli } | Should -Throw
        { Get-AdoAuthorizationHeader Pat } | Should -Throw
    }

    It 'uses the Azure DevOps CLI bearer token rather than the PAT when token acquisition succeeds' {
        function az { $global:LASTEXITCODE = 0; 'fixture-bearer' }
        (Get-AdoAuthorizationHeader AzureCli).Authorization | Should -Be 'Bearer fixture-bearer'
    }

    It 'rejects a whitespace-only CLI token and warns before PAT fallback' {
        function az { $global:LASTEXITCODE = 0; '   ' }
        Mock Write-Warning {}
        (Get-AdoAuthorizationHeader AzureCli).Authorization | Should -Match '^Basic '
        Assert-MockCalled Write-Warning -Times 1 -Exactly
    }

    It 'follows encoded header continuation tokens through empty pages' {
        $script:requestedUris = [Collections.Generic.List[string]]::new()
        Mock Invoke-AdoRequest {
            param($Uri)
            $script:requestedUris.Add($Uri)
            if ($script:requestedUris.Count -eq 1) { return @{ Body = @{ value = @() }; Headers = @{ 'x-ms-continuationtoken' = @('a+b &c') } } }
            return @{ Body = @{ value = @(@{ id = 'last' }) }; Headers = @{} }
        }
        $items = @(Get-AdoPagedItem -Uri 'https://example.test/items?api-version=7.1' -Headers @{})
        $items.Count | Should -Be 1
        $script:requestedUris[1] | Should -Match 'continuationToken=a%2Bb%20%26c$'
    }

    It 'rejects repeated tokens instead of looping forever' {
        Mock Invoke-AdoRequest { @{ Body = @{ value = @() }; Headers = @{ 'x-ms-continuationtoken' = 'repeat' } } }
        { Get-AdoPagedItem -Uri 'https://example.test/items?a=1' -Headers @{} } | Should -Throw
        Assert-MockCalled Invoke-AdoRequest -Times 2 -Exactly
    }

    It 'rejects malformed list responses rather than reporting zero alerts' {
        Mock Invoke-AdoRequest { @{ Body = @{ value = 'not-an-array' }; Headers = @{} } }
        { Get-AdoPagedItem -Uri 'https://example.test/items?a=1' -Headers @{} } | Should -Throw '*items array*'
    }

    It 'honors Retry-After with a bounded retry count and redacts response content' {
        Mock Invoke-WebRequest { @{ StatusCode = 429; Headers = @{ 'Retry-After' = @('9') }; Content = 'sensitive server payload' } }
        Mock Start-Sleep {}
        Mock Write-Warning {}
        $message = ''
        try { Invoke-AdoRequest 'https://example.test' @{} } catch { $message = $_.Exception.Message }
        $message | Should -Match 'HTTP 429'
        $message | Should -Not -Match 'sensitive'
        Assert-MockCalled Invoke-WebRequest -Times 4 -Exactly
        Assert-MockCalled Start-Sleep -Times 3 -Exactly -ParameterFilter { $Seconds -eq 9 }
    }

    It 'does not retry or change authentication after authorization failure' {
        Mock Invoke-WebRequest { @{ StatusCode = 403; Headers = @{}; Content = 'sensitive' } }
        Mock Start-Sleep {}
        { Invoke-AdoRequest 'https://example.test' @{} } | Should -Throw
        Assert-MockCalled Invoke-WebRequest -Times 1 -Exactly
        Assert-MockCalled Start-Sleep -Times 0 -Exactly
    }

    It 'retains earlier alert pages while marking the repository incomplete' {
        Mock Get-AdoPagedItem {
            param($Uri)
            if ($Uri -match '/_apis/projects') { @{ id = 'project id'; name = 'Project A' }; return }
            if ($Uri -match '/_apis/git/repositories') { @{ id = 'repo id'; name = 'Repo A' }; return }
            Get-TestAlert
            throw 'Azure DevOps request failed (HTTP 403).'
        }
        Mock Invoke-AdoRequest {
            @{ Body = @{
                    codeSecurityFeatures = @{ codeSecurityEnabled = $true; codeQLEnabled = $false; malwareAlertsEnabled = $null; autofixEnabled = 'yes' }
                    secretProtectionFeatures = @{ secretProtectionEnabled = $true; blockPushes = $false }
                }; Headers = @{} }
        }
        $run = Get-AdoAlertCollection TestOrg @() @{}
        $run.Alerts.Count | Should -Be 1
        $run.Repositories[0].Complete | Should -Be $false
        $run.Errors.Count | Should -Be 1
        $run.Alerts[0].Tool | Should -Be 'Scanner A; Scanner B'
        $run.Alerts[0].AlertUrl | Should -Match '/project%20id/_git/repo%20id/alerts'
        Assert-MockCalled Get-AdoPagedItem -Times 1 -ParameterFilter { $Uri -match 'criteria\.onlyDefaultBranch=true&criteria\.confidenceLevels=high&criteria\.confidenceLevels=other(&|$)' -and $Uri -notmatch 'confidenceLevels=[^&]*,' }
        Assert-MockCalled Invoke-AdoRequest -Times 1 -Exactly -ParameterFilter { $Uri -match '^https://advsec\.dev\.azure\.com/TestOrg/project%20id/_apis/management/repositories/repo%20id/enablement\?includeAllProperties=true&api-version=7\.2-preview\.3$' }
        $enablement = $run.Repositories[0].Enablement
        $enablement.CodeSecurity | Should -BeTrue
        $enablement.CodeQLDefaultSetup | Should -BeFalse
        $enablement.PushProtection | Should -BeFalse
        $enablement.MalwareAlerts | Should -BeNullOrEmpty
        $enablement.Autofix | Should -BeNullOrEmpty -Because 'non-boolean values are unknown, not enabled'
        $enablement.DependencyScanning | Should -BeNullOrEmpty -Because 'missing values are unknown, not disabled'
    }

    It 'counts only Autofix pull requests in Autofix-enabled repositories and reports read failures' {
        Mock Get-AdoPagedItem {
            param($Uri)
            if ($Uri -match '/_apis/projects') { @{ id = 'p'; name = 'Project A' }; return }
            if ($Uri -match '/_apis/git/repositories\?') { @{ id = 'on'; name = 'Enabled' }; @{ id = 'off'; name = 'Disabled' }; @{ id = 'fail'; name = 'Failing' }; return }
        }
        Mock Invoke-AdoRequest {
            param($Uri)
            if ($Uri -match '/enablement\?') {
                return @{ Body = @{ codeSecurityFeatures = @{ codeSecurityEnabled = $true; autofixEnabled = $Uri -notmatch '/repositories/off/' } }; Headers = @{} }
            }
            if ($Uri -match '/repositories/fail/pullrequests') {
                if ($Uri -match '\$skip=0$') { return @{ Body = @{ value = @(@{ pullRequestId = 9; sourceRefName = 'refs/heads/copilot-autofix/x'; status = 'active' }) }; Headers = @{} } }
                throw 'Azure DevOps request failed (HTTP 403).'
            }
            if ($Uri -match '\$skip=0$') {
                return @{ Body = @{ value = @(
                            @{ pullRequestId = 1; sourceRefName = 'refs/heads/copilot-autofix/alert-1'; status = 'completed'; creationDate = '2026-01-02T00:00:00Z' }
                            @{ pullRequestId = 2; sourceRefName = 'refs/heads/feature'; status = 'active'; labels = @(@{ name = 'Copilot Autofix' }) }
                        ) }; Headers = @{} }
            }
            if ($Uri -match '\$skip=2$') { return @{ Body = @{ value = @(@{ pullRequestId = 3; sourceRefName = 'refs/heads/copilot-autofix-like'; status = 'active' }) }; Headers = @{} } }
            return @{ Body = @{ value = @() }; Headers = @{} }
        }
        $run = Get-AdoAlertCollection TestOrg @() @{}
        (@($run.AutofixPullRequests | ForEach-Object { "$($_.RepositoryName)#$($_.PullRequestId)" }) -join ',') | Should -Be 'Enabled#1,Enabled#2,Failing#9'
        $run.AutofixPullRequests[0].CreationDate | Should -Be '2026-01-02T00:00:00Z'
        (@($run.Repositories | ForEach-Object { "$($_.AutofixPullRequestsRead)" }) -join ',') | Should -Be 'True,,False'
        @($run.Errors).Count | Should -Be 1
        $run.Errors[0].Scope | Should -Be 'Autofix pull requests'
        $run.Errors[0].Repository | Should -Be 'Failing'
        Assert-MockCalled Invoke-AdoRequest -Times 0 -Exactly -ParameterFilter { $Uri -match '/repositories/off/pullrequests' }
        Assert-MockCalled Invoke-AdoRequest -Times 1 -ParameterFilter { $Uri -match '^https://dev\.azure\.com/TestOrg/p/_apis/git/repositories/on/pullrequests\?searchCriteria\.status=all&searchCriteria\.minTime=2026-01-01T00:00:00Z&api-version=7\.1&\$top=500&\$skip=3$' }
    }

    It 'reads pull requests only in repositories with both Code Security and Copilot Autofix enabled' {
        # Organization and project Autofix settings reach every repository in scope, including ones without Code Security.
        $script:codeSecurityFeatures = @{
            both = @{ codeSecurityEnabled = $true; autofixEnabled = $true }
            'no-code-security' = @{ codeSecurityEnabled = $false; autofixEnabled = $true }
            'unknown-code-security' = @{ autofixEnabled = $true }
            'no-autofix' = @{ codeSecurityEnabled = $true; autofixEnabled = $false }
        }
        Mock Get-AdoPagedItem {
            param($Uri)
            if ($Uri -match '/_apis/projects') { @{ id = 'p1'; name = 'Mixed' }; @{ id = 'p2'; name = 'Autofix off' }; return }
            if ($Uri -match '/p1/_apis/git/repositories\?') { foreach ($id in 'both', 'no-code-security', 'unknown-code-security', 'unread') { @{ id = $id; name = $id } }; return }
            if ($Uri -match '/p2/_apis/git/repositories\?') { @{ id = 'no-autofix'; name = 'no-autofix' } }
        }
        Mock Invoke-AdoRequest {
            param($Uri)
            if ($Uri -match '/repositories/([^/]+)/enablement\?') {
                if ($Matches[1] -eq 'unread') { throw 'Azure DevOps request failed (HTTP 403).' }
                return @{ Body = @{ codeSecurityFeatures = $script:codeSecurityFeatures[$Matches[1]] }; Headers = @{} }
            }
            return @{ Body = @{ value = @() }; Headers = @{} }
        }
        $run = Get-AdoAlertCollection TestOrg @() @{}
        Assert-MockCalled Invoke-AdoRequest -Times 1 -Exactly -ParameterFilter { $Uri -match '/pullrequests\?' }
        Assert-MockCalled Invoke-AdoRequest -Times 1 -Exactly -ParameterFilter { $Uri -match '/p1/_apis/git/repositories/both/pullrequests\?' }
        (@($run.Repositories | ForEach-Object { "$($_.Id)=$($_.AutofixPullRequestsRead)" }) -join ',') | Should -Be 'both=True,no-code-security=,unknown-code-security=,unread=,no-autofix='
        (@($run.Errors | ForEach-Object { "$($_.Scope)/$($_.Repository)" }) -join ',') | Should -Be 'Feature enablement/unread'
    }

    It 'stops skip-based paging when the service repeats items' {
        Mock Invoke-AdoRequest { @{ Body = @{ value = @(@{ pullRequestId = 1 }) }; Headers = @{} } }
        { @(Get-AdoSkipPagedItem -Uri 'https://example.test/items?a=1' -Headers @{} -KeyName 'pullRequestId') } | Should -Throw '*repeated*'
        Assert-MockCalled Invoke-AdoRequest -Times 2 -Exactly
    }

    It 'skips an item repeated when a new pull request shifts the next skip-based page' {
        Mock Invoke-AdoRequest {
            param($Uri)
            if ($Uri -match '\$skip=0$') { return @{ Body = @{ value = @(@{ pullRequestId = 5 }, @{ pullRequestId = 4 }) }; Headers = @{} } }
            if ($Uri -match '\$skip=2$') { return @{ Body = @{ value = @(@{ pullRequestId = 4 }, @{ pullRequestId = 3 }) }; Headers = @{} } }
            return @{ Body = @{ value = @() }; Headers = @{} }
        }
        $items = @(Get-AdoSkipPagedItem -Uri 'https://example.test/items?a=1' -Headers @{} -KeyName 'pullRequestId' -PageSize 2)
        ($items.pullRequestId -join ',') | Should -Be '5,4,3'
        Assert-MockCalled Invoke-AdoRequest -Times 3 -Exactly
        Assert-MockCalled Invoke-AdoRequest -Times 1 -Exactly -ParameterFilter { $Uri -match '\$skip=4$' }
    }

    It 'rejects skip-paged items without a key value' {
        Mock Invoke-AdoRequest { @{ Body = @{ value = @(@{ pullRequestId = 1 }, @{ status = 'active' }) }; Headers = @{} } }
        { @(Get-AdoSkipPagedItem -Uri 'https://example.test/items?a=1' -Headers @{} -KeyName 'pullRequestId') } | Should -Throw '*without a pullRequestId value*'
    }

    It 'preserves discovered projects after a later discovery-page failure' {
        Mock Get-AdoPagedItem {
            param($Uri)
            if ($Uri -match '/_apis/projects') { @{ id = 'p'; name = 'Found' }; throw 'Discovery failed' }
        }
        $run = Get-AdoAlertCollection TestOrg @() @{}
        $run.Projects.Count | Should -Be 1
        $run.Errors[0].Scope | Should -Be 'Project discovery'
    }

    It 'counts zero-alert repositories and reports missing selected projects and unread enablement' {
        Mock Get-AdoPagedItem {
            param($Uri)
            if ($Uri -match '/_apis/projects') { @{ id = 'p'; name = 'Found' }; return }
            if ($Uri -match '/_apis/git/repositories') { @{ id = 'r'; name = 'Empty' }; return }
        }
        Mock Invoke-AdoRequest { throw 'Azure DevOps request failed (HTTP 403).' }
        $run = Get-AdoAlertCollection TestOrg @('Found', 'Missing') @{}
        $run.Repositories.Count | Should -Be 1
        $run.Repositories[0].Complete | Should -Be $true
        $run.Repositories[0].Enablement | Should -BeNullOrEmpty
        $run.Alerts.Count | Should -Be 0
        $run.Errors[0].Scope | Should -Be 'Project selection'
        $run.Errors[1].Scope | Should -Be 'Feature enablement'
        $run.Errors[1].Repository | Should -Be 'Empty'
    }
}

Describe 'Report file contracts' {
    It 'writes self-contained reports and compatible CSV without executable API text' {
        $folder = Write-AdoReport -Run (Get-TestRun) -OutputPath $TestDrive
        $rows = @(Import-Csv -LiteralPath (Join-Path $folder 'All-ADO-Alerts.csv'))
        $rows.Count | Should -Be 8
        $rows[4].FirstDetectionDate | Should -BeNullOrEmpty
        $rows[6].FirstDetectionDate | Should -BeExactly 'invalid'
        $rows[6].Title | Should -Match '</script><img'
        $rows[0].PSObject.Properties.Name -join ',' | Should -Be 'ProjectName,RepositoryName,RepositoryId,AlertId,AlertType,Title,Severity,State,Tool,FirstDetectionDate,LastDetectionDate,IntroductionDate,GitRef,Confidence,AlertUrl'
        foreach ($file in 'security-overview.html', 'alerts.html', 'alert-trends.html', 'autofix-usage.html') {
            $html = Get-Content -LiteralPath (Join-Path $folder $file) -Raw
            $html | Should -Not -Match '</script><img'
            $html | Should -Not -Match '<script[^>]+src=|<link[^>]+href=|fetch\('
            $html | Should -Not -Match '__REPORT_DATA__|__REPORT_KIND__'
            $json = [regex]::Match($html, '(?s)<script id="report-data" type="application/json">(.*?)</script>').Groups[1].Value
            ($json | ConvertFrom-Json).Alerts.Count | Should -Be 8
        }
    }

    It 'writes a header-only CSV for zero alerts and never overwrites a previous run' {
        $first = Write-AdoReport -Run (Get-TestRun -Empty) -OutputPath $TestDrive
        $second = Write-AdoReport -Run (Get-TestRun -Empty) -OutputPath $TestDrive
        $first | Should -Not -Be $second
        @(Get-Content -LiteralPath (Join-Path $first 'All-ADO-Alerts.csv')).Count | Should -Be 1
        (Get-Content -LiteralPath (Join-Path $first 'All-ADO-Alerts.csv') -TotalCount 1) | Should -Be '"ProjectName","RepositoryName","RepositoryId","AlertId","AlertType","Title","Severity","State","Tool","FirstDetectionDate","LastDetectionDate","IntroductionDate","GitRef","Confidence","AlertUrl"'
        @(Import-Csv -LiteralPath (Join-Path $first 'All-ADO-Alerts.csv')).Count | Should -Be 0
    }

    It 'keeps the run CSV while honoring an explicit destination and refusing overwrite' {
        $destination = Join-Path $TestDrive 'custom\export.csv'
        $folder = Write-AdoReport -Run (Get-TestRun) -OutputPath $TestDrive -CsvPath $destination
        (Get-Content -LiteralPath $destination -Raw) | Should -Be (Get-Content -LiteralPath (Join-Path $folder 'All-ADO-Alerts.csv') -Raw)
        { Write-AdoReport -Run (Get-TestRun) -OutputPath $TestDrive -CsvPath $destination } | Should -Throw
        { Write-AdoReport -Run (Get-TestRun) -OutputPath $TestDrive -CsvPath (Join-Path $TestDrive 'bad.html') } | Should -Throw
    }

    It 'does not overwrite a competing export even when the destination check reported no file' {
        $destination = Join-Path $TestDrive 'competing.csv'
        [IO.File]::WriteAllText($destination, 'other export')
        Mock Test-Path { $false } -ParameterFilter { $LiteralPath -eq $destination }
        { Write-AdoReport -Run (Get-TestRun) -OutputPath $TestDrive -CsvPath $destination } | Should -Throw
        [IO.File]::ReadAllText($destination) | Should -BeExactly 'other export'
    }

    It 'surfaces an unwritable output destination instead of reporting success' {
        $blocked = Join-Path $TestDrive 'not-a-directory'
        Set-Content -LiteralPath $blocked -Value 'fixture'
        { Write-AdoReport -Run (Get-TestRun) -OutputPath $blocked } | Should -Throw
    }
}

Describe 'Public command end-to-end' {
    It 'persists correct files and exit status for <Scenario>' -TestCases @(
        @{ Scenario = 'Complete'; ExitCode = 0; Alerts = 1; Errors = 0; AutofixPullRequests = 1 }
        @{ Scenario = 'Partial'; ExitCode = 1; Alerts = 1; Errors = 1; AutofixPullRequests = 1 }
        @{ Scenario = 'Empty'; ExitCode = 0; Alerts = 0; Errors = 0; AutofixPullRequests = 1 }
        @{ Scenario = 'DiscoveryFailure'; ExitCode = 1; Alerts = 0; Errors = 1; AutofixPullRequests = 0 }
        @{ Scenario = 'Unauthorized'; ExitCode = 1; Alerts = 0; Errors = 2; AutofixPullRequests = 0 }
    ) {
        param($Scenario, $ExitCode, $Alerts, $Errors, $AutofixPullRequests)
        $root = Join-Path $TestDrive $Scenario
        $output = & pwsh -NoProfile -File (Join-Path $PSScriptRoot 'Invoke-FixtureRun.ps1') -OutputPath $root -Scenario $Scenario 2>&1
        $LASTEXITCODE | Should -Be $ExitCode
        $folder = @(Get-ChildItem -LiteralPath $root -Directory)[0].FullName
        @(Get-ChildItem -LiteralPath $folder -File).Count | Should -Be 5
        $rows = @(Import-Csv -LiteralPath (Join-Path $folder 'All-ADO-Alerts.csv'))
        $rows.Count | Should -Be $Alerts
        $html = Get-Content -LiteralPath (Join-Path $folder 'alerts.html') -Raw
        $data = [regex]::Match($html, '(?s)<script id="report-data" type="application/json">(.*?)</script>').Groups[1].Value | ConvertFrom-Json
        $data.Errors.Count | Should -Be $Errors
        $data.AutofixPullRequests.Count | Should -Be $AutofixPullRequests
        if ($Alerts) {
            $rows[0].IntroductionDate | Should -BeExactly '2025-12-01T00:00:45.1234567Z'
            $rows[0].FirstDetectionDate | Should -Match '^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{7}Z$'
            $rows[0].LastDetectionDate | Should -BeExactly $rows[0].FirstDetectionDate
            $seen = [DateTimeOffset] $rows[0].FirstDetectionDate
            ([DateTimeOffset] $data.CollectionStartedAt) | Should -BeLessOrEqual $seen
            ([DateTimeOffset] $data.CollectedAt) | Should -BeGreaterOrEqual $seen
        }
        $html | Should -Not -Match 'fixture-token-not-a-real-credential'
        ($output -join "`n") | Should -Not -Match 'fixture-token-not-a-real-credential|do not echo server payload'
    }
}
