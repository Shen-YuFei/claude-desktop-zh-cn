# Run by the ClaudeDesktopZhCn-AutoRepatch scheduled task, elevated, from the copy that install_windows.ps1 -AutoRepatch
# keeps under Program Files. A Desktop update installs a new MSIX package folder without the patch; when the folder of
# the installed package lacks the language file the installer writes, run the installer again with the saved options.
$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
$settings = Get-Content -LiteralPath (Join-Path $root "auto-repatch.json") -Raw -Encoding UTF8 | ConvertFrom-Json
function Test-DesktopRunning {
    # Desktop's claude.exe runs from its package folder; a Claude Code CLI of the same name runs from elsewhere.
    @(Get-CimInstance Win32_Process -Filter "Name = 'claude.exe'" -ErrorAction SilentlyContinue |
            Where-Object { $_.ExecutablePath -match '(?i)\\WindowsApps\\Claude_' }).Count -gt 0
}

# Desktop's own update stages the new package and quits, for Windows to register it; but the Cowork service runs from
# the old package's folder, so the registration waits, and Desktop, started again, quits at once (12-18, 19.28495 to
# 19.39161). With Desktop closed, stop the service and register the newest staged package, to be patched below.
$registered = @(Get-AppxPackage -Name $settings.PackageName -ErrorAction SilentlyContinue | Sort-Object { [version]$_.Version } -Descending)[0]
$staged = @(Get-AppxPackage -AllUsers -Name $settings.PackageName -ErrorAction SilentlyContinue |
        Where-Object { $registered -and [version]$_.Version -gt [version]$registered.Version } |
        Sort-Object { [version]$_.Version } -Descending)[0]
# Windows logs the deferral (event 658, a trigger of this task) while Desktop still runs, and Desktop left open to
# relaunch later runs on with the update staged: wait for it to close, within the task's 30 minutes.
if ($staged) {
    $deadline = (Get-Date).AddMinutes(20)
    while ((Test-DesktopRunning) -and (Get-Date) -lt $deadline) {
        Start-Sleep -Seconds 5
    }
}

# A manual run of the installer holds its lock while it restores and patches with Desktop closed: leave that run alone,
# without spending an attempt, and look again next time. Hold the lock while registering a staged update below.
$lock = New-Object System.Threading.Mutex($false, "Global\ClaudeDesktopZhCn-Installer")
try {
    try {
        if (-not $lock.WaitOne(0)) {
            exit 0
        }
    }
    catch [System.Threading.AbandonedMutexException] {
    }
    try {
        if ($staged -and -not (Test-DesktopRunning)) {
            Stop-Service -Name CoworkVMService -ErrorAction SilentlyContinue
            try {
                Add-AppxPackage -RegisterByFamilyName -MainPackage $staged.PackageFullName
            }
            catch {
                Set-Content -LiteralPath (Join-Path $root "auto-repatch.log") -Encoding UTF8 -Value "$(Get-Date -Format s) registering $($staged.PackageFullName) failed: $_"
                throw
            }
            finally {
                Start-Service -Name CoworkVMService -ErrorAction SilentlyContinue
            }
        }
    }
    finally {
        $lock.ReleaseMutex()
    }
}
finally {
    $lock.Dispose()
}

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
# The installer keeps its own log, install-windows.log next to this folder, but under a redirect Windows PowerShell
# leaves the warnings out of it, and with them every patch skipped: they go to auto-repatch.log beside it.
& (Join-Path $PSScriptRoot "install_windows.ps1") @options *> (Join-Path $root "auto-repatch.log")
$exitCode = $LASTEXITCODE
$patched = ($exitCode -eq 0) -and (Test-Path -LiteralPath $marker)
if (-not $patched) {
    # The installer closes Desktop and its Cowork service before it patches and leaves them closed when it fails, which
    # nobody sees from this hidden task: open them again.
    Start-Service -Name CoworkVMService -ErrorAction SilentlyContinue
    if (-not (Test-DesktopRunning)) {
        Start-Process -FilePath "explorer.exe" -ArgumentList "shell:AppsFolder\$($package.PackageFamilyName)!Claude"
    }
}

$result = if ($patched) { "patched" } else { "failed, exit code $exitCode" }
$state = [ordered]@{
    Version = $version
    Attempts = $attempts + 1
    Result = $result
    Time = (Get-Date).ToString("s")
}
[System.IO.File]::WriteAllText($statePath, ($state | ConvertTo-Json), (New-Object System.Text.UTF8Encoding $false))
if ($patched) { exit 0 } else { exit 1 }
