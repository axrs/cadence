<#
.SYNOPSIS
Gets the dependencies of each package of the workspace.

.DESCRIPTION
The repository is a pub workspace, so one `dart pub get` at the root resolves each package.
#>
Import-Module (Join-Path $PSScriptRoot 'CadenceCi.psm1') -Force
exit (Invoke-CiCommand -FilePath 'dart' -ArgumentList @('pub', 'get'))
