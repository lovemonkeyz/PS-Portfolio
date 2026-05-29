function Get-LoggedOnUsers {
<#
.SYNOPSIS
    Returns logged-on user session information from one or more computers.

.DESCRIPTION
    Runs the native quser command against each specified computer and parses the
    output into structured objects. Supports pipeline input and optional parallel
    execution (PowerShell 7+) for bulk queries against large computer lists.

    Each result includes computer name, username, session name, session ID,
    state (Active/Disc), idle time, and logon time.

.PARAMETER ComputerName
    One or more hostnames or IP addresses. Accepts pipeline input.

.PARAMETER Parallel
    Queries all computers simultaneously using ForEach-Object -Parallel.
    Requires PowerShell 7. Falls back to sequential with a warning on PS5.

.PARAMETER ThrottleLimit
    Maximum number of simultaneous queries when -Parallel is used. Default: 50.

.EXAMPLE
    Get-LoggedOnUsers -ComputerName "PC01"
    Shows all active sessions on PC01.

.EXAMPLE
    "PC01","PC02","PC03" | Get-LoggedOnUsers
    Queries multiple computers sequentially via pipeline.

.EXAMPLE
    Get-ADComputer -Filter * | Select-Object -ExpandProperty Name |
        Get-LoggedOnUsers -Parallel -ThrottleLimit 100
    Query all computers from AD in parallel.

.EXAMPLE
    Get-LoggedOnUsers -ComputerName "PC01","PC02" | Where-Object State -eq "Active"
    Filter to only active (not disconnected) sessions.

.NOTES
    Requires quser.exe, available on all Windows 10/11 and Server editions.
    Remote queries require the Remote Registry service and appropriate firewall rules.
#>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory, ValueFromPipeline, ValueFromPipelineByPropertyName)]
        [string[]]$ComputerName,

        [switch]$Parallel,
        [int]$ThrottleLimit = 50
    )

    begin {
        if ($Parallel -and $PSVersionTable.PSVersion.Major -lt 7) {
            Write-Warning "-Parallel requires PowerShell 7+. Running sequentially."
            $Parallel = $false
        }

        $parseBlock = {
            param([string]$computer)
            $raw = quser /server:$computer 2>&1
            if ($LASTEXITCODE -ne 0) { return }
            $raw | Select-Object -Skip 1 | Where-Object { $_.Trim() } | ForEach-Object {
                $parts = ($_ -replace '^[>\s]+', '' -replace '\s{2,}', ',') -split ','
                [pscustomobject]@{
                    ComputerName = $computer
                    UserName     = $parts[0].Trim()
                    SessionName  = $parts[1].Trim()
                    ID           = $parts[2].Trim()
                    State        = $parts[3].Trim()
                    IdleTime     = $parts[4].Trim()
                    LogonTime    = ($parts[5..($parts.Count - 1)] -join ' ').Trim()
                }
            }
        }
    }

    process {
        if ($Parallel) {
            $ComputerName | ForEach-Object -Parallel {
                & $using:parseBlock $_
            } -ThrottleLimit $ThrottleLimit
        } else {
            foreach ($computer in $ComputerName) {
                & $parseBlock $computer
            }
        }
    }
}
