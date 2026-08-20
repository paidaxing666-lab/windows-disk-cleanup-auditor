[CmdletBinding()]
param(
    [ValidatePattern('^[A-Za-z]$')]
    [string]$Drive = 'C',

    [string]$ProfilePath,

    [switch]$Deep,

    [ValidateRange(50, 102400)]
    [int]$LargeFileThresholdMB = 500,

    [ValidateRange(1, 200)]
    [int]$MaxLargeFiles = 40,

    [string]$OutputPath
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Get-SafeTreeStat {
    param([Parameter(Mandatory = $true)][string]$LiteralPath)

    $totalBytes = [int64]0
    $fileCount = [int64]0
    $deniedCount = [int64]0
    $newest = $null

    if (-not (Test-Path -LiteralPath $LiteralPath -PathType Container)) {
        return [pscustomobject]@{
            Exists = $false; SizeBytes = [int64]0; FileCount = [int64]0
            DeniedCount = [int64]0; NewestWrite = $null; ReparseRoot = $false
        }
    }

    $rootItem = Get-Item -LiteralPath $LiteralPath -Force
    if (($rootItem.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        return [pscustomobject]@{
            Exists = $true; SizeBytes = [int64]0; FileCount = [int64]0
            DeniedCount = [int64]0; NewestWrite = $null; ReparseRoot = $true
        }
    }

    $pending = [System.Collections.Generic.Stack[string]]::new()
    $pending.Push([System.IO.Path]::GetFullPath($LiteralPath))

    while ($pending.Count -gt 0) {
        $current = $pending.Pop()
        try { $files = @(Get-ChildItem -LiteralPath $current -Force -File -ErrorAction Stop) }
        catch { $files = @(); $deniedCount++ }

        foreach ($file in $files) {
            try {
                $totalBytes += [int64]$file.Length
                $fileCount++
                if (($null -eq $newest) -or ($file.LastWriteTimeUtc -gt $newest)) {
                    $newest = $file.LastWriteTimeUtc
                }
            }
            catch { $deniedCount++ }
        }

        try { $directories = @(Get-ChildItem -LiteralPath $current -Force -Directory -ErrorAction Stop) }
        catch { $directories = @(); $deniedCount++ }

        foreach ($directory in $directories) {
            if (($directory.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -eq 0) {
                $pending.Push($directory.FullName)
            }
        }
    }

    return [pscustomobject]@{
        Exists = $true; SizeBytes = $totalBytes; FileCount = $fileCount
        DeniedCount = $deniedCount; NewestWrite = $newest; ReparseRoot = $false
    }
}

function Get-LargeFilesSafe {
    param(
        [Parameter(Mandatory = $true)][string]$LiteralPath,
        [Parameter(Mandatory = $true)][int64]$MinimumBytes,
        [Parameter(Mandatory = $true)][int]$Limit
    )

    $matches = [System.Collections.Generic.List[object]]::new()
    if (-not (Test-Path -LiteralPath $LiteralPath -PathType Container)) { return @() }
    $rootItem = Get-Item -LiteralPath $LiteralPath -Force
    if (($rootItem.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { return @() }

    $pending = [System.Collections.Generic.Stack[string]]::new()
    $pending.Push([System.IO.Path]::GetFullPath($LiteralPath))
    while ($pending.Count -gt 0) {
        $current = $pending.Pop()
        try {
            foreach ($file in @(Get-ChildItem -LiteralPath $current -Force -File -ErrorAction Stop)) {
                if ([int64]$file.Length -ge $MinimumBytes) {
                    $matches.Add([pscustomobject]@{
                        Path = $file.FullName; SizeBytes = [int64]$file.Length
                        SizeGB = [math]::Round($file.Length / 1GB, 3)
                        LastWriteUtc = $file.LastWriteTimeUtc
                    })
                }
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
    return @($matches | Sort-Object SizeBytes -Descending | Select-Object -First $Limit)
}

function New-PathStat {
    param([Parameter(Mandatory = $true)][string]$LiteralPath)
    $stat = Get-SafeTreeStat -LiteralPath $LiteralPath
    return [pscustomobject]@{
        Path = [System.IO.Path]::GetFullPath($LiteralPath); Exists = $stat.Exists
        SizeBytes = $stat.SizeBytes; SizeGB = [math]::Round($stat.SizeBytes / 1GB, 3)
        FileCount = $stat.FileCount; DeniedCount = $stat.DeniedCount
        NewestWrite = $stat.NewestWrite; ReparseRoot = $stat.ReparseRoot
    }
}

$driveLetter = $Drive.ToUpperInvariant()
$driveRoot = "$driveLetter`:\"
$driveInfo = [System.IO.DriveInfo]::new($driveRoot)
if (-not $driveInfo.IsReady) { throw "Drive $driveRoot is not ready." }

$userProfilePath = $ProfilePath
if ([string]::IsNullOrWhiteSpace($userProfilePath)) {
    $userProfilePath = [Environment]::GetFolderPath('UserProfile')
}
if ([string]::IsNullOrWhiteSpace($userProfilePath)) { $userProfilePath = $env:USERPROFILE }
$userProfilePath = [System.IO.Path]::GetFullPath($userProfilePath).TrimEnd('\')
if ($userProfilePath.Equals([System.IO.Path]::GetPathRoot($userProfilePath).TrimEnd('\'), [System.StringComparison]::OrdinalIgnoreCase)) {
    throw "ProfilePath cannot be a drive root: $userProfilePath"
}
$localAppDataPath = Join-Path $userProfilePath 'AppData\Local'
$roamingAppDataPath = Join-Path $userProfilePath 'AppData\Roaming'
$windowsPath = $env:SystemRoot
$programDataPath = $env:ProgramData

$candidateDefinitions = @(
    [pscustomobject]@{ Code = 'C01'; Paths = @((Join-Path $localAppDataPath 'NVIDIA\DXCache')); Function = 'NVIDIA GPU shader cache'; Consequence = 'Games may stutter briefly while shaders rebuild.' },
    [pscustomobject]@{ Code = 'C02'; Paths = @((Join-Path $localAppDataPath 'JianyingPro\User Data\Cache')); Function = 'Jianying preview and benchmark cache'; Consequence = 'Previews rebuild; drafts and resources must remain untouched.' },
    [pscustomobject]@{ Code = 'C03'; Paths = @((Join-Path $localAppDataPath 'pip\cache')); Function = 'Downloaded Python package cache'; Consequence = 'Future package installs download files again.' },
    [pscustomobject]@{ Code = 'C04'; Paths = @((Join-Path $localAppDataPath 'Arduino15\staging')); Function = 'Arduino board-package download cache'; Consequence = 'Installed toolchains remain; future installs redownload archives.' },
    [pscustomobject]@{ Code = 'C05'; Paths = @((Join-Path $localAppDataPath 'SquirrelTemp')); Function = 'Electron/Squirrel updater temporary files'; Consequence = 'Usually no visible effect.' },
    [pscustomobject]@{ Code = 'C06'; Paths = @((Join-Path $roamingAppDataPath 'Tencent\Logs')); Function = 'Tencent diagnostic logs'; Consequence = 'Old troubleshooting history is lost.' },
    [pscustomobject]@{ Code = 'C07'; Paths = @((Join-Path $localAppDataPath 'NetEase\CloudMusic\update')); Function = 'NetEase CloudMusic updater payloads'; Consequence = 'A future update may redownload.' },
    [pscustomobject]@{ Code = 'C08'; Paths = @((Join-Path $localAppDataPath 'D3DSCache'), (Join-Path $programDataPath 'Microsoft\Windows\WER'), (Join-Path $windowsPath 'Temp'), (Join-Path $windowsPath 'SoftwareDistribution\Download')); Function = 'D3D, error-reporting, Windows temp, and update download caches'; Consequence = 'Locked files remain; Windows may rebuild or redownload cache data.' }
)

$reviewDefinitions = @(
    [pscustomobject]@{ Code = 'B01'; Paths = @((Join-Path $localAppDataPath 'NetEase\CloudMusic\Cache')); Function = 'NetEase CloudMusic playback and offline cache'; Consequence = 'Cached or offline songs are removed and must be downloaded again.' },
    [pscustomobject]@{ Code = 'B02'; Paths = @((Join-Path $programDataPath 'NVIDIA Corporation\NVIDIA App\UpdateFramework\ota-artifacts')); Function = 'NVIDIA App driver and update payloads'; Consequence = 'A pending or future driver update may need to download these files again.' },
    [pscustomobject]@{ Code = 'B03'; Paths = @((Join-Path $programDataPath 'Ubisoft\Ubisoft Game Launcher\patch')); Function = 'Ubisoft game patch downloads'; Consequence = 'Downloaded patch progress is lost and Ubisoft may redownload it.' },
    [pscustomobject]@{ Code = 'B04'; Paths = @((Join-Path $localAppDataPath 'Wooduan\Preload')); Function = 'Application preload assets'; Consequence = 'The owning app may redownload assets or require repair.' },
    [pscustomobject]@{ Code = 'B05'; Paths = @((Join-Path $localAppDataPath 'Temp')); Function = 'Current user temporary workspace'; Consequence = 'Active installers or applications can lose temporary working files; locked files remain.' },
    [pscustomobject]@{ Code = 'B06'; Paths = @((Join-Path $userProfilePath '.cache\codex-runtimes')); Function = 'Codex runtime cache'; Consequence = 'Codex may redownload runtimes; do not clean while Codex is using them.' }
)

$candidateRows = @()
foreach ($definition in $candidateDefinitions) {
    $pathStats = @()
    foreach ($path in $definition.Paths) {
        $fullPath = [System.IO.Path]::GetFullPath($path)
        if ([System.IO.Path]::GetPathRoot($fullPath).Equals($driveRoot, [System.StringComparison]::OrdinalIgnoreCase)) {
            $pathStats += New-PathStat -LiteralPath $fullPath
        }
    }
    $candidateSize = [int64](($pathStats | Measure-Object SizeBytes -Sum).Sum)
    $candidateRows += [pscustomobject]@{
        Code = $definition.Code; Class = 'C'; Function = $definition.Function
        Consequence = $definition.Consequence; SizeBytes = $candidateSize
        SizeGB = [math]::Round($candidateSize / 1GB, 3); Paths = $pathStats
    }
}

$reviewRows = @()
foreach ($definition in $reviewDefinitions) {
    $pathStats = @()
    foreach ($path in $definition.Paths) {
        $fullPath = [System.IO.Path]::GetFullPath($path)
        if ([System.IO.Path]::GetPathRoot($fullPath).Equals($driveRoot, [System.StringComparison]::OrdinalIgnoreCase)) {
            $pathStats += New-PathStat -LiteralPath $fullPath
        }
    }
    $reviewSize = [int64](($pathStats | Measure-Object SizeBytes -Sum).Sum)
    $reviewRows += [pscustomobject]@{
        Code = $definition.Code; Class = 'B'; Function = $definition.Function
        Consequence = $definition.Consequence; SizeBytes = $reviewSize
        SizeGB = [math]::Round($reviewSize / 1GB, 3); Paths = $pathStats
    }
}

$majorRows = @()
$profileRows = @()
$largeUserFiles = @()
if ($Deep) {
    foreach ($name in @('Windows', 'Program Files', 'Program Files (x86)', 'ProgramData', 'Users')) {
        $path = Join-Path $driveRoot $name
        if (Test-Path -LiteralPath $path -PathType Container) { $majorRows += New-PathStat -LiteralPath $path }
    }
    if ([System.IO.Path]::GetPathRoot($userProfilePath).Equals($driveRoot, [System.StringComparison]::OrdinalIgnoreCase)) {
        foreach ($directory in @(Get-ChildItem -LiteralPath $userProfilePath -Force -Directory -ErrorAction SilentlyContinue)) {
            if (($directory.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -eq 0) {
                $profileRows += New-PathStat -LiteralPath $directory.FullName
            }
        }
        $largeUserFiles = Get-LargeFilesSafe -LiteralPath $userProfilePath -MinimumBytes ([int64]$LargeFileThresholdMB * 1MB) -Limit $MaxLargeFiles
    }
}

$rootFiles = @()
foreach ($file in @(Get-ChildItem -LiteralPath $driveRoot -Force -File -ErrorAction SilentlyContinue)) {
    $rootFiles += [pscustomobject]@{
        Path = $file.FullName; SizeBytes = [int64]$file.Length
        SizeGB = [math]::Round($file.Length / 1GB, 3)
        Attributes = [string]$file.Attributes; LastWriteUtc = $file.LastWriteTimeUtc
    }
}

$result = [pscustomobject]@{
    SchemaVersion = 1; ScanType = 'read-only'; GeneratedUtc = [DateTime]::UtcNow
    PartialAccessWarning = 'Sizes can be partial when Windows denies access. Disclose DeniedCount and missing protected files.'
    Drive = [pscustomobject]@{
        Root = $driveRoot; Format = $driveInfo.DriveFormat
        TotalGB = [math]::Round($driveInfo.TotalSize / 1GB, 2)
        UsedGB = [math]::Round(($driveInfo.TotalSize - $driveInfo.AvailableFreeSpace) / 1GB, 2)
        FreeGB = [math]::Round($driveInfo.AvailableFreeSpace / 1GB, 2)
    }
    MajorDirectories = @($majorRows | Sort-Object SizeBytes -Descending)
    ProfileDirectories = @($profileRows | Sort-Object SizeBytes -Descending)
    LargeUserFiles = $largeUserFiles
    RootFiles = @($rootFiles | Sort-Object SizeBytes -Descending)
    KnownCleanupCandidates = $candidateRows
    ReviewCandidates = $reviewRows
}

$json = $result | ConvertTo-Json -Depth 8
if ([string]::IsNullOrWhiteSpace($OutputPath)) {
    $json
}
else {
    $outputFullPath = [System.IO.Path]::GetFullPath($OutputPath)
    [System.IO.File]::WriteAllText($outputFullPath, $json, [System.Text.UTF8Encoding]::new($false))
}
