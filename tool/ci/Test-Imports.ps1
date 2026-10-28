<#
.SYNOPSIS
Fails if a package imports a package that the dependency rules do not allow.

.DESCRIPTION
The rules are in tool/check_imports.dart. The output names the rule and the import.
#>
Import-Module (Join-Path $PSScriptRoot 'CadenceCi.psm1') -Force
exit (Invoke-CiCommand -FilePath 'dart' -ArgumentList @('run', 'tool/check_imports.dart'))
