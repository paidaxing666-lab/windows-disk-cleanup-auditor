[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$ProfilePath,

    [Parameter(Mandatory = $true)]
    [string[]]$Codes,

    [switch]$Execute,

    [switch]$AllowReviewRisk,

    [string]$OutputPath
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Get-SafeTreeSize {
    param([Parameter(Mandatory = $true)][string]$LiteralPath)

    $totalBytes = [int64]0
    if (-not (Test-Path -LiteralPath $LiteralPath -PathType Container)) { return $totalBytes }

    $pending = [System.Collections.Generic.Stack[string]]::new()
    $pending.Push([System.IO.Path]::GetFullPath($LiteralPath))
    while ($pending.Count -gt 0) {
        $current = $pending.Pop()
        try {
            foreach ($file in @(Get-ChildItem -LiteralPath $current -Force -File -ErrorAction Stop)) {
                $totalBytes += [int64]$file.Length
            }
        }
        catch {}
        try {
            foreach ($directory in @(Get-ChildItem -LiteralPath $current -Force -Directory -ErrorAction Stop)) {
                if (($directory.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -eq 0) {
                    $pending.Push($directory.FullName)
                }
            }
        }
        catch {}
    }
    return $totalBytes
}

$userProfilePath = [System.IO.Path]::GetFullPath($ProfilePath).TrimEnd('\')
if ($userProfilePath.Equals([System.IO.Path]::GetPathRoot($userProfilePath).TrimEnd('\'), [System.StringComparison]::OrdinalIgnoreCase)) {
    throw "ProfilePath cannot be a drive root: $userProfilePath"
}
$localAppDataPath = Join-Path $userProfilePath 'AppData\Local'
$roamingAppDataPath = Join-Path $userProfilePath 'AppData\Roaming'
$windowsPath = [System.IO.Path]::GetFullPath($env:SystemRoot).TrimEnd('\')
$programDataPath = [System.IO.Path]::GetFullPath($env:ProgramData).TrimEnd('\')

$catalog = @{
    C01 = @((Join-Path $localAppDataPath 'NVIDIA\DXCache'))
    C02 = @((Join-Path $localAppDataPath 'JianyingPro\User Data\Cache'))
    C03 = @((Join-Path $localAppDataPath 'pip\cache'))
    C04 = @((Join-Path $localAppDataPath 'Arduino15\staging'))
    C05 = @((Join-Path $localAppDataPath 'SquirrelTemp'))
    C06 = @((Join-Path $roamingAppDataPath 'Tencent\Logs'))
    C07 = @((Join-Path $localAppDataPath 'NetEase\CloudMusic\update'))
    C08 = @(
        (Join-Path $localAppDataPath 'D3DSCache'),
        (Join-Path $programDataPath 'Microsoft\Windows\WER'),
        (Join-Path $windowsPath 'Temp'),
        (Join-Path $windowsPath 'SoftwareDistribution\Download')
    )
    B01 = @((Join-Path $localAppDataPath 'NetEase\CloudMusic\Cache'))
    B02 = @((Join-Path $programDataPath 'NVIDIA Corporation\NVIDIA App\UpdateFramework\ota-artifacts'))
    B03 = @((Join-Path $programDataPath 'Ubisoft\Ubisoft Game Launcher\patch'))
    B04 = @((Join-Path $localAppDataPath 'Wooduan\Preload'))
    B05 = @((Join-Path $localAppDataPath 'Temp'))
    B06 = @((Join-Path $userProfilePath '.cache\codex-runtimes'))
}

$selectedCodes = @(
    $Codes |
        ForEach-Object { $_ -split ',' } |
        ForEach-Object { $_.Trim().ToUpperInvariant() } |
        Where-Object { $_ } |
        Sort-Object -Unique
)
if ($selectedCodes.Count -eq 0) { throw 'At least one cleanup code is required.' }
foreach ($code in $selectedCodes) {
    if (-not $catalog.ContainsKey($code)) { throw "Unknown or unsupported cleanup code: $code" }
    if ($code.StartsWith('B') -and -not $AllowReviewRisk) {
        throw "Review-risk code $code requires -AllowReviewRisk after explicit user confirmation."
    }
}

$forbiddenRoots = @(
    [System.IO.Path]::GetPathRoot($userProfilePath).TrimEnd('\'),
    [System.IO.Path]::GetFullPath($userProfilePath).TrimEnd('\'),
    [System.IO.Path]::GetFullPath($localAppDataPath).TrimEnd('\'),
    [System.IO.Path]::GetFullPath($roamingAppDataPath).TrimEnd('\'),
    $windowsPath,
    $programDataPath
)

$results = @()
foreach ($code in $selectedCodes) {
    foreach ($configuredPath in $catalog[$code]) {
        $root = [System.IO.Path]::GetFullPath($configuredPath).TrimEnd('\')
        $driveRoot = [System.IO.Path]::GetPathRoot($root).TrimEnd('\')
        if ($forbiddenRoots -contains $root -or $root.Equals($driveRoot, [System.StringComparison]::OrdinalIgnoreCase)) {
            throw "Refusing unsafe cleanup root: $root"
        }

        if (-not (Test-Path -LiteralPath $root -PathType Container)) {
            $results += [pscustomobject]@{
                Code = $code; Path = $root; Mode = if ($Execute) { 'Execute' } else { 'Preview' }
                Status = 'Missing'; BeforeBytes = [int64]0; AfterBytes = [int64]0
                FreedBytes = [int64]0; DeletedItems = 0; SkippedLinks = 0; Errors = @()
            }
            continue
        }

        $rootItem = Get-Item -LiteralPath $root -Force
        if (($rootItem.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
            $results += [pscustomobject]@{
                Code = $code; Path = $root; Mode = if ($Execute) { 'Execute' } else { 'Preview' }
                Status = 'SkippedReparseRoot'; BeforeBytes = [int64]0; AfterBytes = [int64]0
                FreedBytes = [int64]0; DeletedItems = 0; SkippedLinks = 1
                Errors = @('The cleanup root is a reparse point.')
            }
            continue
        }

        $beforeBytes = Get-SafeTreeSize -LiteralPath $root
        $deletedItems = 0
        $skippedLinks = 0
        $errors = [System.Collections.Generic.List[string]]::new()

        if ($Execute) {
            foreach ($item in @(Get-ChildItem -LiteralPath $root -Force -ErrorAction SilentlyContinue)) {
                $child = [System.IO.Path]::GetFullPath($item.FullName)
                if (-not $child.StartsWith($root + '\', [System.StringComparison]::OrdinalIgnoreCase)) {
                    throw "Resolved child escaped approved root: $child"
                }
                if (($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
                    $skippedLinks++
                    continue
                }
                try {
                    Remove-Item -LiteralPath $child -Force -Recurse -ErrorAction Stop
                    $deletedItems++
                }
                catch { $errors.Add($_.Exception.Message) }
            }
        }

        $afterBytes = if ($Execute) { Get-SafeTreeSize -LiteralPath $root } else { $beforeBytes }
        $results += [pscustomobject]@{
            Code = $code; Path = $root; Mode = if ($Execute) { 'Execute' } else { 'Preview' }
            Status = if ($Execute) { 'CompletedWithPossibleSkips' } else { 'AwaitingExplicitApprovalAndExecuteSwitch' }
            BeforeBytes = $beforeBytes; BeforeGB = [math]::Round($beforeBytes / 1GB, 3)
            AfterBytes = $afterBytes; AfterGB = [math]::Round($afterBytes / 1GB, 3)
            FreedBytes = $beforeBytes - $afterBytes
            FreedGB = [math]::Round(($beforeBytes - $afterBytes) / 1GB, 3)
            DeletedItems = $deletedItems; SkippedLinks = $skippedLinks; Errors = @($errors)
        }
    }
}

$systemDrive = [System.IO.DriveInfo]::new([System.IO.Path]::GetPathRoot($windowsPath))
$result = [pscustomobject]@{
    Mode = if ($Execute) { 'Execute' } else { 'PreviewOnly' }
    Codes = $selectedCodes; Results = $results
    FreeGBNow = [math]::Round($systemDrive.AvailableFreeSpace / 1GB, 2)
}

$json = $result | ConvertTo-Json -Depth 6
if ([string]::IsNullOrWhiteSpace($OutputPath)) {
    $json
}
else {
    $outputFullPath = [System.IO.Path]::GetFullPath($OutputPath)
    [System.IO.File]::WriteAllText($outputFullPath, $json, [System.Text.UTF8Encoding]::new($false))
}
