<div align="center">
  <h1>windows-storage-reclaim</h1>
  <p><strong>Safe, read-only Windows storage auditing and tiered disk reclamation for AI agents.</strong></p>
  <p>
    An Antigravity skill and standalone PowerShell 5.1 scanner that maps Windows NTFS drives
    in a single pass, flags rebuildable caches and verified duplicates, produces an approval-gated
    reclamation plan, and executes cleanups with before/after verification.
  </p>

  <p>
    <img src="https://img.shields.io/badge/platform-Windows-151515?style=flat" alt="Platform Windows" />
    <img src="https://img.shields.io/badge/shell-PowerShell%205.1%2B-151515?style=flat" alt="PowerShell 5.1+" />
    <img src="https://img.shields.io/badge/type-Antigravity%20Skill-151515?style=flat" alt="Antigravity Skill" />
    <img src="https://img.shields.io/badge/default%20mode-read--only-151515?style=flat" alt="Read-Only Default" />
    <a href="./LICENSE">
      <img src="https://img.shields.io/badge/license-MIT-151515?style=flat" alt="MIT License" />
    </a>
    <a href="https://buymeachai.ezee.li/Sarthakbroke">
      <img src="https://img.shields.io/badge/Buy%20Me%20a%20Chai-support-151515?style=flat" alt="Buy Me a Chai" />
    </a>
  </p>

  <p>
    <a href="#key-features">Key Features</a> ·
    <a href="#safety--guardrails">Safety &amp; Guardrails</a> ·
    <a href="#tiered-reclamation-workflow">Workflow</a> ·
    <a href="#installation">Installation</a> ·
    <a href="#example-prompts">Example Prompts</a> ·
    <a href="#standalone-scanner-usage">Standalone Scanner</a> ·
    <a href="#repository-structure">Structure</a> ·
    <a href="#limitations">Limitations</a>
  </p>
</div>

---

## Key Features

- **Drive-Aware Discovery:** Joins `Get-PhysicalDisk`, `Get-Partition`, and `Get-Volume` to separate internal drives (`NVMe` / `SATA`) from `System Reserved` partitions and external `USB` drives before scanning.
- **Fast Single-Pass NTFS Scanner:** Uses an embedded C# `System.IO` scanner (`scripts/scan_drive.ps1`) that skips `ReparsePoint` junctions and symlinks to prevent traversal loops and double-counting.
- **Complete Disk Accounting:** Exports full folder rollups, largest individual files, file-extension totals, and inaccessible paths as CSV/TXT files, then reconciles `ScannedTotal` against `Get-Volume` reported usage.
- **OS-Level Overhead Checks:** Inspects hibernation status (`powercfg /a`), paging/swap files, pending reboot flags (`CBS RebootPending`, `WU RebootRequired`), and notes when `vssadmin list shadowstorage` requires elevation.
- **Approval-Gated Tiered Plans:** Separates findings into four risk tiers—never deleting files before generating a report and receiving explicit user approval.
- **Byte-Level Duplicate & Archive Verification:** Verifies extracted archives entry-by-entry (filename and byte size) across both the extracted folder and its parent directory before approving archive removal.
- **Before/After Verification:** Snapshots `Get-Volume` free/used space and excluded folders' `LastWriteTime` timestamps before and after each cleanup tier.
- **PowerShell 5.1 Safe:** Enforces `-LiteralPath` (safe for brackets, emojis, and Unicode filenames), `$(if ...)` subexpressions, and result-based verification for native CLIs that write status messages to `stderr`.

---

## Safety & Guardrails

| Guardrail | Behavior |
| :--- | :--- |
| **Read-Only First** | Always completes a non-destructive audit and writes a report plus reclamation plan before touching any file. |
| **Exclusion Protection** | Strictly preserves logged-in browser profiles/caches, user-excluded apps, personal backups, and active projects—verified with `LastWriteTime` snapshots. |
| **Cache-Parent Inspection** | Lists direct children inside cache root directories so project files and auto-save folders stored beside caches are never deleted. |
| **Archive Verification** | Opens archives before deletion and checks every file entry's existence and byte length; aborts on any missing or mismatched entry. |
| **No UAC Bypass / No Manual OS Edits** | Never manually deletes upgrade staging folders, `WinSxS`, `Installer`, or WinRE agent folders; directs users to `cleanmgr`, Settings → Storage, `Dism`, or official uninstallers. |
| **Ambiguous Uninstall Prompts** | Checks running processes, instance timestamps, and companion uninstallers before asking whether to compact, uninstall, or skip. |

---

## Tiered Reclamation Workflow

Every scan produces two structured artifacts before any cleanup runs:

1. **`<drive>_drive_storage_report.md`** — Full breakdown of top-level usage, folder drill-downs, largest individual files, file-type distribution, cross-drive duplicates, and unmeasurable/protected paths.
2. **`<drive>_drive_reclamation_plan.md`** — Actionable cleanup plan organized into four tiers:

