# The lint of the code with DCM.
#
# DCM needs a license, so this workflow runs only on a local machine, and has no file in .github/workflows. Run it
# with: pwsh tool/ci/Invoke-Workflow.ps1 -Workflow lint
@{
    Name        = 'lint'
    Description = 'The lint of the code with the recommended presets of DCM, against tool/ci/dcm_baseline.json'
    LocalOnly   = $true
    Jobs        = @(
        @{
            Name        = 'dcm'
            Description = 'DCM, which fails on an issue that is not in the baseline'
            Steps       = @(
                @{ Name = 'Get the dependencies'; Script = 'Invoke-PubGet.ps1' }
                @{ Name = 'Lint with DCM'; Script = 'Test-Dcm.ps1' }
            )
        }
    )
}
