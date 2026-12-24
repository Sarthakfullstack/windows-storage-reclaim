---
name: windows-storage-reclaim
description: >-
  Scans Windows NTFS drives (read-only) to map disk usage, identify reclaimable
  caches, duplicates, and leftovers, produce tiered audit and reclamation plans,
  and safely execute user-approved cleanups with byte-level verification and
  before/after checks. Use when the user asks to scan their PC or drive for
  storage, find what is filling their disk, free up space, or reclaim storage
  on Windows.
---

# Windows Storage Audit & Reclamation

Run a read-only audit first, produce a tiered reclamation plan for approval, and
execute only user-approved items with strict safety checks and before/after
verification.

## Safety Rules

- **Never delete before approval:** Always scan read-only and write an audit
  report plus a tiered plan (`RequestFeedback: true`) before modifying files.
- **Ask for and strictly honor exclusions:** Never touch logged-in browser
  profiles, cookies, site storage, or caches, nor any user-excluded apps,
  personal backups, or active project files. Snapshot excluded folders'
  `LastWriteTime` before and after cleanup to verify they were untouched.
- **Inspect parent folders of caches:** Before clearing any application cache
  root, list its direct children so project files and auto-save folders stored
  alongside caches are preserved.
- **Verify archives byte-for-byte before deleting:** For any archive marked
  "already extracted", open it and verify every file entry exists with matching
  byte length in the extracted folder (and check one folder up if files were
  moved out). Abort deletion on any missing or mismatched entry.
- **Never bypass UAC/elevation or manually delete protected Windows dirs:**
  Never manually delete Windows upgrade staging folders, `WinSxS`, `Installer`,
  or WinRE agent folders. Use official Windows tools (`cleanmgr`, Settings →
  Storage, `Dism`, or official app uninstallers).
- **Confirm ambiguous app/VM uninstalls:** Check running processes, instance
  `LastWriteTime`, and all uninstallers (both main app and companion launcher
  executables) before asking whether to compact, uninstall, or skip.

## Workflow

### 1. Identify Target Drive(s)
Run `Get-PhysicalDisk` joined with `Get-Partition` and `Get-Volume` to confirm
drive letters, bus types (internal `NVMe`/`SATA` vs. external `USB`), labels,
and free/used space. Exclude small `System Reserved` partitions and external
drives unless explicitly requested. On the OS drive, also check `powercfg /a`
(hibernation), paging/swap files, and `vssadmin list shadowstorage` (explicitly
note if elevation is required).

### 2. Run Read-Only Fast Scan
Run [scan_drive.ps1](./scripts/scan_drive.ps1) with `-DriveRoot`, `-MinDirMB`,
`-TopFiles`, and `-OutDir` (save CSV outputs to scratch):

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File "<skill_dir>\scripts\scan_drive.ps1" -DriveRoot "C:\" -MinDirMB 200 -TopFiles 80 -OutDir "<scratch>"
```

The script compiles a single-pass C# `System.IO` scanner that skips
`ReparsePoint` junctions/symlinks (avoiding loops and double-counting) and
writes:
- `<letter>_dirs.csv`, `<letter>_largest_files.csv`,
  `<letter>_extensions.csv`, and `<letter>_inaccessible.txt`.
- Reconcile `ScannedTotal` against `Get-Volume` `UsedGB` and explicitly report
  any unmeasured/protected gap.

### 3. Produce Audit Report & Tiered Plan
Write two artifacts:
1. `<letter>_drive_storage_report.md`: top-level summary, biggest findings,
   folder drill-down, largest individual files, extension totals, cross-drive
   duplicates, and unmeasurable/protected paths.
2. `<letter>_drive_reclamation_plan.md` (`RequestFeedback: true`):
   - **Protected / Do Not Touch** section at the top.
   - **Tier 1 (Zero-risk rebuildable caches):** build outputs where project
     manifests exist (e.g., `cargo clean`), stale temporary extraction folders
     older than 7 days, cached app updater folders, language package caches,
     and creative-app disk/media caches (including stale caches from previous
     PC hostnames).
   - **Tier 2 (Admin/UI Windows cleanup):** Check `CBS RebootPending` and
     `WU RebootRequired` registry keys first. Guide the user through `cleanmgr`
     → **Clean up system files** for upgrade staging and update downloads (plus
     optional `Dism /Online /Cleanup-Image /StartComponentCleanup`).
   - **Tier 3 (Verified duplicates & safe app caches — confirm first):**
     abandoned download chunks, streaming server caches (preserving settings),
     verified already-extracted archives, old standalone installers, remaining
     unlocked temp files, optional secondary dev caches, partial downloads, and
     verified cross-drive duplicates.
   - **Tier 4 (Optional personal media & large apps):** emulators/VMs,
     recordings, media libraries, installed games, redundant launchers, and GPU
     shader caches.

### 4. Execute Approved Tiers Safely (PowerShell 5.1 Rules)
- Always use `-LiteralPath` (handles brackets, emojis, and unicode characters).
- Use `$(if (...) { ... } else { ... })` subexpression syntax rather than bare
  `(if ...)` inside expressions.
- Never use `&&` or `||`; chain with `;`.
- For native CLIs that emit status text on stderr, verify actual disk state
  instead of relying solely on process exit codes under `2>&1`.

### 5. Verify & Re-Check
- After each tier, compare `Get-Volume` `FreeGB` / `UsedGB` against baseline
  and re-check excluded folders' `LastWriteTime`.
- When reclaiming Windows Update or upgrade staging files, note honestly when
  physical space freed is smaller than logical folder size due to NTFS
  hardlinks or compression.
- After the user runs `cleanmgr`, re-check **both** upgrade staging folders and
  `Windows\SoftwareDistribution\Download`. If `SoftwareDistribution\Download`
  remains populated, provide the Admin PowerShell fallback:
  ```powershell
  Stop-Service wuauserv, bits -Force
  Remove-Item "C:\Windows\SoftwareDistribution\Download\*" -Recurse -Force
  Start-Service bits, wuauserv
  ```
