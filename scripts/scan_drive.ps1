param(
    [Parameter(Mandatory = $true)]
    [string]$DriveRoot,

    [int]$MinDirMB = 200,
    [int]$TopFiles = 80,
    [int]$MinLargeFileMB = 50,
    [string]$OutDir = (Get-Location).Path
)

$ErrorActionPreference = 'Continue'

# Normalize DriveRoot to e.g. "C:\"
$driveLetter = ($DriveRoot.Trim() -replace '[:\\/]+$', '').Substring(0, 1).ToUpper()
$normalizedRoot = "${driveLetter}:\"
$prefix = $driveLetter.ToLower()

if (-not (Test-Path -LiteralPath $normalizedRoot)) {
    throw "Drive root not found: $normalizedRoot"
}
if (-not (Test-Path -LiteralPath $OutDir)) {
    New-Item -ItemType Directory -Path $OutDir -Force | Out-Null
}

$vol = Get-Volume -DriveLetter $driveLetter -ErrorAction SilentlyContinue
if ($vol) {
    Write-Output ("=== VOLUME {0}: ({1}) ===" -f $driveLetter, $vol.FileSystemLabel)
    [PSCustomObject]@{
        Drive      = "${driveLetter}:"
        Label      = $vol.FileSystemLabel
        FileSystem = $vol.FileSystem
        TotalGB    = [math]::Round($vol.Size / 1GB, 2)
        UsedGB     = [math]::Round(($vol.Size - $vol.SizeRemaining) / 1GB, 2)
        FreeGB     = [math]::Round($vol.SizeRemaining / 1GB, 2)
        UsedPct    = if ($vol.Size -gt 0) { [math]::Round((($vol.Size - $vol.SizeRemaining) / $vol.Size) * 100, 1) } else { 0 }
    } | Format-List
}

Write-Output ("--- Top-level items in {0} (including hidden/system) ---" -f $normalizedRoot)
Get-ChildItem -LiteralPath $normalizedRoot -Force -ErrorAction SilentlyContinue |
    Select-Object Mode, Name, @{N='SizeMB';E={if (-not $_.PSIsContainer) { [math]::Round($_.Length / 1MB, 2) } else { '<DIR>' }}}, LastWriteTime, LinkType |
    Format-Table -AutoSize

$csCode = @'
using System;
using System.Collections.Generic;
using System.IO;

public class DriveDirEntry
{
    public string Path { get; set; }
    public long Size { get; set; }
    public long Files { get; set; }
    public int Depth { get; set; }
    public bool HadError { get; set; }
}

public class DriveFileEntry
{
    public string Path { get; set; }
    public long Size { get; set; }
    public DateTime LastWrite { get; set; }
}

public class DriveScanResult
{
    public long TotalBytes { get; set; }
    public long TotalFiles { get; set; }
    public long TotalDirs { get; set; }
    public int AccessErrors { get; set; }
    public List<DriveDirEntry> Directories { get; set; }
    public List<DriveFileEntry> LargestFiles { get; set; }
    public List<string> InaccessibleTop { get; set; }
    public Dictionary<string, long> ExtBytes { get; set; }
    public Dictionary<string, long> ExtCounts { get; set; }
}

public static class DriveFastScanner
{
    public static DriveScanResult Scan(string rootPath, long minDirBytes, int topFilesCount, long minLargeFileBytes)
    {
        var dirs = new List<DriveDirEntry>();
        var largeFiles = new List<DriveFileEntry>(topFilesCount + 128);
        var inaccessible = new List<string>();
        var extBytes = new Dictionary<string, long>(StringComparer.OrdinalIgnoreCase);
        var extCounts = new Dictionary<string, long>(StringComparer.OrdinalIgnoreCase);

        long totalFiles = 0;
        long totalDirs = 0;
        int accessErrors = 0;

        var root = new DirectoryInfo(rootPath);
        long rootSize = ScanDir(root, 0, dirs, largeFiles, inaccessible, extBytes, extCounts,
            ref totalFiles, ref totalDirs, ref accessErrors, minDirBytes, topFilesCount, minLargeFileBytes);

        largeFiles.Sort((a, b) => b.Size.CompareTo(a.Size));
        if (largeFiles.Count > topFilesCount)
            largeFiles = largeFiles.GetRange(0, topFilesCount);

        return new DriveScanResult
        {
            TotalBytes = rootSize,
            TotalFiles = totalFiles,
            TotalDirs = totalDirs,
            AccessErrors = accessErrors,
            Directories = dirs,
            LargestFiles = largeFiles,
            InaccessibleTop = inaccessible,
            ExtBytes = extBytes,
            ExtCounts = extCounts
        };
    }

