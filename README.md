# GHAzDO local security reports

![Security overview dashboard](assets/Overview-Dashboard.png)

Collect Azure DevOps Advanced Security alerts and turn them into **standalone
HTML reports**, directly on your computer. The reporting experience is inspired
by [Azure DevOps Quick Review (ADO QR)](https://github.com/microsoft/adoqr) and
GitHub Advanced Security's security overview, in four pages: a security
overview of risk and feature enablement, a prioritized alert list, alert
trends, and Copilot Autofix usage. This tool reports Advanced Security alerts,
feature enablement, and Copilot Autofix usage, not ADO QR configuration
assessments.

No Power BI, Azure Blob Storage, pipeline, web server, or JavaScript build is
required. Fresh collection needs access to Azure DevOps; the generated HTML
works offline, including charts, filters, sorting, and pagination.

## Requirements

- PowerShell 7 or later (`pwsh`).
- Azure CLI and an authenticated `az login` session for default authentication,
  **or** a Personal Access Token in `ADO_PAT` for PAT authentication.
- Access to the target organization and projects. The identity needs permission
  to read projects, repositories, pull requests, Advanced Security alerts, and repository
  Advanced Security enablement settings. PAT scopes:
  **Project and Team: Read**, **Code: Read**, **Advanced Security: Read**.
- A modern browser with JavaScript enabled to view the HTML reports.

The exporter targets [Azure DevOps Services with Azure Repos Git](https://learn.microsoft.com/en-us/azure/devops/repos/security/configure-github-advanced-security-features?view=azure-devops),
not Azure DevOps Server or TFVC. Advanced Security must be enabled and configured
for the corresponding alert data to exist. An inaccessible repository is not
assumed to be disabled or free of alerts.

## Quick start

Clone the repository or download and extract the full ZIP. Open PowerShell 7
in the repository root. [Export-Alerts.ps1](./Export-Alerts.ps1) loads the
collection, reporting, and HTML files from the adjacent [scripts](./scripts)
folder; copying only the entry script is not enough.

```powershell
az login
.\Export-Alerts.ps1 -Organization "MyOrg" -OpenReport

# Limit collection to named projects and choose the output root
.\Export-Alerts.ps1 -Organization "https://dev.azure.com/MyOrg" `
    -Project "WebApp","API" -OutputPath "C:\Reports"
```

Default authentication requests an Azure DevOps bearer token from Azure CLI.
If token acquisition fails and `ADO_PAT` is set, the command explicitly warns
before falling back to the PAT identity. API permission failures do **not**
trigger a silent identity switch.

For PAT-only use, Azure CLI is unnecessary. Set `ADO_PAT` securely in the current
process, not in source code or a committed settings file. For example:

```powershell
$credential = Get-Credential -UserName "pat" -Message "Enter the PAT as the password"
$env:ADO_PAT = $credential.GetNetworkCredential().Password
try {
    .\Export-Alerts.ps1 -Organization "MyOrg" -Authentication Pat
}
finally {
    Remove-Item Env:\ADO_PAT
}
```

### Parameters and compatibility

| Parameter | Default | Description |
|---|---|---|
| `-Organization` | `ADO_ORGANIZATION` | Organization short name or canonical `https://dev.azure.com/MyOrg` URL. Required if the environment variable is unset. |
| `-Project` | All accessible projects | One or more project names. Unavailable names are reported as coverage errors. |
| `-OutputPath` | `reports` beneath the script directory | Root directory for timestamped run folders. |
| `-Authentication` | `AzureCli` | `AzureCli` or `Pat`. PAT mode reads `ADO_PAT`. |
| `-OpenReport` | Off | Opens `security-overview.html` in your default browser. |
| `-Verbose` | Off | Displays collection progress. |

`ADO_ORGANIZATION` and `ADO_PAT` remain supported. `OUTPUT_CSV_FILE`, when set,
additionally copies the CSV to that explicit destination. It must end in `.csv`
and must not already exist. If two exports target the same new file, only one
can create it; the other fails without overwriting it. Relative paths resolve
from the current working directory. The regular CSV is written to the run folder.

```powershell
$env:ADO_ORGANIZATION = "MyOrg"
$env:OUTPUT_CSV_FILE = "C:\Reports\my-unique-export.csv"
.\Export-Alerts.ps1
Remove-Item Env:\OUTPUT_CSV_FILE
```

Existing pipeline users should now run the command locally instead. The old
scheduled YAML, storage upload, Power BI dashboard, and their setup screenshots
have been removed. No Azure service connection or storage configuration is needed.

## Output

Every run creates a unique folder, for example:

```text
reports\
  MyOrg-20261209-120000000-a1b2c3d4\
    security-overview.html
    alerts.html
    alert-trends.html
    autofix-usage.html
    All-ADO-Alerts.csv
```

- **Security overview:** modeled on the GitHub Advanced Security overview.
  Repository risk distribution (Critical/High/Medium/Low/Other/Incomplete/Unknown/Clear),
  the number of repositories with both Secret Protection and Code Security enabled, and
  code, dependency, and secret scanning panels with active alerts beside their
  related feature enablement. A **Repositories** table lists each repository's
  risk (its highest active alert severity), active counts by severity, oldest
  active age, and the state of Secret Protection, push protection, Code Security,
  CodeQL default setup, dependency scanning auto-injection, Copilot Autofix, and
  malware alerts. If any alert page could not be read, the distribution counts
  the repository as **Incomplete**, even if earlier pages returned alerts. The
  table still shows the highest severity observed and the known counts, not a
  final risk rating. After a complete alert read, a repository with no active
  alerts is **Clear** if Secret Protection or Code Security is enabled and
  **Unknown** otherwise. CodeQL default setup reflects only default setup;
  pipeline-based CodeQL can run while it shows Disabled. An **Unknown** feature
  state means the request failed or the service returned no value. **Clear**
  means no active alerts were returned under those conditions; it does not
  verify that a scan has run or that the repository has no vulnerabilities.
- **Alerts:** opens on active alerts in remediation priority order (critical,
  high, medium, low, then other severities; oldest known age first). KPIs show
  matching, active, critical/high, fixed/dismissed, and average days open.
  Filter by project, repository, severity, state, or type; search by title, tool,
  or alert ID; sort by any column. Choose **All states** to include fixed and
  dismissed alerts, even if the default view is empty. **Reset filters** returns
  to active alerts. Expand an alert
  for tool/ref details and general type-specific guidance. Links open the actual
  alert for investigation. Guidance is not a vulnerability-specific fix.
- **Alert trends:** a stacked area graph of estimated open alerts over the last
  30 UTC days, grouped by age (under 30, 30-59, 60-89, and 90+ days), with a
  current open-alert total, age legend, and expandable daily chart data. Project,
  repository, severity, and type filters update the graph. Also includes alerts
  opened (first detection) and fixed (service fix date) per month for the last
  12 UTC months, last-30-day counts, and mean/median days to remediate by severity
  and type. Dismissals have no date in the API, so they are counted but not charted.

  ![Alert trends dashboard](assets/Trends-Dashboard.png)

- **Autofix usage:** one row per project with at least one Autofix-enabled
  repository, meaning the enablement API reports both Code Security and Copilot
  Autofix as enabled. Autofix fixes code and dependency scanning alerts, which
  need Code Security, and organization- or project-level Autofix settings apply
  to every repository in scope. The Security overview can therefore show Copilot
  Autofix as Enabled for a repository that isn't searched. Shows the number of
  Autofix-enabled repositories, repositories with Autofix pull requests, total
  Autofix pull requests, active/completed/abandoned counts, and the first and
  latest pull request dates in UTC, ordered by usage. Each project with Autofix
  pull requests has an expandable list of them, newest first, showing the
  repository, a link to the pull request in Azure DevOps, the status, and the
  created date (UTC). Counts are pull requests, not fix requests. A pull request
  counts as Autofix usage if its source branch starts with `copilot-autofix/` or
  it has the **Copilot Autofix** label. A person could also create a
  `copilot-autofix/` branch or apply the label, and the author is not checked
  against the GitHub Copilot ({organization}) identity, so such pull requests
  are counted too. Pull requests created before 2026-01-01 (UTC) are not read;
  the Autofix preview started in June 2026. Only Autofix-enabled repositories
  are searched, so pull requests from repositories where either setting was
  later turned off, or where either is unknown, are not counted. Autofix runs that
  fail or produce no code changes create no pull request and are not counted.
  Fix generation is also billed in AI credits to the Azure subscription linked
  to the organization, and Azure Cost Management shows that spend by project
  ([View Autofix costs by project](https://learn.microsoft.com/en-us/azure/devops/repos/security/github-advanced-security-autofix?view=azure-devops#view-autofix-costs-by-project)).
  This tool doesn't collect costs. Spend can't be converted into a count of
  fixes or pull requests because the cost of each fix varies.
  Project and repository filters apply.

  ![Autofix usage dashboard](assets/Autofix-Usage.png)

- **CSV:** preserves the legacy columns in their original order and appends
  `AlertUrl`. `FirstDetectionDate`, `LastDetectionDate`, and `IntroductionDate`
  use ISO 8601 UTC for valid service timestamps (for example,
  `2025-12-01T00:00:45.1234567Z`), regardless of the machine's locale.
  Timestamps without an offset are treated as UTC. Missing dates are blank;
  unparseable text is kept as received. Multiple tool names are joined with
  `; `. Runs with no collected alerts still write the header. Feature
  enablement, fix dates, and Autofix pull request data appear only in the HTML
  reports.

Open any HTML file directly in your browser (`file://`). Each embeds its own
data, styles, and scripts; no CDN or server is used. Keep the HTML files and
CSV together for relative navigation/download links. Reports open in dark mode
by default. Use the **Dark mode** switch in the header to change to light mode.
The selected theme stays in effect when you follow report links or reload the
page. Azure DevOps alert links and Microsoft Learn
guidance need network access. The reports are read-only and do not modify or
dismiss alerts. Detail lists show 50 alerts per page; printing uses light mode
and includes the current page rather than every alert.

### Scope and metric definitions

- Collection includes projects and non-hidden Git repositories **visible to the
  collecting identity**, not a separately verified inventory of the entire
  organization. [Repository discovery](https://learn.microsoft.com/en-us/rest/api/azure/devops/git/repositories/list?view=azure-devops-rest-7.1)
  uses the service default `includeHidden=false`; hidden repositories are not
  queried or counted as coverage errors.
- Code and dependency alerts retain the API's default-branch scope, including
  its last-analyzed-branch fallback when the default branch has no completed run.
  Secret alerts are not branch-scoped. Both `High` and `Other` secret confidence
  levels are requested. These are snapshots, not full branch-history scans.
- Active alerts have state `active`. `fixed` and `dismissed` are counted
  separately; neither is included in active remediation priorities.
- Each HTML page shows when collection started and finished in UTC. Repositories
  are read sequentially, not all at one instant. Ages and trends use the finish
  time so alerts detected during collection can be included.
- Average active days open uses elapsed whole 24-hour periods from
  `firstSeenDate` to collection finish. Missing, invalid, or future dates are
  shown as unknown and excluded from the average. No valid dates means **Unknown**, not 0.
- Alert filters apply to the KPIs and rows on their page. The overview follows
  only project/repository selections and includes repositories with no alerts.
  The Autofix usage page, like the overview, follows only project/repository
  selections. Unknown states, types, and severities remain visible.
- Priority order is deterministic: severity, then age; project, repository, and
  alert ID break remaining ties.
- Feature enablement is read with one extra request per repository from the
  [Repo Enablement API](https://learn.microsoft.com/rest/api/azure/devops/advancedsecurity/repo-enablement/get).
- For each Autofix-enabled repository, pull requests of any status created since
  2026-01-01 (UTC) (`searchCriteria.minTime`) are listed with the
  [Pull Requests API](https://learn.microsoft.com/en-us/rest/api/azure/devops/git/pull-requests/get-pull-requests?view=azure-devops-rest-7.1)
  using `$top`/`$skip` paging, then filtered locally for Autofix pull requests.
  Paging requests 500 at a time and stops at an empty page, so each
  Autofix-enabled repository that has pull requests in that period needs at
  least two requests, plus one for each additional 500.
- Trends are derived from alert dates in the current snapshot. Previous runs are
  preserved but are not compared with each other. The open-alert graph estimates
  each UTC day-end from currently active alerts and fixed alerts with valid first
  detection and fix dates; the final point uses collection time. Age bands use
  elapsed whole days at each point. Dismissed/unknown states and reopening history
  cannot be reconstructed. Active alerts with missing, invalid, or future first
  detection dates remain in the current total but are explicitly excluded from
  the graph. Partial collection can understate all trends.

### Partial runs and errors

The command follows continuation headers, retries HTTP 429/502/503/504 responses
up to three times, and honors `Retry-After`. Requests time out after 120 seconds.
It preserves successful earlier pages if a later page fails.

- **Exit 0:** collection completed for the visible selected scope and files were
  written successfully.
- **Exit 1:** collection is incomplete or setup/output failed.

Discovery, repository, feature-enablement, and Autofix pull request failures produce a prominent
**PARTIAL COLLECTION** banner in every HTML report and scoped errors under **Resource coverage and
collection errors**. Incomplete repositories are explicitly listed. A partial
report with no alerts must not be interpreted as a clean security assessment.
Fatal configuration/authentication or output errors may prevent report creation.
Inspect the exit code and coverage, not just the presence of files.

For authentication issues, run `az login` in the tenant that owns the organization
and verify the identity's project/repository/Advanced Security permissions.
For HTTP 403/404 responses, check access and repository settings; these responses
do not reliably distinguish missing permissions from unavailable resources.
For throttling, retry later; this command collects sequentially.

If Autofix usage is lower than expected, check the **Code Security** and
**Copilot Autofix** columns on the Security overview: only repositories where
both show **Enabled** are searched. Then look for **Autofix pull requests**
errors under **Resource coverage and collection errors**; PATs need **Code:
Read** to list pull requests. Fixes that produce no code changes create no
pull request, so they are not counted.

## Protect your results

Reports and CSVs contain sensitive security findings, names, and alert links.
Store them in a protected local directory and share only with authorized people.
**Filtering is not redaction:** every HTML file embeds the entire run, and the
CSV download includes all collected alerts regardless of the filters. Every
HTML file also embeds Autofix pull request IDs, repository names, and dates. To
share one project's findings, make a separate export with `-Project "MyProject"`
and share only that run. The CSV has no coverage status; check the accompanying
HTML report before interpreting an empty CSV or sharing totals.

The default reports directory and CSV/PBIX files are ignored by Git; custom HTML
output directories need their own exclusion. Credentials are not included in
report data. Alert text is encoded, not rendered as executable HTML.
CSV text is raw API data: treat it as untrusted when opening it in a spreadsheet,
particularly if your spreadsheet supports formulas in imported cells.

## Development and validation

Runtime collection/report generation has no PowerShell module dependencies.
Tests require **Pester 5+**; static analysis uses **PSScriptAnalyzer**:

```powershell
# Only install development tools if missing
Install-Module Pester -MinimumVersion 5.0.0 -Scope CurrentUser
Install-Module PSScriptAnalyzer -Scope CurrentUser

Import-Module Pester -MinimumVersion 5.0.0
Invoke-Pester .\tests\Reporting.Tests.ps1
foreach ($path in '.\Export-Alerts.ps1', '.\scripts', '.\tests') {
    Invoke-ScriptAnalyzer -Path $path -Recurse -Severity Warning,Error
}
```

Tests use synthetic data and mocked APIs, including subprocess checks of the
public command's files and exit codes. They do not authenticate to an organization.
Optional browser validation uses Node.js, an existing Playwright installation,
and a Chromium-based browser. It checks all four pages offline:

```powershell
.\tests\Test-BrowserReport.ps1 -PlaywrightModulePath "C:\Tools\node_modules\playwright" `
    -BrowserExecutablePath "C:\Tools\Chromium\chrome.exe"
```

To refresh the README images from synthetic data, set `REPORT_SCREENSHOT_DIR`
to a folder outside the repository before running the check. Then copy
`security-overview-panel.png`, `open-alert-trend.png`, and
`autofix-usage-panel.png` to `assets\Overview-Dashboard.png`,
`assets\Trends-Dashboard.png`, and `assets\Autofix-Usage.png`. Never take
README images from a real run.

## References

- [ADO QR reporting reference](https://github.com/microsoft/adoqr)
- [Advanced Security alerts API](https://learn.microsoft.com/en-us/rest/api/azure/devops/advancedsecurity/alerts/list?view=azure-devops-rest-7.2)
- [Azure DevOps PAT authentication](https://learn.microsoft.com/en-us/azure/devops/organizations/accounts/use-personal-access-tokens-to-authenticate)

## Contributors

<a href="https://github.com/jasonmoodie"><img src="https://github.com/jasonmoodie.png" width="64" height="64" style="border-radius:50%" alt="jasonmoodie" /></a>
<a href="https://github.com/CalinL"><img src="https://github.com/CalinL.png" width="64" height="64" style="border-radius:50%" alt="CalinL" /></a>

## Support

These are files for you to download and use as you see fit. For help, contact the
maintainers; a response with SLAs cannot be guaranteed.
