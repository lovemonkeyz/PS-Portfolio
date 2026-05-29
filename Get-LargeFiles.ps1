function Get-LargeFiles {
<#
.SYNOPSIS
    Scans one or more folders for files exceeding a size threshold and exports results to CSV.

.DESCRIPTION
    Recursively searches each specified path for files larger than -MinSizeMB megabytes,
    optionally filtering to files not modified within -OlderThanDays days. Results are
    exported to CSV files in -OutputPath, one CSV per scanned path.

    Useful for storage audits on file shares, home directories, or any folder tree where
    you need to identify what is consuming the most space.

.PARAMETER Path
    One or more folder or UNC paths to scan. Accepts pipeline input.

.PARAMETER MinSizeMB
    Minimum file size in MB to include in results. Default: 100.

.PARAMETER OlderThanDays
    Only include files not modified in this many days. Default: 0 (all files regardless of age).

.PARAMETER OutputPath
    Folder where CSV files are written. One CSV per scanned path. Defaults to current directory.

.EXAMPLE
    Get-LargeFiles -Path "\\server\share" -MinSizeMB 500
    Find all files over 500 MB on a network share.

.EXAMPLE
    Get-LargeFiles -Path "D:\Data","E:\Backups" -MinSizeMB 1024 -OlderThanDays 365 -OutputPath "C:\Reports"
    Find files over 1 GB that haven't been touched in a year, export to C:\Reports.

.EXAMPLE
    Get-DfsnFolderTarget -Path "\\contoso.com\shares\*" | Select-Object -ExpandProperty TargetPath |
        Get-LargeFiles -MinSizeMB 200
    Works with DFS — pipe DfsnFolderTarget output directly into this function.

.NOTES
    Requires appropriate read permissions on the target paths.
    Large shares with millions of files will take significant time; run as a scheduled task.
#>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory, ValueFromPipeline)]
        [string[]]$Path,

        [int]$MinSizeMB     = 100,
        [int]$OlderThanDays = 0,
        [string]$OutputPath = (Get-Location).Path
    )

    begin {
        $timer      = [System.Diagnostics.Stopwatch]::StartNew()
        $threshold  = $MinSizeMB * 1MB
        $dateCutoff = if ($OlderThanDays -gt 0) { (Get-Date).AddDays(-$OlderThanDays) } else { $null }

        if (-not (Test-Path $OutputPath)) {
            New-Item -ItemType Directory -Path $OutputPath | Out-Null
        }
    }

    process {
        foreach ($folder in $Path) {
            Write-Output "Scanning: $folder"

            $safeName = $folder -replace '[\\/:*?"<>|]', '-'
            $csvFile  = Join-Path $OutputPath "$safeName $(Get-Date -Format 'yyyy-MM-dd').csv"

            Get-ChildItem $folder -File -Recurse -ErrorAction SilentlyContinue |
                Where-Object {
                    $_.Length -gt $threshold -and
                    ($null -eq $dateCutoff -or $_.LastWriteTime -lt $dateCutoff)
                } |
                Select-Object Name,
                    @{ N = 'SizeGB';    E = { [math]::Round($_.Length / 1GB, 3) } },
                    @{ N = 'SizeBytes'; E = { $_.Length } },
                    Extension,
                    Directory,
                    CreationTime,
                    LastWriteTime |
                Export-Csv -Path $csvFile -NoTypeInformation -Encoding UTF8

            $elapsed = $timer.Elapsed
            Write-Output "Done. Elapsed: $($elapsed.Hours)h $($elapsed.Minutes)m $($elapsed.Seconds)s — output: $csvFile"
        }
    }
}
