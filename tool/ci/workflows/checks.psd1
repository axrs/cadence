# The checks of each push and pull request.
#
# .github/workflows/checks.yaml calls one job of this file for each job of GitHub Actions. Run all jobs on a local
# machine with: pwsh tool/ci/Invoke-Workflow.ps1 -Workflow checks
@{
    Name        = 'checks'
    Description = 'The format, the analysis, the dependency rules and the tests of each package'
    Jobs        = @(
        @{
            Name        = 'analyze'
            Description = 'The format, the analysis with --fatal-infos, the dependency rules and the workflow files'
            Steps       = @(
                @{ Name = 'Get the dependencies'; Script = 'Invoke-PubGet.ps1' }
                @{ Name = 'Check the format'; Script = 'Test-Format.ps1' }
                @{ Name = 'Analyze'; Script = 'Test-Analyze.ps1' }
                @{ Name = 'Check the imports'; Script = 'Test-Imports.ps1' }
                @{ Name = 'Check the workflows'; Script = 'Test-Workflows.ps1' }
            )
        }
        @{
            Name        = 'test'
            Description = 'The tests of each package, with the web compile check. Set CADENCE_COVERAGE=1 for lcov'
            Steps       = @(
                @{ Name = 'Get the dependencies'; Script = 'Invoke-PubGet.ps1' }
                @{ Name = 'Test each package'; Script = 'Test-Packages.ps1' }
            )
        }
    )
}
