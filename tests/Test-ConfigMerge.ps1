$ErrorActionPreference = 'Stop'
if ($env:OS -ne 'Windows_NT') {
    Write-Host 'SKIP: the configuration helpers build Windows paths.'
    return
}
. (Join-Path $PSScriptRoot 'Load-InstallerFunctions.ps1') -FunctionNames @(
    'Get-ThirdPartyConfigLibraryPaths',
    'Get-ExistingThirdPartyConfigLibraryPaths',
    'Test-ThirdPartyApiConfig',
    'Get-JsonObjectOrBackup',
    'Save-JsonNoBom',
    'Add-OrSetJsonProperty',
    'Ensure-ConfigLibraryEntry',
    'Read-ThirdPartyConfigFile',
    'Merge-ThirdPartyConfig',
    'Get-ClaudeConfigPaths',
    'Set-ClaudeLocale'
)

# Keep this file pure ASCII: Windows PowerShell 5.1 reads BOM-less scripts as ANSI.
$Utf8NoBom = New-Object System.Text.UTF8Encoding $false
function Get-ClaudeAppxPackages { @() }

# Desktop writes its JSON as UTF-8 without a BOM, which Windows PowerShell 5.1 reads as ANSI unless told otherwise;
# a read and write back then garbles every value outside ASCII, such as Chinese organization instructions.
$text = -join @([char]0x4E2D, [char]0x6587, [char]0x8BF4, [char]0x660E, [char]0x3002)

function Read-Json([string]$Path) {
    return [IO.File]::ReadAllText($Path, [Text.Encoding]::UTF8) | ConvertFrom-Json
}

$temp = Join-Path ([IO.Path]::GetTempPath()) ('claude-desktop-config-' + [guid]::NewGuid().ToString('N'))
$variables = @('APPDATA', 'LOCALAPPDATA', 'CLAUDE_ZH_ORIGINAL_APPDATA', 'CLAUDE_ZH_ORIGINAL_LOCALAPPDATA', 'CLAUDE_ZH_ORIGINAL_USER_PROFILE')
$saved = @{}
foreach ($name in $variables) { $saved[$name] = [Environment]::GetEnvironmentVariable($name) }

function Use-Profile([string]$Name) {
    $env:APPDATA = Join-Path $temp "$Name\Roaming"
    $env:LOCALAPPDATA = Join-Path $temp "$Name\Local"
    New-Item -ItemType Directory -Path $env:APPDATA, $env:LOCALAPPDATA -Force | Out-Null
    return Join-Path $env:LOCALAPPDATA 'Claude-3p\configLibrary'
}

try {
    foreach ($name in $variables) { [Environment]::SetEnvironmentVariable($name, $null) }
    New-Item -ItemType Directory -Path $temp -Force | Out-Null

    $overridePath = Join-Path $temp 'overrides.json'
    [IO.File]::WriteAllText($overridePath, '{"sshHostAllowlist": ["100.64.0.2"], "defaultModelEffort": "xhigh"}', $Utf8NoBom)
    $overrides = Read-ThirdPartyConfigFile $overridePath

    foreach ($bad in @(@{ Name = 'missing.json'; Body = $null }, @{ Name = 'list.json'; Body = '[1, 2]' })) {
        $badPath = Join-Path $temp $bad.Name
        if ($null -ne $bad.Body) { [IO.File]::WriteAllText($badPath, $bad.Body, $Utf8NoBom) }
        $refused = $false
        try { [void](Read-ThirdPartyConfigFile $badPath) } catch { $refused = $true }
        if (-not $refused) { throw "Read-ThirdPartyConfigFile should refuse $($bad.Name)." }
    }

    # A machine without a configuration gets a new library where Desktop looks for one.
    $library = Use-Profile 'fresh'
    Merge-ThirdPartyConfig $overrides
    $metaPath = Join-Path $library '_meta.json'
    $meta = Read-Json $metaPath
    if (-not $meta.appliedId -or @($meta.entries).Count -ne 1 -or @($meta.entries)[0].id -ne $meta.appliedId) {
        throw 'A new library should apply the one configuration it lists.'
    }
    if ([IO.File]::ReadAllText($metaPath) -notmatch '"entries"\s*:\s*\[') {
        throw 'The library entries should be saved as a list.'
    }
    $configPath = Join-Path $library "$($meta.appliedId).json"
    $config = Read-Json $configPath
    if (@($config.sshHostAllowlist).Count -ne 1 -or $config.sshHostAllowlist[0] -ne '100.64.0.2' -or $config.defaultModelEffort -ne 'xhigh') {
        throw 'A new configuration should hold the overrides.'
    }
    if ([IO.File]::ReadAllText($configPath) -notmatch '"sshHostAllowlist"\s*:\s*\[') {
        throw 'A one-element list should stay a list.'
    }

    # A configured library keeps what the overrides do not name: the key and the non-ASCII text.
    $library = Use-Profile 'configured'
    New-Item -ItemType Directory -Path $library -Force | Out-Null
    $id = 'a3c179ab-1700-4b6d-8804-e2e595040f27'
    [IO.File]::WriteAllText((Join-Path $library '_meta.json'),
        "{`"appliedId`": `"$id`", `"entries`": [{`"id`": `"$id`", `"name`": `"Default`"}]}", $Utf8NoBom)
    $before = [pscustomobject]@{
        inferenceProvider = 'gateway'
        inferenceGatewayApiKey = 'sk-test'
        organizationInstructions = $text
        sshHostAllowlist = @('10.0.0.1', '10.0.0.2')
    }
    $configPath = Join-Path $library "$id.json"
    [IO.File]::WriteAllText($configPath, ($before | ConvertTo-Json -Depth 5), $Utf8NoBom)
    Merge-ThirdPartyConfig $overrides
    $after = Read-Json $configPath
    if ($after.organizationInstructions -cne $text) {
        throw 'Merging should keep text outside ASCII as it was.'
    }
    if ($after.inferenceGatewayApiKey -cne 'sk-test' -or $after.inferenceProvider -cne 'gateway') {
        throw 'Merging should keep the keys the overrides do not name.'
    }
    if (@($after.sshHostAllowlist).Count -ne 1 -or $after.sshHostAllowlist[0] -ne '100.64.0.2' -or $after.defaultModelEffort -ne 'xhigh') {
        throw 'Merging should set the keys the overrides name.'
    }
    if ((Read-Json (Join-Path $library '_meta.json')).appliedId -ne $id) {
        throw 'Merging should keep the applied configuration.'
    }

    # Setting the locale rewrites Desktop's config.json; its other values keep their text.
    $localeConfig = Join-Path $env:APPDATA 'Claude-3p\config.json'
    New-Item -ItemType Directory -Path (Split-Path -Parent $localeConfig) -Force | Out-Null
    [IO.File]::WriteAllText($localeConfig, ([pscustomobject]@{ locale = 'en-US'; title = $text } | ConvertTo-Json), $Utf8NoBom)
    Set-ClaudeLocale 'zh-CN'
    $localeAfter = Read-Json $localeConfig
    if ($localeAfter.locale -ne 'zh-CN' -or $localeAfter.title -cne $text) {
        throw 'Setting the locale should keep the other values of config.json as they were.'
    }
}
finally {
    foreach ($name in $variables) { [Environment]::SetEnvironmentVariable($name, $saved[$name]) }
    Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Host 'PASS: 3P configuration merge keeps unnamed keys and non-ASCII text; locale writes keep config.json text.'
