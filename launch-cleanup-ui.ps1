[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName Microsoft.VisualBasic
[System.Windows.Forms.Application]::EnableVisualStyles()

$auditScript = Join-Path $PSScriptRoot 'audit-drive.ps1'
$cleanupScript = Join-Path $PSScriptRoot 'invoke-approved-cleanup.ps1'
$script:lastAudit = $null
$script:runningProcess = $null
$script:pendingAction = $null
$script:pendingOutput = $null
$script:pendingSelection = $null
$script:checkingTree = $false

function Format-Size {
    param([int64]$Bytes)
    if ($Bytes -ge 1TB) { return ('{0:N2} TB' -f ($Bytes / 1TB)) }
    if ($Bytes -ge 1GB) { return ('{0:N2} GB' -f ($Bytes / 1GB)) }
    if ($Bytes -ge 1MB) { return ('{0:N1} MB' -f ($Bytes / 1MB)) }
    if ($Bytes -ge 1KB) { return ('{0:N1} KB' -f ($Bytes / 1KB)) }
    return "$Bytes B"
}

function Get-UiFunction {
    param([string]$Code, [string]$Fallback)
    $labels = @{
        B01 = '网易云音乐播放与离线缓存'
        B02 = 'NVIDIA App 驱动与更新安装包'
        B03 = 'Ubisoft 游戏补丁下载缓存'
        B04 = '应用预加载资源'
        B05 = '当前用户临时工作区'
        B06 = 'Codex 运行时缓存'
        C01 = 'NVIDIA GPU 着色器缓存'
        C02 = '剪映预览与性能测试缓存'
        C03 = 'Python pip 下载缓存'
        C04 = 'Arduino 开发板安装包缓存'
        C05 = 'Electron/Squirrel 更新临时文件'
        C06 = '腾讯应用诊断日志'
        C07 = '网易云音乐更新安装包'
        C08 = 'D3D、错误报告、Windows 临时与更新下载缓存'
    }
    if ($labels.ContainsKey($Code)) { return $labels[$Code] }
    return $Fallback
}

function Get-UiConsequence {
    param([string]$Code, [string]$Fallback)
    $labels = @{
        B01 = '已缓存或离线下载的歌曲会被移除，之后需要重新下载。'
        B02 = '待安装或未来的驱动更新可能需要重新下载安装包。'
        B03 = '已下载的补丁进度会丢失，Ubisoft 启动器可能重新下载。'
        B04 = '对应应用可能重新下载资源，极少数情况下需要修复应用。'
        B05 = '正在运行的安装器或应用可能丢失临时工作文件；锁定文件会跳过。'
        B06 = 'Codex 之后可能重新下载运行时；Codex 使用期间不应清理。'
        C01 = '游戏可能短暂卡顿，直到着色器缓存重新生成。'
        C02 = '预览缓存会重新生成；不会删除草稿和资源目录。'
        C03 = '以后安装 Python 包时需要重新下载文件。'
        C04 = '已安装工具链保留；以后安装开发板包时需要重新下载。'
        C05 = '通常没有可见影响。'
        C06 = '旧的故障诊断记录会丢失。'
        C07 = '以后更新网易云音乐时可能需要重新下载。'
        C08 = '锁定文件会保留；Windows 可能重新生成或下载这些缓存。'
    }
    if ($labels.ContainsKey($Code)) { return $labels[$Code] }
    return $Fallback
}

function Quote-Argument {
    param([string]$Value)
    if ($Value -notmatch '[\s"]') { return $Value }
    return '"' + $Value.Replace('"', '\"') + '"'
}

function Get-ReadyDriveLetters {
    return @(
        [System.IO.DriveInfo]::GetDrives() |
            Where-Object { $_.IsReady -and $_.DriveType -eq [System.IO.DriveType]::Fixed } |
            ForEach-Object { $_.Name.Substring(0, 1).ToUpperInvariant() }
    )
}

function New-ItemTag {
    param(
        [string]$Class,
        [string]$Code,
        [string]$Kind,
        [string]$Function,
        [string]$Consequence,
        [int64]$SizeBytes,
        [object[]]$Paths,
        [bool]$CanDelete,
        [object]$Source
    )
    return [pscustomobject]@{
        Class = $Class; Code = $Code; Kind = $Kind; Function = $Function
        Consequence = $Consequence; SizeBytes = $SizeBytes; Paths = @($Paths)
        CanDelete = $CanDelete; Source = $Source
    }
}

$form = New-Object System.Windows.Forms.Form
$form.Text = 'Windows 磁盘空间分析与安全清理'
$form.StartPosition = 'CenterScreen'
$form.MinimumSize = New-Object System.Drawing.Size(1050, 680)
$form.Size = New-Object System.Drawing.Size(1320, 820)
$form.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 9)
$form.BackColor = [System.Drawing.Color]::FromArgb(245, 247, 250)

