<#
.SYNOPSIS
Lints the code with DCM, and fails if there is an issue that the baseline does not have.

.DESCRIPTION
The rules are the presets in the dcm section of analysis_options.yaml. DCM runs only on a local machine, because
CI has no license.

The baseline is tool/ci/dcm_baseline.json. For each file, it gives the number of issues of each rule. The script
counts the issues again and compares the counts:

- If a file has more issues of a rule than the baseline, the script writes these issues and fails.
- If a file has fewer issues of a rule than the baseline, the script fails, so that the baseline only gets smaller.
  Run the script with -Update to write the new counts.

The license of DCM does not include `dcm init baseline` or a JSON report, so the script reads the console report.

.PARAMETER Path
The folders to lint, from the root. The default is packages, examples, documentation/samples and tool.

.PARAMETER Update
Write the counts of now to the baseline, and do not fail.

.EXAMPLE
pwsh tool/ci/Test-Dcm.ps1

.EXAMPLE
pwsh tool/ci/Test-Dcm.ps1 -Update
#>
param(
    [string[]] $Path = @('packages', 'examples', 'documentation/samples', 'tool'),
    [switch] $Update
)

Import-Module (Join-Path $PSScriptRoot 'CadenceCi.psm1') -Force

$root = Get-CiRoot
$baselineFile = Join-Path $PSScriptRoot 'dcm_baseline.json'

if (-not (Get-Command 'dcm' -ErrorAction SilentlyContinue)) {
    Write-CiError 'DCM is not installed. Install it from https://dcm.dev, and activate a license.'
    exit 1
}

Write-Host "> dcm analyze $($Path -join ' ')" -ForegroundColor DarkGray
Push-Location $root
try {
    $raw = (& dcm analyze @Path --no-congratulate 2>&1 | Out-String)
} finally {
    Pop-Location
}

# Remove the colors and the progress spinner of the console report.
$text = $raw -replace "`e\[[0-9;]*[A-Za-z]", ''
$lines = $text -split "`r?`n|`r"
# DCM writes "Oops" when it stops with an exception, and a message when the license does not allow a command.
if ($text -match 'Oops|not available for your license|Unhandled exception') {
    Write-Host $text
    Write-CiError 'DCM did not complete the analysis.'
    exit 1
}

# Each issue is a severity and a message, then "at <file>:<line>:<column>", then "<rule> : <link>".
$issues = [System.Collections.Generic.List[object]]::new()
for ($i = 0; $i -lt $lines.Count - 2; $i++) {
    if ($lines[$i] -notmatch '^(?<severity>[A-Z]+)\s+(?<message>\S.*)$') { continue }
    $severity = $Matches.severity
    $message = $Matches.message
    if ($lines[$i + 1] -notmatch '^\s+at (?<file>.+):(?<line>\d+):(?<column>\d+)\s*$') { continue }
    $file = $Matches.file.Replace('\', '/')
    $line = [int]$Matches.line
    if ($lines[$i + 2] -notmatch '^\s+(?<rule>[a-z0-9-]+) : https://dcm\.dev/') { continue }
    $issues.Add([pscustomobject]@{
        File = $file; Line = $line; Rule = $Matches.rule; Severity = $severity; Message = $message
    })
}

# The count of the issues of each rule, for each file.
$counts = [ordered]@{}
foreach ($group in $issues | Group-Object File | Sort-Object Name) {
    $rules = [ordered]@{}
    foreach ($rule in $group.Group | Group-Object Rule | Sort-Object Name) {
        $rules[$rule.Name] = $rule.Count
    }
    $counts[$group.Name] = $rules
}

if ($Update) {
    $json = $counts | ConvertTo-Json -Depth 3
    [System.IO.File]::WriteAllText($baselineFile, ($json -replace "`r`n", "`n") + "`n")
    Write-Host "Wrote $($issues.Count) issues in $($counts.Count) files to tool/ci/dcm_baseline.json."
    exit 0
}

$baseline = @{}
if (Test-Path $baselineFile) {
    $baseline = Get-Content $baselineFile -Raw | ConvertFrom-Json -AsHashtable
}

$new = [System.Collections.Generic.List[string]]::new()
$fixed = [System.Collections.Generic.List[string]]::new()
$files = @($counts.Keys) + @($baseline.Keys) | Sort-Object -Unique
foreach ($file in $files) {
    $now = if ($counts.Contains($file)) { $counts[$file] } else { @{} }
    $before = if ($baseline.ContainsKey($file)) { $baseline[$file] } else { @{} }
    $rules = @($now.Keys) + @($before.Keys) | Sort-Object -Unique
    foreach ($rule in $rules) {
        $nowCount = if ($now.Contains($rule)) { $now[$rule] } else { 0 }
        $beforeCount = if ($before.ContainsKey($rule)) { $before[$rule] } else { 0 }
        if ($nowCount -gt $beforeCount) {
            $new.Add("${file}: $rule has $nowCount issues, and the baseline has $beforeCount.")
            foreach ($issue in $issues | Where-Object { $_.File -eq $file -and $_.Rule -eq $rule }) {
                $new.Add("  ${file}:$($issue.Line): $($issue.Message) ($rule)")
            }
        } elseif ($nowCount -lt $beforeCount) {
            $fixed.Add("${file}: $rule has $nowCount issues, and the baseline has $beforeCount.")
        }
    }
}

$total = ($baseline.Values | ForEach-Object { $_.Values } | Measure-Object -Sum).Sum
Write-Host "DCM found $($issues.Count) issues. The baseline has $([int]$total)."
if ($new.Count -gt 0) {
    $new | ForEach-Object { Write-Host $_ }
    Write-CiError 'DCM found issues that are not in the baseline. Fix them. Do not add them to the baseline.'
}
if ($fixed.Count -gt 0) {
    $fixed | ForEach-Object { Write-Host $_ }
    Write-CiError 'Some issues of the baseline are fixed. Run "pwsh tool/ci/Test-Dcm.ps1 -Update" to make the baseline smaller.'
}
if ($new.Count -gt 0 -or $fixed.Count -gt 0) { exit 1 }
exit 0