| Tier | Scope | Execution Model |
| :--- | :--- | :--- |
| **Tier 1** | Zero-risk rebuildable caches (project build artifacts, stale temp extractions > 7 days old, cached app updaters, package caches, creative-app disk/media caches including stale hostnames) | Automated after approval |
| **Tier 2** | Windows upgrade staging and update download caches (after checking pending reboot flags) | User-run via `cleanmgr` / Admin PowerShell |
| **Tier 3** | Abandoned download chunks, streaming caches (preserving settings), verified extracted archives, old standalone installers, remaining unlocked temp files, optional dev caches, partial downloads, cross-drive duplicates | Selective, user-confirmed |
| **Tier 4** | Personal media libraries, recordings, installed games, emulators/VMs, redundant launchers, and GPU shader caches | Optional manual review |

---

## Installation

### Global Skill (All Projects)

Clone directly into your Antigravity global skills directory:

```powershell
git clone https://github.com/Sarthakfullstack/windows-storage-reclaim.git "$HOME\.gemini\config\skills\windows-storage-reclaim"
```

### Workspace Skill (Single Project)

Clone into a project's `.agents/skills/` folder:

```powershell
git clone https://github.com/Sarthakfullstack/windows-storage-reclaim.git ".agents\skills\windows-storage-reclaim"
```

Antigravity discovers `SKILL.md` automatically via progressive disclosure—only the skill metadata loads by default, and the full runbook activates when you ask for a storage audit or disk cleanup.

---

## Example Prompts

Copy and adapt any of these prompts to use with the skill:

**Full read-only audit (recommended first step):**
```text
Use the windows-storage-reclaim skill to scan my C: drive (read-only) and give me a complete breakdown of what is taking up storage. Do not delete anything yet.
```

**Tiered reclamation plan with exclusions:**
```text
Using windows-storage-reclaim, audit my C: drive and prepare a tiered reclamation plan. Leave my browser profiles, logged-in site data, and active project folders completely untouched.
```

**Secondary internal drive audit:**
```text
Run windows-storage-reclaim on my secondary internal hard drive (exclude System Reserved and external USB drives), check for cross-drive duplicates with C:, and create a storage report and reclamation plan.
```

**Execute an approved tier with verification:**
```text
Proceed with Tier 1 only from the reclamation plan, skip anything locked, and verify exact GB reclaimed plus confirm excluded folders were untouched.
```

---

## Standalone Scanner Usage

`scripts/scan_drive.ps1` works independently without an agent:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File ".\scripts\scan_drive.ps1" `
  -DriveRoot "C:\" `
  -MinDirMB 200 `
  -TopFiles 80 `
  -MinLargeFileMB 50 `
  -OutDir ".\scan-output"
```

### Parameters

| Parameter | Required | Default | Description |
| :--- | :---: | :---: | :--- |
| `-DriveRoot` | Yes | — | Target drive root (e.g., `C:\` or `E:\`) |
| `-MinDirMB` | No | `200` | Minimum directory size (MB) recorded in depth 2–6 output |
| `-TopFiles` | No | `80` | Number of largest individual files to keep |
| `-MinLargeFileMB` | No | `50` | Minimum file size (MB) considered for the largest-files list |
| `-OutDir` | No | Current dir | Directory where CSV/TXT scan outputs are written |

### Output Files

- `<letter>_dirs.csv` — Directory paths, byte sizes, file counts, depth, and error flags
- `<letter>_largest_files.csv` — Top largest files with full paths, sizes, and timestamps
- `<letter>_extensions.csv` — Top 40 file extensions ranked by total space consumed
- `<letter>_inaccessible.txt` — Protected or denied paths encountered at depth ≤ 3

---

## Repository Structure

```text
windows-storage-reclaim/
├── SKILL.md                  # Antigravity skill frontmatter, safety rules, and runbook
├── scripts/
│   └── scan_drive.ps1        # Parameterized single-pass C# System.IO NTFS scanner
├── .gitignore                # Ignores generated CSV/TXT scan outputs and logs
├── LICENSE                   # MIT License
└── README.md                 # Documentation, usage, and example prompts
```

---

## Requirements

- **OS:** Windows 10 / Windows 11 (NTFS volumes)
- **Shell:** Windows PowerShell 5.1+ (built into Windows; `Add-Type` compiles the embedded C# scanner in memory)
- **Privileges:** Standard user for scanning and user-space cleanup; Administrator only for Windows system cleanup (`cleanmgr`, `Dism`, or `SoftwareDistribution\Download`) and `vssadmin` inspection

---

## Limitations

1. **Protected System Areas:** Running without elevation cannot measure `System Volume Information`, `WindowsApps`, other users' profiles, or Volume Shadow Copy usage—these are reported explicitly as the reconciliation gap.
2. **Physical vs. Logical Savings:** Deleting NTFS-hardlinked or compressed files (common in Windows upgrade staging folders) frees fewer physical gigabytes than the folder's logical size.
3. **Windows-Only:** The scanner and cleanup procedures target Windows NTFS and PowerShell 5.1+.
4. **No Automatic Deletion:** Destructive actions always require explicit user confirmation by tier or item.

---

## License & Support

Released under the [MIT License](./LICENSE). Built by [Sarthak Tiwari](https://github.com/Sarthakfullstack).

<a href="https://buymeachai.ezee.li/Sarthakbroke" target="_blank" rel="noopener noreferrer">
  <img src="https://buymeachai.ezee.li/assets/images/buymeachai-button.png" alt="Buy Me A Chai" width="180">
</a>
