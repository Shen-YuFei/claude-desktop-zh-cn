# Run by the ClaudeDesktopZhCn-AutoRepatch scheduled task, elevated, from the copy that install_windows.ps1 -AutoRepatch
# keeps under Program Files. A Desktop update installs a new MSIX package folder without the patch; when the folder of
# the installed package lacks the language file the installer writes, run the installer again with the saved options.
$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
$settings = Get-Content -LiteralPath (Join-Path $root "auto-repatch.json") -Raw -Encoding UTF8 | ConvertFrom-Json

$package = @(Get-AppxPackage -Name $settings.PackageName -ErrorAction SilentlyContinue |
        Where-Object { $_.InstallLocation -and (Test-Path -LiteralPath $_.InstallLocation) } |
        Sort-Object { [version]$_.Version } -Descending)[0]
if (-not $package) {
    # Not installed, or in the middle of an update: look again next time.
    exit 0
}
$marker = Join-Path $package.InstallLocation "app\resources\$($settings.Language).json"
if (Test-Path -LiteralPath $marker) {
    exit 0
}

# Stop after three failed installs of one version, rather than closing Desktop every ten minutes.
$statePath = Join-Path $root "auto-repatch-state.json"
$version = [string]$package.Version
$attempts = 0
if (Test-Path -LiteralPath $statePath) {
    $state = Get-Content -LiteralPath $statePath -Raw -Encoding UTF8 | ConvertFrom-Json
    if ([string]$state.Version -eq $version) {
        $attempts = [int]$state.Attempts
    }
}
if ($attempts -ge 3) {
    exit 0
}

$env:CLAUDE_ZH_SKIP_UPDATE_CHECK = "1"
$options = @{
    Action = "install"
    Language = [string]$settings.Language
    AllowTakeOwnership = $true
    ExtraPatches = @($settings.ExtraPatches)
}
if ($settings.DisplayName) {
    $options.DisplayName = [string]$settings.DisplayName
}
# The installer keeps its own log, install-windows.log next to this folder.
& (Join-Path $PSScriptRoot "install_windows.ps1") @options *> $null
$exitCode = $LASTEXITCODE
$patched = ($exitCode -eq 0) -and (Test-Path -LiteralPath $marker)

$result = if ($patched) { "patched" } else { "failed, exit code $exitCode" }
$state = [ordered]@{
    Version = $version
    Attempts = $attempts + 1
    Result = $result
    Time = (Get-Date).ToString("s")
}
[System.IO.File]::WriteAllText($statePath, ($state | ConvertTo-Json), (New-Object System.Text.UTF8Encoding $false))
if ($patched) { exit 0 } else { exit 1 }
