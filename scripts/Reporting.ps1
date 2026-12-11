$script:AdoCsvColumns = @(
    'ProjectName', 'RepositoryName', 'RepositoryId', 'AlertId', 'AlertType', 'Title', 'Severity', 'State', 'Tool',
    'FirstDetectionDate', 'LastDetectionDate', 'IntroductionDate', 'GitRef', 'Confidence', 'AlertUrl'
)
$script:AdoReportPages = @(
    @{ Kind = 'overview'; File = 'security-overview.html' }
    @{ Kind = 'alerts'; File = 'alerts.html' }
    @{ Kind = 'trends'; File = 'alert-trends.html' }
    @{ Kind = 'autofix'; File = 'autofix-usage.html' }
)

function ConvertTo-AdoCsvTimestamp {
    param($Value)

    if ($Value -is [datetime]) {
        if ($Value.Kind -eq [DateTimeKind]::Unspecified) {
            $Value = [datetime]::SpecifyKind($Value, [DateTimeKind]::Utc)
        }
        $Value = [DateTimeOffset] $Value
    }
    elseif ($Value -is [string]) {
        $parsed = [DateTimeOffset]::MinValue
        if ([DateTimeOffset]::TryParseExact($Value, "yyyy-MM-dd'T'HH:mm:ss.FFFFFFFK", [cultureinfo]::InvariantCulture,
                [Globalization.DateTimeStyles]::AssumeUniversal, [ref] $parsed)) {
            $Value = $parsed
        }
    }
    if ($Value -is [DateTimeOffset]) {
        return $Value.UtcDateTime.ToString('o', [cultureinfo]::InvariantCulture)
    }
    return $Value
}

function Write-AdoReport {
    param([System.Collections.IDictionary] $Run, [string] $OutputPath, [string] $CsvPath)

    $explicitCsv = $null
    if (-not [string]::IsNullOrWhiteSpace($CsvPath)) {
        $explicitCsv = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($CsvPath)
        if ([IO.Path]::GetExtension($explicitCsv) -ne '.csv') {
            throw 'OUTPUT_CSV_FILE must name a .csv file.'
        }
        if (Test-Path -LiteralPath $explicitCsv) {
            throw 'OUTPUT_CSV_FILE already exists. Choose a new CSV destination to preserve previous results.'
        }
    }

    $root = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputPath)
    $folderName = '{0}-{1}-{2}' -f $Run.Organization, [DateTime]::UtcNow.ToString('yyyyMMdd-HHmmssfff'), [guid]::NewGuid().ToString('N').Substring(0, 8)
    $directory = Join-Path $root $folderName
    $null = New-Item -ItemType Directory -Path $directory -Force -ErrorAction Stop
    $csv = Join-Path $directory 'All-ADO-Alerts.csv'
    if ($Run.Alerts.Count -gt 0) {
        $Run.Alerts | Select-Object -Property $script:AdoCsvColumns | ForEach-Object {
            foreach ($column in 'FirstDetectionDate', 'LastDetectionDate', 'IntroductionDate') {
                $_.$column = ConvertTo-AdoCsvTimestamp $_.$column
            }
            $_
        } | Export-Csv -LiteralPath $csv -Encoding utf8 -ErrorAction Stop
    }
    else {
        ($script:AdoCsvColumns | ForEach-Object { '"{0}"' -f $_ }) -join ',' | Set-Content -LiteralPath $csv -Encoding utf8 -ErrorAction Stop
    }
    if ($explicitCsv) {
        $parent = Split-Path -Parent $explicitCsv
        $null = New-Item -ItemType Directory -Path $parent -Force -ErrorAction Stop
        [IO.File]::Copy($csv, $explicitCsv, $false)
    }

    $template = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'report.html') -Raw -ErrorAction Stop
    # EscapeHtml prevents API strings from closing the application/json script element.
    $json = ConvertTo-Json -InputObject $Run -Depth 12 -Compress -EscapeHandling EscapeHtml
    foreach ($report in $script:AdoReportPages) {
        $html = $template.Replace('__REPORT_KIND__', $report.Kind).Replace('__REPORT_DATA__', $json)
        Set-Content -LiteralPath (Join-Path $directory $report.File) -Value $html -Encoding utf8 -ErrorAction Stop
    }
    return $directory
}
