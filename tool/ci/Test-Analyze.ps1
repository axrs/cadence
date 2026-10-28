<#
.SYNOPSIS
Fails if `dart analyze` finds an error, a warning or an info.
#>
Import-Module (Join-Path $PSScriptRoot 'CadenceCi.psm1') -Force
exit (Invoke-CiCommand -FilePath 'dart' -ArgumentList @('analyze', '--fatal-infos'))
