# GHAzDO Export

This PowerShell 7 exporter reads GitHub Advanced Security alerts and repository feature enablement from Azure DevOps. Each run writes a CSV and three self-contained HTML pages: Security overview, Alerts, and Alert trends. Collecting requires access to Azure DevOps; viewing the reports works offline. This repository no longer ships the scheduled pipeline, Azure Blob Storage upload, or Power BI dashboard.

## Making changes

- Keep `Export-Alerts.ps1` focused on parameters, orchestration, and exit codes. Put authentication, REST requests, pagination, and alert mapping in `scripts/Collection.ps1`; put output handling in `scripts/Reporting.ps1` and HTML presentation in `scripts/report.html`.
- Preserve `-Organization` / `ADO_ORGANIZATION`, `-Project`, `-Authentication`, `-OutputPath`, `-OpenReport`, and the optional `OUTPUT_CSV_FILE` copy unless the task explicitly changes that contract. Keep the CSV header and column order stable, with `AlertUrl` last, even when no alerts are collected.
- Reuse `Invoke-AdoRequest` and `Get-AdoPagedItem`. Preserve continuation-token handling (including repeated-token detection), bounded retries, and per-scope coverage errors. Keep `criteria.onlyDefaultBranch=true` and pass `high` and `other` as separate `criteria.confidenceLevels` parameters: a comma-separated value can drop code and dependency alerts.
- Keep incomplete collection distinct from zero findings: write the available reports with coverage errors, warn, and exit `1` for partial runs. Feature enablement and an empty alert list do not prove a scan ran. Keep HTML self-contained, escape embedded JSON, and render API-provided text as text rather than raw markup.
- For affected PowerShell files, check syntax with `[System.Management.Automation.Language.Parser]::ParseFile` under `pwsh` and run `Invoke-Pester .\tests\Reporting.Tests.ps1` with Pester 5+. Use mocked requests and synthetic data, checking pagination, partial coverage, empty output, and the CSV header as applicable. For presentation changes, run `tests\Test-BrowserReport.ps1` to verify all three pages offline.
- Update `README.md` for intentional changes to the command, report behavior, or CSV schema. Never commit generated reports or CSVs; custom HTML output paths are not covered by the default `/reports/` ignore rule.

## Troubleshooting an export

1. Ask for the redacted invocation, PowerShell version, exit code, and first relevant error or coverage entry. Never ask for PATs, access tokens, authorization headers, or unredacted CSV/HTML reports. Treat output files as sensitive.
2. For a local repro, use PowerShell 7 (`pwsh`), sign in with `az login`, and start with a single authorized project: `.\Export-Alerts.ps1 -Organization MyOrg -Project MyProject -Verbose`. `AzureCli` is the default; if token acquisition fails and `ADO_PAT` is available, the exporter warns and falls back to that identity. For an intentional PAT run, supply `ADO_PAT` securely in the environment and pass `-Authentication Pat`. Do not put credentials in code, examples, or logs.
3. For HTTP `401` or `403`, verify the effective identity, organization access, project/repository visibility, and Advanced Security read permissions. For PATs, also check expiry and Advanced Security, Code, and Project and Team read scopes. For repeated `429`, `502`, `503`, or `504` responses, check throttling or service health after the built-in retries.
4. If reports were written but the run exited `1`, expand **Resource coverage and collection errors** in any HTML report to distinguish project discovery, project selection, repository discovery, alert retrieval, and feature enablement failures. If collection is complete but the Alerts page is empty, try **All states** before checking project selection, Advanced Security enablement, and whether scans have run.
5. If output is missing, look for `Reports saved to:`. Unless `-OutputPath` is set, the CSV and the three HTML reports go into a unique run folder under `reports` beside the script. `OUTPUT_CSV_FILE` is an additional `.csv` destination; it must not already exist, and relative paths resolve from the working directory.

Use the checked-out scripts and report template as the source of truth when documentation disagrees with the implementation.
