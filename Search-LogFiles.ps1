function Search-LogFiles {
<#
.SYNOPSIS
    Searches a folder of log files for one or more string patterns and reports match counts.

.DESCRIPTION
    Scans every log file in the specified folder (optionally recursing subdirectories),
    searches each file for each provided pattern using Select-String, and outputs a summary
    of how many matches were found per file per pattern, along with the first matching line.

    Useful for quickly auditing large collections of logs — deployment logs, event exports,
    application logs — for success/failure indicators or specific error strings.

.PARAMETER Path
    Folder containing the log files to scan.

.PARAMETER Pattern
    One or more strings or regex patterns to search for. Defaults to "Error".

.PARAMETER Extension
    File extension filter. Defaults to ".log". Use ".txt" for text-based logs.

.PARAMETER Recurse
    If specified, searches subdirectories as well.

.EXAMPLE
    Search-LogFiles -Path "C:\Logs\Deployments" -Pattern "Success", "Failed"
    Scans all .log files in the folder for "Success" or "Failed".

.EXAMPLE
    Search-LogFiles -Path "C:\Logs" -Pattern "0x8007" -Extension ".txt" -Recurse
    Recursively searches .txt files for Windows error codes.

.EXAMPLE
    Search-LogFiles -Path "C:\Logs" | Where-Object { $_.Matches -gt 0 } | Sort-Object Matches -Descending
    Find files with the most hits.
#>
    param(
        [Parameter(Mandatory)]
        [string]$Path,

        [string[]]$Pattern = "Error",
        [string]$Extension = ".log",
        [switch]$Recurse
    )

    $getParams = @{ Path = $Path; Filter = "*$Extension"; ErrorAction = 'SilentlyContinue' }
    if ($Recurse) { $getParams['Recurse'] = $true }

    $logs = Get-ChildItem @getParams
    $total = $logs.Count
    $counter = 0

    foreach ($log in $logs) {
        $counter++
        Write-Progress -Activity "Scanning logs" -Status "$counter / $total : $($log.Name)" -PercentComplete ($counter / $total * 100)
        $content = Get-Content $log.FullName

        foreach ($pat in $Pattern) {
            $matchCount = ($content | Select-String -Pattern $pat | Measure-Object).Count
            $firstMatch  = $content | Select-String -Pattern $pat | Select-Object -First 1

            [pscustomobject]@{
                Log        = $log.Name
                Path       = $log.FullName
                Pattern    = $pat
                Matches    = $matchCount
                FirstMatch = $firstMatch
            }
        }
    }
}