$topPanel = New-Object System.Windows.Forms.Panel
$topPanel.Dock = 'Top'
$topPanel.Height = 78
$topPanel.Padding = New-Object System.Windows.Forms.Padding(18, 12, 18, 8)
$topPanel.BackColor = [System.Drawing.Color]::White
$form.Controls.Add($topPanel)

$titleLabel = New-Object System.Windows.Forms.Label
$titleLabel.Text = 'Windows 磁盘空间分析与安全清理'
$titleLabel.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 15, [System.Drawing.FontStyle]::Bold)
$titleLabel.AutoSize = $true
$titleLabel.Location = New-Object System.Drawing.Point(18, 10)
$topPanel.Controls.Add($titleLabel)

$driveLabel = New-Object System.Windows.Forms.Label
$driveLabel.Text = '磁盘：'
$driveLabel.AutoSize = $true
$driveLabel.Location = New-Object System.Drawing.Point(470, 17)
$topPanel.Controls.Add($driveLabel)

$driveCombo = New-Object System.Windows.Forms.ComboBox
$driveCombo.DropDownStyle = 'DropDownList'
$driveCombo.Location = New-Object System.Drawing.Point(520, 13)
$driveCombo.Width = 72
$topPanel.Controls.Add($driveCombo)

$profileLabel = New-Object System.Windows.Forms.Label
$profileLabel.Text = '用户目录：'
$profileLabel.AutoSize = $true
$profileLabel.Location = New-Object System.Drawing.Point(610, 17)
$topPanel.Controls.Add($profileLabel)

$profileCombo = New-Object System.Windows.Forms.ComboBox
$profileCombo.DropDownStyle = 'DropDownList'
$profileCombo.Location = New-Object System.Drawing.Point(685, 13)
$profileCombo.Width = 330
$topPanel.Controls.Add($profileCombo)

$deepCheck = New-Object System.Windows.Forms.CheckBox
$deepCheck.Text = '深度扫描大文件'
$deepCheck.Checked = $true
$deepCheck.AutoSize = $true
$deepCheck.Location = New-Object System.Drawing.Point(1035, 16)
$topPanel.Controls.Add($deepCheck)

$spaceLabel = New-Object System.Windows.Forms.Label
$spaceLabel.Text = '尚未分析。A 类不可删除；B 类删除有后果；C 类为低风险缓存。'
$spaceLabel.ForeColor = [System.Drawing.Color]::DimGray
$spaceLabel.AutoSize = $true
$spaceLabel.Location = New-Object System.Drawing.Point(20, 49)
$topPanel.Controls.Add($spaceLabel)

$bottomPanel = New-Object System.Windows.Forms.Panel
$bottomPanel.Dock = 'Bottom'
$bottomPanel.Height = 68
$bottomPanel.Padding = New-Object System.Windows.Forms.Padding(14, 10, 14, 10)
$bottomPanel.BackColor = [System.Drawing.Color]::White
$form.Controls.Add($bottomPanel)

$analyzeButton = New-Object System.Windows.Forms.Button
$analyzeButton.Text = '分析磁盘(&A)'
$analyzeButton.Size = New-Object System.Drawing.Size(180, 42)
$analyzeButton.Location = New-Object System.Drawing.Point(16, 12)
$analyzeButton.FlatStyle = 'Flat'
$analyzeButton.BackColor = [System.Drawing.Color]::FromArgb(64, 132, 226)
$analyzeButton.ForeColor = [System.Drawing.Color]::White
$analyzeButton.FlatAppearance.BorderSize = 0
$bottomPanel.Controls.Add($analyzeButton)

$statusLabel = New-Object System.Windows.Forms.Label
$statusLabel.Text = '就绪'
$statusLabel.AutoEllipsis = $true
$statusLabel.TextAlign = 'MiddleLeft'
$statusLabel.Location = New-Object System.Drawing.Point(215, 16)
$statusLabel.Size = New-Object System.Drawing.Size(650, 34)
$bottomPanel.Controls.Add($statusLabel)

