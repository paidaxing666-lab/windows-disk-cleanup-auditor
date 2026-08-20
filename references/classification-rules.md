# Classification and deletion rules

## Classification

### A — protected or app-managed

Do not manually delete these items. Explain the supported alternative.

- Windows roots and internals: `Windows`, `WinSxS`, `System32`, `Installer`, `DriverStore`, `Recovery`, `System Volume Information`, boot files, registry hives, page files, swap files, and hibernation files.
- Application roots: `Program Files`, `Program Files (x86)`, WindowsApps, game installation roots, drivers, runtimes, and services. Recommend uninstalling through Settings or the application's manager.
- Repair data: `ProgramData\Package Cache` and installer caches needed for repair, update, or uninstall.
- Whole-profile or whole-state roots: a user profile, `AppData`, browser profiles, messaging data, game saves, IDE state, and application databases.

### B — review required

Deletion may be reasonable, but can remove user value or cause a meaningful redownload, rebuild, repair, or loss of progress.

- Personal archives, installers, downloads, videos, disk images, backups, project assets, and files over the large-file threshold.
- Offline music/video, editing proxies, local web-app databases, Clipchamp/creative-app IndexedDB blobs, game patches, shader precaches tied to a specific game, and unknown preloaded assets.
- Recently modified installer/update caches or temporary folders. Recent activity is evidence of possible use, not proof of safety.
- Installed SDKs, board packages, toolchains, model weights, Gradle/Maven/npm caches needed for offline work, and Codex runtimes.
- Any unfamiliar folder. Age alone never makes an unknown folder safe.

For each `B` item, state exactly what the user loses and whether the app can redownload or rebuild it. Prefer uninstallers or in-app cache controls when available.

The scanner recognizes these fixed review-required caches:

| ID | Item | Expected consequence |
|---|---|---|
| B01 | NetEase CloudMusic `Cache` | Cached/offline songs are removed and must be downloaded again. |
| B02 | NVIDIA App `ota-artifacts` | Driver/update payloads are removed and may be downloaded again. |
| B03 | Ubisoft launcher `patch` | Downloaded patch progress is lost and the launcher may redownload it. |
| B04 | Wooduan `Preload` | The owning app may redownload assets or need repair. |
| B05 | User `Temp` | Active installers or apps can lose temporary working files; locked files remain. |
| B06 | Codex runtime cache | Codex may redownload runtimes; do not clean while Codex is using them. |

### C — low-risk, regenerable cache

Use `C` only when the path semantics are known and the contents are logs, downloads, temporary updater payloads, or regenerable caches—not user projects or application state.

The bundled cleaner recognizes:

| ID | Cache | Function | Expected consequence |
|---|---|---|---|
| C01 | NVIDIA `DXCache` | GPU shader cache | Games may stutter briefly while shaders rebuild. |
| C02 | JianyingPro `User Data\Cache` | Preview and benchmark cache | Previews rebuild; do not touch drafts or resources. |
| C03 | pip cache | Downloaded Python packages | Future installs download packages again. |
| C04 | Arduino15 `staging` | Downloaded board-package archives | Installed toolchains remain; future installs redownload. |
| C05 | `SquirrelTemp` | Stale Electron/Squirrel updater files | Usually no visible effect. |
| C06 | Tencent `Logs` | Diagnostic logs | Old troubleshooting history is lost. |
| C07 | NetEase CloudMusic `update` | Old updater payloads | A future update may redownload. |
| C08 | D3D, WER, Windows Temp, and Windows Update download caches | Regenerable system diagnostics and temporary data | Locked/protected files remain; updates or caches may rebuild. |

Do not automatically add a new path to `C`. Classify an unrecognized cache as `B` until its role and consequence are established from local evidence or authoritative documentation.

## Audit report requirements

Report sizes as measured estimates and disclose partial access. Include:

1. Disk capacity, used space, free space, and the scan timestamp.
2. The largest major directories and user-profile directories.
3. Large user files without opening or exposing their contents.
4. An `A`, `B`, and `C` table. Every proposed deletion row needs an ID, exact path, size, function, and consequence.
5. Separate totals for low-risk caches and review-required items. Do not imply every byte is recoverable; locked files and sparse/compressed files can change results.
6. A request for exact IDs in a new user message.

## Approval and execution

- Approval must identify exact IDs after the report. Ambiguous approval requires clarification.
- Remeasure before deletion. If size or modification time changed materially, explain and ask again.
- Delete cache contents, not parent application folders.
- Resolve every path to an absolute canonical path. Reject a drive root, profile root, Windows root, `AppData` root, `ProgramData` root, or any target outside the approved root.
- Skip directory junctions, symbolic links, mount points, and other reparse points.
- Use one shell end-to-end and literal-path operations. Never construct destructive cross-shell pipelines.
- Skip locked and access-denied files. Do not take ownership or weaken ACLs merely to reclaim cache space.
- For personal files, prefer Recycle Bin or a backup when practical. Warn when a large file cannot fit in Recycle Bin and would be permanently removed.
- After deletion, verify the approved targets and unrelated high-value files when disk-space change is unexpectedly large.

## Stop conditions

Stop deletion immediately when:

- an unapproved path changes or disappears;
- measured free-space change is inconsistent with the approved total;
- path resolution escapes the approved root;
- a root or child is a reparse point;
- the user interrupts, changes scope, or withdraws approval.

Report the discrepancy and switch back to read-only investigation.
