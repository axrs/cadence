<#
.SYNOPSIS
Fails if a GitHub workflow does not run its steps through tool/ci/Invoke-Workflow.ps1.

.DESCRIPTION
The script reads each file in .github/workflows and each data file in tool/ci/workflows. It reports each of these
problems, and then fails:

- A `run:` line that is not one call of the runner: `./tool/ci/Invoke-Workflow.ps1 -Workflow <name> -Job <job>`.
  An inline command, or a block of commands, runs only on GitHub.
- A YAML file with no default shell `pwsh`.
- A call of a workflow that is not the workflow of the file, or of a job that the data file does not have.
- A job of a data file that the YAML file does not call. That job runs only on a local machine.
- A data file with no YAML file, or a step whose script does not exist. A data file with `LocalOnly = $true` must
  have no YAML file, because its workflow runs only on a local machine.
#>
Import-Module (Join-Path $PSScriptRoot 'CadenceCi.psm1') -Force

$root = Get-CiRoot
$problems = [System.Collections.Generic.List[string]]::new()
$call = '^\./tool/ci/Invoke-Workflow\.ps1 -Workflow (?<workflow>[\w-]+) -Job (?<job>[\w-]+)$'

$definitions = @{}
foreach ($file in Get-ChildItem (Join-Path $PSScriptRoot 'workflows') -Filter '*.psd1') {
    $definition = Import-PowerShellDataFile $file.FullName
    $definitions[$file.BaseName] = $definition
    foreach ($item in $definition.Jobs) {
        foreach ($step in $item.Steps) {
            if (-not (Test-Path (Join-Path $PSScriptRoot $step.Script))) {
                $problems.Add("tool/ci/workflows/$($file.Name): the step '$($step.Name)' of the job $($item.Name) names $($step.Script), which does not exist.")
            }
        }
    }
}

$yamlFolder = Join-Path $root '.github' 'workflows'
$yamls = @(Get-ChildItem $yamlFolder -File -ErrorAction SilentlyContinue | Where-Object Extension -in '.yaml', '.yml')
foreach ($yaml in $yamls) {
    $relative = ".github/workflows/$($yaml.Name)"
    $lines = Get-Content $yaml.FullName
    if (-not ($lines -match '^\s+shell:\s*pwsh\s*$')) {
        $problems.Add("${relative}: set the default shell to pwsh (defaults: run: shell: pwsh).")
    }
    $called = @()
    for ($i = 0; $i -lt $lines.Count; $i++) {
        if ($lines[$i] -notmatch '^\s*(-\s+)?run:\s*(?<value>.*?)\s*$') { continue }
        $value = $Matches.value
        # The key `run:` under `defaults:` holds the default shell, not a command.
        if ($value -eq '' -and $i -gt 0 -and $lines[$i - 1] -match '^defaults:\s*$') { continue }
        if ($value -notmatch $call) {
            $problems.Add("${relative}:$($i + 1): the run line must only call the runner: ./tool/ci/Invoke-Workflow.ps1 -Workflow <name> -Job <job>. Put the commands in a script in tool/ci.")
            continue
        }
        if ($Matches.workflow -ne $yaml.BaseName) {
            $problems.Add("${relative}:$($i + 1): the file calls the workflow $($Matches.workflow). Call the workflow $($yaml.BaseName), with the name of the file.")
            continue
        }
        $called += $Matches.job
    }
    $definition = $definitions[$yaml.BaseName]
    if ($null -eq $definition) {
        $problems.Add("${relative}: tool/ci/workflows/$($yaml.BaseName).psd1 does not exist.")
        continue
    }
    foreach ($name in $called | Sort-Object -Unique) {
        if ($name -notin $definition.Jobs.Name) {
            $problems.Add("${relative}: tool/ci/workflows/$($yaml.BaseName).psd1 has no job $name.")
        }
    }
    foreach ($name in $definition.Jobs.Name) {
        if ($name -notin $called) {
            $problems.Add("${relative}: the job $name of tool/ci/workflows/$($yaml.BaseName).psd1 is not called. It runs only on a local machine.")
        }
    }
}

foreach ($name in $definitions.Keys) {
    $localOnly = $definitions[$name].ContainsKey('LocalOnly') -and $definitions[$name].LocalOnly
    $hasYaml = [bool]($yamls | Where-Object BaseName -eq $name)
    if ($localOnly -and $hasYaml) {
        $problems.Add("tool/ci/workflows/${name}.psd1: the workflow is LocalOnly, but .github/workflows/$name.yaml exists.")
    } elseif (-not $localOnly -and -not $hasYaml) {
        $problems.Add("tool/ci/workflows/${name}.psd1: .github/workflows/$name.yaml does not exist. If the workflow runs only on a local machine, set LocalOnly = `$true.")
    }
}

if ($problems.Count -gt 0) {
    foreach ($problem in $problems) { Write-CiError $problem }
    exit 1
}
Write-Host "The $($yamls.Count) GitHub workflows call only tool/ci/Invoke-Workflow.ps1, and agree with tool/ci/workflows."
exit 0