$cleanButton = New-Object System.Windows.Forms.Button
$cleanButton.Text = '清理勾选项目(&R)'
$cleanButton.Size = New-Object System.Drawing.Size(205, 42)
$cleanButton.Anchor = 'Top,Right'
$cleanButton.Location = New-Object System.Drawing.Point(1085, 12)
$cleanButton.FlatStyle = 'Flat'
$cleanButton.BackColor = [System.Drawing.Color]::FromArgb(64, 132, 226)
$cleanButton.ForeColor = [System.Drawing.Color]::White
$cleanButton.FlatAppearance.BorderSize = 0
$cleanButton.Enabled = $false
$bottomPanel.Controls.Add($cleanButton)

$split = New-Object System.Windows.Forms.SplitContainer
$split.Dock = 'Fill'
$split.FixedPanel = [System.Windows.Forms.FixedPanel]::Panel1
$split.Panel1.Padding = New-Object System.Windows.Forms.Padding(12)
$split.Panel2.Padding = New-Object System.Windows.Forms.Padding(16)
$form.Controls.Add($split)
$split.BringToFront()

$tree = New-Object System.Windows.Forms.TreeView
$tree.Dock = 'Fill'
$tree.CheckBoxes = $true
$tree.HideSelection = $false
$tree.FullRowSelect = $true
$tree.ShowLines = $false
$tree.ShowPlusMinus = $true
$tree.ItemHeight = 27
$tree.BorderStyle = 'FixedSingle'
$tree.BackColor = [System.Drawing.Color]::White
$split.Panel1.Controls.Add($tree)

$detailTitle = New-Object System.Windows.Forms.Label
$detailTitle.Text = '项目详情'
$detailTitle.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 16, [System.Drawing.FontStyle]::Bold)
$detailTitle.AutoSize = $true
$detailTitle.Location = New-Object System.Drawing.Point(18, 15)
$split.Panel2.Controls.Add($detailTitle)

$riskBadge = New-Object System.Windows.Forms.Label
$riskBadge.Text = '请选择左侧项目'
$riskBadge.AutoSize = $true
$riskBadge.Padding = New-Object System.Windows.Forms.Padding(10, 5, 10, 5)
$riskBadge.Location = New-Object System.Drawing.Point(20, 57)
$riskBadge.BackColor = [System.Drawing.Color]::LightGray
$split.Panel2.Controls.Add($riskBadge)

$detailsBox = New-Object System.Windows.Forms.RichTextBox
$detailsBox.ReadOnly = $true
$detailsBox.BorderStyle = 'FixedSingle'
$detailsBox.BackColor = [System.Drawing.Color]::White
$detailsBox.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 10)
$detailsBox.Location = New-Object System.Drawing.Point(20, 102)
$detailsBox.Anchor = 'Top,Bottom,Left,Right'
$detailsBox.Size = New-Object System.Drawing.Size(800, 575)
$detailsBox.Text = "分析完成后，左侧会按 A/B/C 三种删除风险展示项目。`r`n`r`nA：系统或程序保护项，禁止勾选。`r`nB：可以删除，但会丢失缓存、更新进度、离线内容或个人文件。`r`nC：低风险、可重新生成的缓存。"
$split.Panel2.Controls.Add($detailsBox)

function Resize-DetailsBox {
    $newWidth = [Math]::Max(220, $split.Panel2.ClientSize.Width - 40)
    $newHeight = [Math]::Max(220, $split.Panel2.ClientSize.Height - 122)
    $detailsBox.Size = New-Object System.Drawing.Size($newWidth, $newHeight)
}

$split.Panel2.Add_SizeChanged({ Resize-DetailsBox })

function Set-Busy {
    param([bool]$Busy, [string]$Message)
    $analyzeButton.Enabled = -not $Busy
    $cleanButton.Enabled = (-not $Busy) -and ($null -ne $script:lastAudit)
    $driveCombo.Enabled = -not $Busy
    $profileCombo.Enabled = -not $Busy
    $deepCheck.Enabled = -not $Busy
    $form.UseWaitCursor = $Busy
    $statusLabel.Text = $Message
}

