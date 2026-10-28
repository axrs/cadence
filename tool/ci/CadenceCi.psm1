# The shared functions of the CI scripts.
#
# Each script in tool/ci imports this module. The functions operate the same way on a local machine and on
# GitHub Actions.

Set-StrictMode -Version Latest

# The root of the repository: two folders above this file.
$script:Root = (Resolve-Path (Join-Path $PSScriptRoot '..' '..')).Path

<#
.SYNOPSIS
Gives the root folder of the repository.
#>
function Get-CiRoot {
    $script:Root
}

<#
.SYNOPSIS
Tells if the script runs on GitHub Actions.
#>
function Test-GitHubActions {
    $env:GITHUB_ACTIONS -eq 'true'
}

<#
.SYNOPSIS
Starts a group of log lines with the title.

.DESCRIPTION
On GitHub Actions, the group folds in the log. On a local machine, the function writes a title line.
#>
function Start-CiGroup {
    param([Parameter(Mandatory)][string] $Title)
    if (Test-GitHubActions) {
        Write-Host "::group::$Title"
    } else {
        Write-Host ''
        Write-Host "==> $Title" -ForegroundColor Cyan
    }
}

<#
.SYNOPSIS
Ends the group that Start-CiGroup started.
#>
function Stop-CiGroup {
    if (Test-GitHubActions) {
        Write-Host '::endgroup::'
    }
}

<#
.SYNOPSIS
Writes an error that GitHub Actions shows on the summary of the run.
#>
function Write-CiError {
    param([Parameter(Mandatory)][string] $Message)
    if (Test-GitHubActions) {
        Write-Host "::error::$Message"
    } else {
        Write-Host "ERROR: $Message" -ForegroundColor Red
    }
}

<#
.SYNOPSIS
Runs a native command in a folder, and gives its exit code.

.DESCRIPTION
The output of the command goes to the host. The function does not throw for an exit code that is not 0. The caller
decides what to do.

If the command runs for longer than -TimeoutMinutes, the function stops the command and each child process of it,
and gives the exit code 124.
#>
function Invoke-CiCommand {
    param(
        [Parameter(Mandatory)][string] $FilePath,
        [string[]] $ArgumentList = @(),
        [string] $WorkingDirectory = $script:Root,
        [int] $TimeoutMinutes = 0
    )
    Write-Host "> $FilePath $($ArgumentList -join ' ')" -ForegroundColor DarkGray
    $info = [System.Diagnostics.ProcessStartInfo]::new((Get-Command $FilePath -CommandType Application)[0].Source)
    foreach ($argument in $ArgumentList) { $info.ArgumentList.Add($argument) }
    $info.WorkingDirectory = $WorkingDirectory
    $info.UseShellExecute = $false
    $process = [System.Diagnostics.Process]::Start($info)
    $limit = if ($TimeoutMinutes -gt 0) { $TimeoutMinutes * 60000 } else { -1 }
    if (-not $process.WaitForExit($limit)) {
        $process.Kill($true)
        $process.WaitForExit()
        Write-CiError "$FilePath did not stop in $TimeoutMinutes minutes. The script stopped it."
        return 124
    }
    # Wait again with no limit. Then the output of the process is complete.
    $process.WaitForExit()
    return $process.ExitCode
}

<#
.SYNOPSIS
Gives each package of the workspace that has a test folder, as a path relative to the root.

.DESCRIPTION
The function looks in packages, examples and documentation/samples. It ignores the .dart_tool folders.
#>
function Get-CiTestPackages {
    $folders = @('packages', 'examples', 'documentation')
    $found = foreach ($folder in $folders) {
        $start = Join-Path $script:Root $folder
        if (-not (Test-Path $start)) { continue }
        Get-ChildItem -Path $start -Filter 'pubspec.yaml' -Recurse -File |
            Where-Object { $_.FullName -notmatch '[\\/]\.dart_tool[\\/]' } |
            Where-Object { Test-Path (Join-Path $_.DirectoryName 'test') -PathType Container } |
            ForEach-Object { [System.IO.Path]::GetRelativePath($script:Root, $_.DirectoryName).Replace('\', '/') }
    }
    $found | Sort-Object
}

Export-ModuleMember -Function Get-CiRoot, Test-GitHubActions, Start-CiGroup, Stop-CiGroup, Write-CiError,
    Invoke-CiCommand, Get-CiTestPackages