    private static long ScanDir(
        DirectoryInfo dir,
        int depth,
        List<DriveDirEntry> dirs,
        List<DriveFileEntry> largeFiles,
        List<string> inaccessible,
        Dictionary<string, long> extBytes,
        Dictionary<string, long> extCounts,
        ref long totalFiles,
        ref long totalDirs,
        ref int accessErrors,
        long minDirBytes,
        int topFilesCount,
        long minLargeFileBytes)
    {
        totalDirs++;
        long size = 0;
        long fileCount = 0;
        bool hadError = false;

        try
        {
            foreach (var f in dir.EnumerateFiles())
            {
                try
                {
                    if ((f.Attributes & FileAttributes.ReparsePoint) != 0)
                        continue;

                    long len = f.Length;
                    size += len;
                    fileCount++;
                    totalFiles++;

                    string ext = f.Extension;
                    if (string.IsNullOrEmpty(ext)) ext = "(no ext)";
                    long prevB;
                    extBytes.TryGetValue(ext, out prevB);
                    extBytes[ext] = prevB + len;
                    long prevC;
                    extCounts.TryGetValue(ext, out prevC);
                    extCounts[ext] = prevC + 1;

                    if (len >= minLargeFileBytes)
                    {
                        largeFiles.Add(new DriveFileEntry
                        {
                            Path = f.FullName,
                            Size = len,
                            LastWrite = f.LastWriteTime
                        });
                        if (largeFiles.Count > topFilesCount * 4)
                        {
                            largeFiles.Sort((a, b) => b.Size.CompareTo(a.Size));
                            largeFiles.RemoveRange(topFilesCount, largeFiles.Count - topFilesCount);
                        }
                    }
                }
                catch
                {
                    hadError = true;
                    accessErrors++;
                }
            }
        }
        catch
        {
            hadError = true;
            accessErrors++;
            if (depth <= 3) inaccessible.Add(dir.FullName);
            return size;
        }

        try
        {
            foreach (var sub in dir.EnumerateDirectories())
            {
                try
                {
                    if ((sub.Attributes & FileAttributes.ReparsePoint) != 0)
                        continue;
                }
                catch
                {
                    hadError = true;
                    accessErrors++;
                    if (depth <= 3) inaccessible.Add(sub.FullName);
                    continue;
                }

                size += ScanDir(sub, depth + 1, dirs, largeFiles, inaccessible, extBytes, extCounts,
                    ref totalFiles, ref totalDirs, ref accessErrors, minDirBytes, topFilesCount, minLargeFileBytes);
            }
        }
        catch
        {
            hadError = true;
            accessErrors++;
            if (depth <= 3) inaccessible.Add(dir.FullName);
        }

        if (depth <= 1 || (depth <= 6 && size >= minDirBytes))
        {
            dirs.Add(new DriveDirEntry
            {
                Path = dir.FullName,
                Size = size,
                Files = fileCount,
                Depth = depth,
                HadError = hadError
            });
        }

        return size;
    }
}
'@

if (-not ("DriveFastScanner" -as [type])) {
    Add-Type -TypeDefinition $csCode -Language CSharp
}

$sw = [System.Diagnostics.Stopwatch]::StartNew()
$result = [DriveFastScanner]::Scan($normalizedRoot, ([int64]$MinDirMB * 1MB), $TopFiles, ([int64]$MinLargeFileMB * 1MB))
$sw.Stop()

$scannedGB = $result.TotalBytes / 1GB
Write-Output ("Scan completed in {0:N1}s" -f $sw.Elapsed.TotalSeconds)
Write-Output ("Scanned Total: {0:N2} GB ({1:N0} files, {2:N0} dirs, {3:N0} access errors)" -f $scannedGB, $result.TotalFiles, $result.TotalDirs, $result.AccessErrors)
if ($vol) {
    $usedGB = ($vol.Size - $vol.SizeRemaining) / 1GB
    Write-Output ("Reconciliation Gap (Reported Used - Scanned): {0:N2} GB" -f ($usedGB - $scannedGB))
}

$dirsCsv = Join-Path $OutDir "${prefix}_dirs.csv"
$filesCsv = Join-Path $OutDir "${prefix}_largest_files.csv"
$extCsv = Join-Path $OutDir "${prefix}_extensions.csv"
$inaccTxt = Join-Path $OutDir "${prefix}_inaccessible.txt"

$result.Directories | Sort-Object Depth, @{E='Size';Descending=$true} | Export-Csv -Path $dirsCsv -NoTypeInformation -Encoding UTF8
$result.LargestFiles | Export-Csv -Path $filesCsv -NoTypeInformation -Encoding UTF8
$result.InaccessibleTop | Sort-Object | Out-File -FilePath $inaccTxt -Encoding UTF8

$extList = foreach ($k in $result.ExtBytes.Keys) {
    [PSCustomObject]@{
        Extension = $k
        SizeGB    = [math]::Round($result.ExtBytes[$k] / 1GB, 3)
        SizeMB    = [math]::Round($result.ExtBytes[$k] / 1MB, 1)
        Count     = $result.ExtCounts[$k]
    }
}
$extList | Sort-Object SizeGB -Descending | Select-Object -First 40 | Export-Csv -Path $extCsv -NoTypeInformation -Encoding UTF8

Write-Output ("Saved CSVs to {0}: {1}, {2}, {3}, {4}" -f $OutDir, (Split-Path -Leaf $dirsCsv), (Split-Path -Leaf $filesCsv), (Split-Path -Leaf $extCsv), (Split-Path -Leaf $inaccTxt))

Write-Output '--- DEPTH 1 (ALL TOP-LEVEL FOLDERS) ---'
$result.Directories | Where-Object { $_.Depth -eq 1 } | Sort-Object Size -Descending |
    Select-Object @{N='SizeGB';E={[math]::Round($_.Size/1GB,2)}}, @{N='SizeMB';E={[math]::Round($_.Size/1MB,1)}}, Path, HadError |
    Format-Table -AutoSize

Write-Output '--- TOP INACCESSIBLE PATHS (depth <= 3) ---'
$result.InaccessibleTop | Sort-Object | Select-Object -First 40

Write-Output ("--- DEPTH 2 (>= {0} MB) ---" -f $MinDirMB)
$result.Directories | Where-Object { $_.Depth -eq 2 } | Sort-Object Size -Descending |
    Select-Object @{N='SizeGB';E={[math]::Round($_.Size/1GB,2)}}, Path, HadError |
    Format-Table -AutoSize
