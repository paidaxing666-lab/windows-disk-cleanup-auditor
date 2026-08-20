# Windows Disk Cleanup Auditor

一个面向 Codex 的 Windows 磁盘空间分析与安全清理 Skill，并附带可独立运行的 WinForms 图形界面。

它会先只读扫描磁盘，再按照删除风险把项目分为 A、B、C 三类。只有用户明确勾选或批准的项目才会进入清理流程。

## 界面预览

![Windows Disk Cleanup Auditor 图形界面](assets/ui-preview.png)

## 功能特点

- 只读分析 Windows 磁盘占用、主要目录和大文件。
- 使用 A／B／C 风险等级解释每个项目的用途与删除后果。
- A 类保护项禁止勾选。
- B 类项目默认不选，删除前显示风险并二次确认。
- C 类仅包含已知、可重新生成的低风险缓存。
- 固定缓存采用“预演 → 核对路径 → 用户确认 → 执行”的流程。
- 个人大文件优先移入回收站，不直接永久删除。
- 跳过锁定文件、拒绝访问文件、符号链接、目录联接和越界路径。
- 提供可双击运行的 Windows 图形界面。

## 风险等级

| 等级 | 含义 | 是否允许勾选 |
|---|---|---|
| A | Windows、程序安装目录、修复数据等保护项 | 否 |
| B | 可以删除，但可能失去离线内容、更新进度、缓存或个人文件 | 是，需警告和确认 |
| C | 已知、低风险、可重新生成的缓存 | 是，仍由用户决定 |

## 安装到 Codex

### 方法一：让 Skill Installer 从 GitHub 安装

在 Codex 中输入：

```text
$skill-installer 请从这个 GitHub 仓库的根目录安装 Skill，并将它命名为 windows-disk-cleanup-auditor：https://github.com/paidaxing666-lab/windows-disk-cleanup-auditor
```

本仓库的根目录就是 Skill 目录，因此安装提示中需要明确“仓库根目录”和安装名称。

安装后可以这样调用：

```text
$windows-disk-cleanup-auditor 分析我的 C 盘，先分类并说明后果，不要直接删除。
```

### 方法二：手动安装

将本仓库克隆或解压到：

```text
%USERPROFILE%\.agents\skills\windows-disk-cleanup-auditor
```

确认最终结构中存在：

```text
%USERPROFILE%\.agents\skills\windows-disk-cleanup-auditor\SKILL.md
```

Codex 通常会自动发现新 Skill；如果没有出现，请重新启动 Codex。

### 方法三：仅在某个代码仓库中使用

把整个 Skill 文件夹放到目标仓库的：

```text
.agents\skills\windows-disk-cleanup-auditor
```

## 使用图形界面

Windows 用户可以直接双击：

```text
run-cleanup-ui.cmd
```

操作顺序：

1. 选择磁盘和真实用户目录。
2. 点击“分析磁盘”；此阶段只读，不删除文件。
3. 在左侧查看 A／B／C 分类。
4. 点击项目，在右侧阅读用途、路径、大小和删除后果。
5. 只勾选你要处理的 B／C 项目。
6. 点击“清理勾选项目”，检查最终确认窗口后再决定是否执行。

## 项目结构

```text
windows-disk-cleanup-auditor/
├─ SKILL.md
├─ README.md
├─ run-cleanup-ui.cmd
├─ assets/
│  └─ ui-preview.png
├─ agents/
│  └─ openai.yaml
├─ references/
│  └─ classification-rules.md
└─ scripts/
   ├─ audit-drive.ps1
   ├─ invoke-approved-cleanup.ps1
   └─ launch-cleanup-ui.ps1
```

## 安全设计

- 未获得精确项目 ID 或界面勾选确认时，不执行删除。
- 不删除磁盘根目录、用户目录根、整个 `AppData`、Windows 组件目录或未知应用目录。
- 删除前重新测量并解析目标路径，防止路径变化或越出批准范围。
- 不夺取文件所有权、不修改 ACL、不关闭安全软件，也不强制删除锁定文件。
- 实际可释放空间可能小于扫描值，因为文件可能被占用、压缩、稀疏存储或在扫描后发生变化。

## 系统要求

- Windows 10 或 Windows 11。
- Windows PowerShell 5.1 或兼容环境。
- 深度扫描耗时取决于磁盘容量、文件数量和访问权限。

## 免责声明

磁盘清理具有数据丢失风险。请在执行前阅读每个项目的路径和后果，并为重要文件保留备份。本项目提供安全限制和预演机制，但不能替代用户对个人文件价值的判断。

## 贡献

欢迎提交 Issue 或 Pull Request。新增清理路径时，请同时说明：

- 路径为何属于缓存或临时数据；
- 删除后的具体后果；
- 应归入 A、B、C 中的哪一级；
- 如何验证路径不会包含用户项目、账号数据或应用数据库。
