<#
.SYNOPSIS
Runs the tests of each package of the workspace, and fails if a test fails.

.DESCRIPTION
The script runs `dart test` in each package that has a test folder, one package after the other. It runs each
package also after a failure, and at the end it writes the packages that failed.

If -Coverage is set, or the variable CADENCE_COVERAGE is 1, each package writes an lcov report. The script then
writes all the reports to coverage/lcov.info at the root.

.PARAMETER Package
The packages to test, as paths from the root, for example packages/cadence. The default is each package that has
a test folder.

.PARAMETER Coverage
Write the coverage as lcov to coverage/lcov.info.

.PARAMETER TimeoutMinutes
The maximum time for the tests of one package. If the tests do not stop in this time, the script stops them, and
the package fails. The default is 10 minutes: about three times the slowest package.

.EXAMPLE
pwsh tool/ci/Test-Packages.ps1 -Package packages/cadence_io, packages/cadence_server
#>
param(
    [string[]] $Package,
    [switch] $Coverage,
    [int] $TimeoutMinutes = 10
)

Import-Module (Join-Path $PSScriptRoot 'CadenceCi.psm1') -Force

$root = Get-CiRoot
$packages = if ($Package) { $Package } else { Get-CiTestPackages }
$withCoverage = $Coverage -or $env:CADENCE_COVERAGE -eq '1'
$reports = Join-Path $root 'coverage' 'packages'
if ($withCoverage) {
    Remove-Item -Recurse -Force (Join-Path $root 'coverage') -ErrorAction SilentlyContinue
    New-Item -ItemType Directory -Force $reports | Out-Null
}

$results = foreach ($path in $packages) {
    $folder = Join-Path $root $path
    if (-not (Test-Path (Join-Path $folder 'pubspec.yaml'))) {
        Write-CiError "$path has no pubspec.yaml."
        [pscustomobject]@{ Package = $path; Result = 'missing'; Seconds = 0 }
        continue
    }
    $arguments = @('test')
    if ($withCoverage) {
        $name = $path.Replace('/', '_')
        $arguments += "--coverage-path=$(Join-Path $reports "$name.info")"
    }
    Start-CiGroup "dart test: $path"
    $clock = [System.Diagnostics.Stopwatch]::StartNew()
    $code = Invoke-CiCommand -FilePath 'dart' -ArgumentList $arguments -WorkingDirectory $folder -TimeoutMinutes $TimeoutMinutes
    $clock.Stop()
    Stop-CiGroup
    $result = switch ($code) { 0 { 'passed' } 124 { 'timed out' } default { 'failed' } }
    if ($code -ne 0) { Write-CiError "The tests of $path failed with the exit code $code." }
    [pscustomobject]@{ Package = $path; Result = $result; Seconds = [int]$clock.Elapsed.TotalSeconds }
}

if ($withCoverage) {
    $merged = Join-Path $root 'coverage' 'lcov.info'
    Get-ChildItem $reports -Filter '*.info' | ForEach-Object { Get-Content $_.FullName } | Set-Content $merged
    Write-Host "Coverage: $merged"
}

$results | Format-Table -AutoSize | Out-String | Write-Host
$failed = @($results | Where-Object Result -ne 'passed')
if ($failed.Count -gt 0) {
    Write-CiError "$($failed.Count) of $(@($results).Count) packages failed: $($failed.Package -join ', ')"
    exit 1
}
Write-Host "All $(@($results).Count) packages passed."
exit 0
