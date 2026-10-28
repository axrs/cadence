<#
.SYNOPSIS
Runs the jobs of a CI workflow, on a local machine or on GitHub Actions.

.DESCRIPTION
A workflow is a data file in tool/ci/workflows. It lists its jobs, and each job lists its steps. Each step is a
script in tool/ci.

The runner runs the jobs one after the other, in the current shell and on the current operating system. In a job,
the runner stops at the first step that fails, as GitHub Actions does. It runs the next job also after a failure.
At the end, it writes the result of each job. The exit code is 1 if a job failed, else 0.

GitHub Actions calls the runner with one -Job for each job of the YAML, so a matrix of operating systems is only
on GitHub. To run a job as GitHub does, give the same -Job and the same environment variables, for example
CADENCE_COVERAGE=1.

.PARAMETER Workflow
The name of the workflow: the name of its file in tool/ci/workflows, with no extension.

.PARAMETER Job
The jobs to run. The default is each job of the workflow.

.PARAMETER List
Write the jobs and their steps, and run nothing.

.EXAMPLE
pwsh tool/ci/Invoke-Workflow.ps1 -Workflow checks

.EXAMPLE
pwsh tool/ci/Invoke-Workflow.ps1 -Workflow checks -Job analyze

.EXAMPLE
pwsh tool/ci/Invoke-Workflow.ps1 -Workflow checks -List
#>
param(
    [Parameter(Mandatory)][string] $Workflow,
    [string[]] $Job,
    [switch] $List
)

Import-Module (Join-Path $PSScriptRoot 'CadenceCi.psm1') -Force

$file = Join-Path $PSScriptRoot 'workflows' "$Workflow.psd1"
if (-not (Test-Path $file)) {
    $known = (Get-ChildItem (Join-Path $PSScriptRoot 'workflows') -Filter '*.psd1').BaseName -join ', '
    Write-CiError "The workflow $Workflow does not exist. The workflows are: $known."
    exit 64
}
$definition = Import-PowerShellDataFile $file
$jobs = @($definition.Jobs)
if ($Job) {
    $unknown = @($Job | Where-Object { $_ -notin $jobs.Name })
    if ($unknown.Count -gt 0) {
        Write-CiError "The workflow $Workflow has no job $($unknown -join ', '). The jobs are: $($jobs.Name -join ', ')."
        exit 64
    }
    $jobs = @($jobs | Where-Object { $_.Name -in $Job })
}

if ($List) {
    Write-Host "$($definition.Name): $($definition.Description)"
    foreach ($item in $jobs) {
        Write-Host "  $($item.Name): $($item.Description)"
        foreach ($step in $item.Steps) {
            Write-Host "    - $($step.Name) ($($step.Script))"
        }
    }
    exit 0
}

$results = foreach ($item in $jobs) {
    Write-Host ''
    Write-Host "Job $($item.Name): $($item.Description)" -ForegroundColor Yellow
    $clock = [System.Diagnostics.Stopwatch]::StartNew()
    $failedStep = $null
    foreach ($step in $item.Steps) {
        $script = Join-Path $PSScriptRoot $step.Script
        $arguments = if ($step.ContainsKey('Arguments')) { $step.Arguments } else { @{} }
        Start-CiGroup "$($item.Name): $($step.Name)"
        $global:LASTEXITCODE = 0
        try {
            & $script @arguments
            $code = $LASTEXITCODE
        } catch {
            Write-CiError "The step '$($step.Name)' threw: $_"
            $code = 1
        }
        Stop-CiGroup
        if ($code -ne 0) {
            Write-CiError "The step '$($step.Name)' of the job $($item.Name) failed with the exit code $code."
            $failedStep = $step.Name
            break
        }
    }
    $clock.Stop()
    [pscustomobject]@{
        Job        = $item.Name
        Result     = if ($failedStep) { 'failed' } else { 'passed' }
        FailedStep = $failedStep
        Minutes    = [math]::Round($clock.Elapsed.TotalMinutes, 1)
    }
}

$results | Format-Table -AutoSize | Out-String | Write-Host
if (@($results | Where-Object Result -ne 'passed').Count -gt 0) { exit 1 }
exit 0