function Refresh-Profiles {
    $profileCombo.Items.Clear()
    if ($null -eq $driveCombo.SelectedItem) { return }
    $usersRoot = "$($driveCombo.SelectedItem):\Users"
    if (-not (Test-Path -LiteralPath $usersRoot -PathType Container)) { return }
    $excluded = @('All Users', 'Default', 'Default User', 'Public', 'CodexSandboxOffline')
    foreach ($directory in @(Get-ChildItem -LiteralPath $usersRoot -Force -Directory -ErrorAction SilentlyContinue)) {
        if ($excluded -contains $directory.Name) { continue }
        if (($directory.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { continue }
        [void]$profileCombo.Items.Add($directory.FullName)
    }
    $preferred = [Environment]::GetFolderPath('UserProfile')
    $preferredIndex = $profileCombo.Items.IndexOf($preferred)
    if ($preferredIndex -ge 0) { $profileCombo.SelectedIndex = $preferredIndex }
    elseif ($profileCombo.Items.Count -gt 0) { $profileCombo.SelectedIndex = 0 }
}

function Add-EmptyNode {
    param([System.Windows.Forms.TreeNode]$Parent, [string]$Text)
    $node = New-Object System.Windows.Forms.TreeNode($Text)
    $node.ForeColor = [System.Drawing.Color]::Gray
    $node.Tag = New-ItemTag -Class 'A' -Code '' -Kind 'Empty' -Function $Text -Consequence '' -SizeBytes 0 -Paths @() -CanDelete $false -Source $null
    [void]$Parent.Nodes.Add($node)
}

function Build-Tree {
    param([object]$Audit)

    $tree.BeginUpdate()
    try {
        $tree.Nodes.Clear()
        $aRoot = New-Object System.Windows.Forms.TreeNode('A 类 · 不可手动删除')
        $aRoot.ForeColor = [System.Drawing.Color]::FromArgb(196, 53, 53)
        $aRoot.NodeFont = New-Object System.Drawing.Font($tree.Font, [System.Drawing.FontStyle]::Bold)
        $aRoot.Tag = New-ItemTag -Class 'A' -Code 'A' -Kind 'Group' -Function '系统与程序保护项' -Consequence '必须通过系统设置、卸载器或官方工具管理。' -SizeBytes 0 -Paths @() -CanDelete $false -Source $null
        [void]$tree.Nodes.Add($aRoot)

        $aIndex = 1
        foreach ($item in @($Audit.MajorDirectories)) {
            $code = 'A{0:D2}' -f $aIndex
            $tag = New-ItemTag -Class 'A' -Code $code -Kind 'Protected' -Function 'Windows、程序或共享数据目录' -Consequence '手动删除可能导致系统、程序、更新、修复或卸载失败。' -SizeBytes ([int64]$item.SizeBytes) -Paths @($item.Path) -CanDelete $false -Source $item
            $node = New-Object System.Windows.Forms.TreeNode("$code  $(Split-Path $item.Path -Leaf)  [$(Format-Size $tag.SizeBytes)]")
            $node.Tag = $tag
            $node.ForeColor = $aRoot.ForeColor
            [void]$aRoot.Nodes.Add($node)
            $aIndex++
        }
        if ($aRoot.Nodes.Count -eq 0) { Add-EmptyNode -Parent $aRoot -Text '深度扫描后显示系统与程序目录' }

        $bRoot = New-Object System.Windows.Forms.TreeNode('B 类 · 可删除，但有明确后果')
        $bRoot.ForeColor = [System.Drawing.Color]::FromArgb(207, 126, 32)
        $bRoot.NodeFont = New-Object System.Drawing.Font($tree.Font, [System.Drawing.FontStyle]::Bold)
        $bRoot.Tag = New-ItemTag -Class 'B' -Code 'B' -Kind 'Group' -Function '需要用户判断的项目' -Consequence '默认不选；清理前必须阅读后果并二次确认。' -SizeBytes 0 -Paths @() -CanDelete $true -Source $null
        [void]$tree.Nodes.Add($bRoot)

        foreach ($item in @($Audit.ReviewCandidates)) {
            if ([int64]$item.SizeBytes -le 0) { continue }
            $paths = @($item.Paths | Where-Object { $_.Exists } | ForEach-Object { $_.Path })
            $functionText = Get-UiFunction -Code $item.Code -Fallback $item.Function
            $consequenceText = Get-UiConsequence -Code $item.Code -Fallback $item.Consequence
            $tag = New-ItemTag -Class 'B' -Code $item.Code -Kind 'ReviewCache' -Function $functionText -Consequence $consequenceText -SizeBytes ([int64]$item.SizeBytes) -Paths $paths -CanDelete $true -Source $item
            $node = New-Object System.Windows.Forms.TreeNode("$($item.Code)  $functionText  [$(Format-Size $tag.SizeBytes)]")
            $node.Tag = $tag
            $node.ForeColor = $bRoot.ForeColor
            [void]$bRoot.Nodes.Add($node)
        }

        $largeIndex = 101
        foreach ($file in @($Audit.LargeUserFiles)) {
            $code = 'B{0:D3}' -f $largeIndex
            $inAppData = $file.Path -match '\\AppData\\'
            $consequence = if ($inAppData) { '这是应用数据中的大文件；删除可能破坏本地项目、离线数据或应用状态。' } else { '这是个人大文件；删除后会失去该文件。界面会优先移入回收站。' }
            $tag = New-ItemTag -Class 'B' -Code $code -Kind 'LargeFile' -Function '个人或应用大文件（需人工确认）' -Consequence $consequence -SizeBytes ([int64]$file.SizeBytes) -Paths @($file.Path) -CanDelete $true -Source $file
            $node = New-Object System.Windows.Forms.TreeNode("$code  $(Split-Path $file.Path -Leaf)  [$(Format-Size $tag.SizeBytes)]")
            $node.Tag = $tag
            $node.ForeColor = $bRoot.ForeColor
            [void]$bRoot.Nodes.Add($node)
            $largeIndex++
        }
        if ($bRoot.Nodes.Count -eq 0) { Add-EmptyNode -Parent $bRoot -Text '未发现需要人工复核的大项目' }

        $cRoot = New-Object System.Windows.Forms.TreeNode('C 类 · 低风险、可再生成缓存')
        $cRoot.ForeColor = [System.Drawing.Color]::FromArgb(41, 139, 87)
        $cRoot.NodeFont = New-Object System.Drawing.Font($tree.Font, [System.Drawing.FontStyle]::Bold)
        $cRoot.Tag = New-ItemTag -Class 'C' -Code 'C' -Kind 'Group' -Function '低风险缓存' -Consequence '应用可能重新生成或重新下载；仍由用户自行勾选。' -SizeBytes 0 -Paths @() -CanDelete $true -Source $null
        [void]$tree.Nodes.Add($cRoot)

        foreach ($item in @($Audit.KnownCleanupCandidates)) {
            if ([int64]$item.SizeBytes -le 0) { continue }
            $paths = @($item.Paths | Where-Object { $_.Exists } | ForEach-Object { $_.Path })
            $functionText = Get-UiFunction -Code $item.Code -Fallback $item.Function
            $consequenceText = Get-UiConsequence -Code $item.Code -Fallback $item.Consequence
            $tag = New-ItemTag -Class 'C' -Code $item.Code -Kind 'LowRiskCache' -Function $functionText -Consequence $consequenceText -SizeBytes ([int64]$item.SizeBytes) -Paths $paths -CanDelete $true -Source $item
            $node = New-Object System.Windows.Forms.TreeNode("$($item.Code)  $functionText  [$(Format-Size $tag.SizeBytes)]")
            $node.Tag = $tag
            $node.ForeColor = $cRoot.ForeColor
            [void]$cRoot.Nodes.Add($node)
        }
        if ($cRoot.Nodes.Count -eq 0) { Add-EmptyNode -Parent $cRoot -Text '未发现已知低风险缓存' }

        $aRoot.Expand()
        $bRoot.Expand()
        $cRoot.Expand()
        $spaceLabel.Text = "磁盘 $($Audit.Drive.Root)  总计 $($Audit.Drive.TotalGB) GB ｜ 已用 $($Audit.Drive.UsedGB) GB ｜ 可用 $($Audit.Drive.FreeGB) GB"
    }
    finally { $tree.EndUpdate() }
}

function Show-NodeDetails {
    param([System.Windows.Forms.TreeNode]$Node)
    if ($null -eq $Node -or $null -eq $Node.Tag) { return }
    $tag = $Node.Tag
    $detailTitle.Text = if ($tag.Code) { "$($tag.Code) · $($tag.Function)" } else { $tag.Function }
    switch ($tag.Class) {
        'A' { $riskBadge.Text = 'A 类：不可手动删除'; $riskBadge.BackColor = [System.Drawing.Color]::MistyRose; $riskBadge.ForeColor = [System.Drawing.Color]::DarkRed }
        'B' { $riskBadge.Text = 'B 类：可删但有后果'; $riskBadge.BackColor = [System.Drawing.Color]::FromArgb(255, 235, 202); $riskBadge.ForeColor = [System.Drawing.Color]::FromArgb(151, 83, 0) }
        'C' { $riskBadge.Text = 'C 类：低风险缓存'; $riskBadge.BackColor = [System.Drawing.Color]::FromArgb(218, 244, 229); $riskBadge.ForeColor = [System.Drawing.Color]::FromArgb(25, 105, 62) }
    }
    $pathText = if (@($tag.Paths).Count -gt 0) { (@($tag.Paths) -join "`r`n") } else { '无单独路径或尚未完成深度扫描' }
    $deletable = if ($tag.CanDelete) { '可以勾选；执行前还会再次确认。' } else { '界面禁止勾选删除。' }
    $detailsBox.Text = "风险等级：$($tag.Class)`r`n大小：$(Format-Size $tag.SizeBytes)`r`n`r`n功能：`r`n$($tag.Function)`r`n`r`n删除后果：`r`n$($tag.Consequence)`r`n`r`n路径：`r`n$pathText`r`n`r`n操作：$deletable"
}

function Get-CheckedLeaves {
    param([System.Windows.Forms.TreeNodeCollection]$Nodes)
    $found = @()
    foreach ($node in $Nodes) {
        if ($node.Nodes.Count -gt 0) { $found += Get-CheckedLeaves -Nodes $node.Nodes }
        elseif ($node.Checked -and $null -ne $node.Tag -and $node.Tag.CanDelete) { $found += $node.Tag }
    }
    return $found
}

function Start-ChildTask {
    param([string]$Action, [string[]]$Arguments, [string]$Message)
    if ($null -ne $script:runningProcess) { return }
    $outputPath = Join-Path ([System.IO.Path]::GetTempPath()) ("windows-disk-audit-{0}.json" -f [guid]::NewGuid().ToString('N'))
    $allArguments = @('-NoProfile', '-ExecutionPolicy', 'Bypass') + $Arguments + @('-OutputPath', $outputPath)
    $argumentText = ($allArguments | ForEach-Object { Quote-Argument $_ }) -join ' '
    $startInfo = New-Object System.Diagnostics.ProcessStartInfo
    $startInfo.FileName = Join-Path $PSHOME 'powershell.exe'
    $startInfo.Arguments = $argumentText
    $startInfo.UseShellExecute = $false
    $startInfo.CreateNoWindow = $true
    $startInfo.RedirectStandardError = $true
    $process = New-Object System.Diagnostics.Process
    $process.StartInfo = $startInfo
    if (-not $process.Start()) { throw '无法启动后台 PowerShell 任务。' }
    $script:runningProcess = $process
    $script:pendingAction = $Action
    $script:pendingOutput = $outputPath
    Set-Busy -Busy $true -Message $Message
    $pollTimer.Start()
}

function Confirm-And-ExecuteSelection {
    param([object]$Preview)
    $selection = $script:pendingSelection
    $cacheBytes = [int64](($Preview.Results | Measure-Object BeforeBytes -Sum).Sum)
    $fileBytes = [int64](($selection.LargeFiles | Measure-Object SizeBytes -Sum).Sum)
    $lines = @($selection.Items | ForEach-Object { "$($_.Code)  $($_.Function)  $(Format-Size $_.SizeBytes)" })
    $warning = if ($selection.HasReviewRisk) { "`r`n包含 B 类项目：删除会产生右侧说明中的后果。" } else { '' }
    $message = "即将清理以下已勾选项目：`r`n`r`n$($lines -join "`r`n")`r`n`r`n预计总量：$(Format-Size ($cacheBytes + $fileBytes))$warning`r`n`r`n缓存内容会永久删除；个人大文件优先移入回收站。是否继续？"
    $answer = [System.Windows.Forms.MessageBox]::Show($form, $message, '最终确认', [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Warning)
    if ($answer -ne [System.Windows.Forms.DialogResult]::Yes) {
        $statusLabel.Text = '已取消，未删除任何内容。'
        return
    }
    if ($selection.Codes.Count -gt 0) {
        $args = @('-File', $cleanupScript, '-ProfilePath', [string]$profileCombo.SelectedItem, '-Codes', ($selection.Codes -join ','), '-Execute')
        if ($selection.HasFixedReviewRisk) { $args += '-AllowReviewRisk' }
        Start-ChildTask -Action 'cleanup' -Arguments $args -Message '正在清理已确认的缓存；锁定文件将跳过……'
    }
    else {
        Complete-LargeFileCleanup
    }
}

function Complete-LargeFileCleanup {
    $selection = $script:pendingSelection
    $recycled = [int64]0
    $errors = [System.Collections.Generic.List[string]]::new()
    $profileRoot = [System.IO.Path]::GetFullPath([string]$profileCombo.SelectedItem).TrimEnd('\')
    foreach ($tag in @($selection.LargeFiles)) {
        $path = [System.IO.Path]::GetFullPath([string]$tag.Paths[0])
        if (-not $path.StartsWith($profileRoot + '\', [System.StringComparison]::OrdinalIgnoreCase)) {
            $errors.Add("路径越出所选用户目录，已跳过：$path")
            continue
        }
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { continue }
        $item = Get-Item -LiteralPath $path -Force
        if (($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0 -or [int64]$item.Length -ne [int64]$tag.SizeBytes) {
            $errors.Add("文件已变化或为链接，已跳过：$path")
            continue
        }
        try {
            [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile(
                $path,
                [Microsoft.VisualBasic.FileIO.UIOption]::OnlyErrorDialogs,
                [Microsoft.VisualBasic.FileIO.RecycleOption]::SendToRecycleBin,
                [Microsoft.VisualBasic.FileIO.UICancelOption]::ThrowException
            )
            $recycled += [int64]$tag.SizeBytes
        }
        catch { $errors.Add($_.Exception.Message) }
    }
    $summary = "个人大文件移入回收站：$(Format-Size $recycled)"
    if ($errors.Count -gt 0) { $summary += "；跳过/失败 $($errors.Count) 项。" }
    [System.Windows.Forms.MessageBox]::Show($form, $summary, '清理完成', [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
    $script:pendingSelection = $null
    Start-Audit
}

function Start-Audit {
    if ($null -eq $driveCombo.SelectedItem -or $null -eq $profileCombo.SelectedItem) {
        [System.Windows.Forms.MessageBox]::Show($form, '请选择磁盘和真实用户目录。', '无法分析', 'OK', 'Warning') | Out-Null
        return
    }
    $args = @('-File', $auditScript, '-Drive', [string]$driveCombo.SelectedItem, '-ProfilePath', [string]$profileCombo.SelectedItem)
    if ($deepCheck.Checked) { $args += '-Deep' }
    Start-ChildTask -Action 'audit' -Arguments $args -Message '正在只读分析磁盘，深度扫描可能需要数分钟……'
}

$pollTimer = New-Object System.Windows.Forms.Timer
$pollTimer.Interval = 350
$pollTimer.Add_Tick({
    if ($null -eq $script:runningProcess -or -not $script:runningProcess.HasExited) { return }
    $pollTimer.Stop()
    $process = $script:runningProcess
    $action = $script:pendingAction
    $outputPath = $script:pendingOutput
    $errorText = $process.StandardError.ReadToEnd()
    $exitCode = $process.ExitCode
    $script:runningProcess = $null
    $script:pendingAction = $null
    $script:pendingOutput = $null
    Set-Busy -Busy $false -Message '正在处理结果……'
    try {
        if ($exitCode -ne 0) { throw "后台任务失败：$errorText" }
        if (-not (Test-Path -LiteralPath $outputPath -PathType Leaf)) { throw '后台任务没有生成结果文件。' }
        $data = Get-Content -LiteralPath $outputPath -Raw -Encoding UTF8 | ConvertFrom-Json
        switch ($action) {
            'audit' {
                $script:lastAudit = $data
                Build-Tree -Audit $data
                $cleanButton.Enabled = $true
                $statusLabel.Text = '只读分析完成。勾选 B/C 项目；A 类项目无法勾选。'
            }
            'preview' { Confirm-And-ExecuteSelection -Preview $data }
            'cleanup' {
                $freed = [int64](($data.Results | Measure-Object FreedBytes -Sum).Sum)
                $errors = @($data.Results | ForEach-Object { @($_.Errors) } | Where-Object { $_ }).Count
                if (@($script:pendingSelection.LargeFiles).Count -gt 0) {
                    Complete-LargeFileCleanup
                }
                else {
                    [System.Windows.Forms.MessageBox]::Show($form, "缓存清理完成，释放 $(Format-Size $freed)。跳过/失败信息 $errors 条。", '清理完成', 'OK', 'Information') | Out-Null
                    $script:pendingSelection = $null
                    Start-Audit
                }
            }
        }
    }
    catch {
        $statusLabel.Text = '操作失败，未继续扩大清理范围。'
        [System.Windows.Forms.MessageBox]::Show($form, $_.Exception.Message, '错误', 'OK', 'Error') | Out-Null
    }
    finally {
        if (Test-Path -LiteralPath $outputPath) { Remove-Item -LiteralPath $outputPath -Force -ErrorAction SilentlyContinue }
    }
})

$tree.Add_BeforeCheck({
    if ($script:checkingTree) { return }
    if ($null -ne $_.Node.Tag -and $_.Node.Tag.Class -eq 'A') { $_.Cancel = $true }
})

$tree.Add_AfterCheck({
    if ($script:checkingTree) { return }
    if ($_.Node.Nodes.Count -eq 0) { return }
    $script:checkingTree = $true
    try {
        foreach ($child in $_.Node.Nodes) {
            if ($null -ne $child.Tag -and $child.Tag.Class -ne 'A' -and $child.Tag.CanDelete) {
                $child.Checked = $_.Node.Checked
            }
        }
    }
    finally { $script:checkingTree = $false }
})

$tree.Add_AfterSelect({ Show-NodeDetails -Node $_.Node })
$driveCombo.Add_SelectedIndexChanged({ Refresh-Profiles })
$analyzeButton.Add_Click({ Start-Audit })

$cleanButton.Add_Click({
    $items = @(Get-CheckedLeaves -Nodes $tree.Nodes)
    if ($items.Count -eq 0) {
        [System.Windows.Forms.MessageBox]::Show($form, '请先勾选一个或多个 B/C 类项目。', '没有选择', 'OK', 'Information') | Out-Null
        return
    }
    $codes = @($items | Where-Object { $_.Kind -in @('ReviewCache', 'LowRiskCache') } | ForEach-Object { $_.Code } | Sort-Object -Unique)
    $largeFiles = @($items | Where-Object { $_.Kind -eq 'LargeFile' })
    $hasReview = @($items | Where-Object { $_.Class -eq 'B' }).Count -gt 0
    $hasFixedReview = @($items | Where-Object { $_.Kind -eq 'ReviewCache' }).Count -gt 0
    $script:pendingSelection = [pscustomobject]@{
        Items = $items; Codes = $codes; LargeFiles = $largeFiles
        HasReviewRisk = $hasReview; HasFixedReviewRisk = $hasFixedReview
    }
    if ($codes.Count -gt 0) {
        $args = @('-File', $cleanupScript, '-ProfilePath', [string]$profileCombo.SelectedItem, '-Codes', ($codes -join ','))
        if ($hasFixedReview) { $args += '-AllowReviewRisk' }
        Start-ChildTask -Action 'preview' -Arguments $args -Message '正在预演并重新核对所选路径……'
    }
    else {
        $fakePreview = [pscustomobject]@{ Results = @() }
        Confirm-And-ExecuteSelection -Preview $fakePreview
    }
})

foreach ($letter in Get-ReadyDriveLetters) { [void]$driveCombo.Items.Add($letter) }
$systemLetter = [System.IO.Path]::GetPathRoot($env:SystemRoot).Substring(0, 1).ToUpperInvariant()
$systemIndex = $driveCombo.Items.IndexOf($systemLetter)
if ($systemIndex -ge 0) { $driveCombo.SelectedIndex = $systemIndex }
elseif ($driveCombo.Items.Count -gt 0) { $driveCombo.SelectedIndex = 0 }

$form.Add_FormClosing({
    if ($null -ne $script:runningProcess -and -not $script:runningProcess.HasExited) {
        $answer = [System.Windows.Forms.MessageBox]::Show($form, '后台扫描仍在运行。关闭界面将停止显示结果，是否继续关闭？', '确认关闭', 'YesNo', 'Warning')
        if ($answer -ne [System.Windows.Forms.DialogResult]::Yes) { $_.Cancel = $true }
    }
})

$form.Add_Shown({
    # SplitContainer is very narrow while it is being constructed. Apply the
    # real minimum widths only after WinForms has completed the first layout.
    $leftMinimum = 480
    $rightMinimum = 420
    $maximumLeft = $split.ClientSize.Width - $rightMinimum - $split.SplitterWidth
    $desiredLeft = [Math]::Min(620, $maximumLeft)
    $desiredLeft = [Math]::Max($leftMinimum, $desiredLeft)
    $split.SplitterDistance = $desiredLeft
    $split.Panel1MinSize = $leftMinimum
    $split.Panel2MinSize = $rightMinimum
    Resize-DetailsBox
})

[void]$form.ShowDialog()
