<#
.SYNOPSIS
Fails if a Dart file does not have the format of `dart format`.

.DESCRIPTION
The script changes no file. To change the files, run `dart format .` at the root.
#>
Import-Module (Join-Path $PSScriptRoot 'CadenceCi.psm1') -Force
$code = Invoke-CiCommand -FilePath 'dart' -ArgumentList @('format', '--output=none', '--set-exit-if-changed', '.')
if ($code -ne 0) { Write-CiError 'Some files do not have the format of dart format. Run "dart format ." at the root.' }
exit $code
