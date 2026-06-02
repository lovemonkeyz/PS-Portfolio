function Start-WinRMMonitor {
<#
.SYNOPSIS
    Runs a long-duration background monitor that logs WinRM connectivity successes
    and failures to a timestamped CSV — useful for capturing intermittent access issues.

.DESCRIPTION
    Polls each target computer via Invoke-Command on a configurable interval and logs
    both successful connections and AccessDenied failures with millisecond-precision
    timestamps. Results are appended to a CSV on every poll so the data is preserved
    even if the script is interrupted.

    Unlike Watch-ComputerStatus (which shows a live display), this function is designed
    to run unattended for hours or days while you collect data on intermittent issues
    such as:
      - GPO processing causing temporary WinRM access denial (AccessDenied,PSSessionStateBroken)
      - Intermittent authentication failures during token refresh
      - Timing-related connectivity problems tied to specific events (login storms,
        GPO refresh windows, scheduled tasks)

    Run this, reproduce the issue, stop with Ctrl+C, then correlate the failure
    timestamps against the affected machine's Security and System event logs.

.PARAMETER ComputerName
    One or more hostnames to monitor. Accepts pipeline input.

.PARAMETER IntervalSeconds
    How often to poll each machine. Default: 600 (10 minutes).

.PARAMETER OutputPath
    CSV file to append results to. Default: .\WinRMMonitor.csv in current directory.

.PARAMETER Credential
    Optional credential for Invoke-Command connections.

.EXAMPLE
    Start-WinRMMonitor -ComputerName "PC01","PC02","PC03"
    Monitor three machines every 10 minutes, logging to .\WinRMMonitor.csv.

.EXAMPLE
    Get-ADComputer -Filter * -SearchBase "OU=Labs,DC=contoso,DC=com" |
        Select-Object -ExpandProperty Name |
        Start-WinRMMonitor -IntervalSeconds 300 -OutputPath "C:\Logs\winrm-monitor.csv"
    Monitor all lab machines every 5 minutes with a custom output path.

.EXAMPLE
    # After collecting data, find all failures:
    Import-Csv .\WinRMMonitor.csv | Where-Object Status -ne "ConnectionSuccessful"

.NOTES
    Stop with Ctrl+C. The CSV is appended on every poll, so partial data is never lost.
    To find related events after a failure, query the affected machine's event log using
    the failure timestamp from the CSV as your time window.
#>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory, ValueFromPipeline, ValueFromPipelineByPropertyName)]
        [string[]]$ComputerName,

        [int]$IntervalSeconds = 600,
        [string]$OutputPath   = ".\WinRMMonitor.csv",
        [PSCredential]$Credential
    )

    begin {
        $allComputers = [System.Collections.Generic.List[string]]::new()
    }
    process { $allComputers.AddRange($ComputerName) }

    end {
        $invokeParams = @{ ErrorAction = 'SilentlyContinue'; ErrorVariable = 'AccessError' }
        if ($Credential) { $invokeParams['Credential'] = $Credential }

        $timer = [System.Diagnostics.Stopwatch]::StartNew()
        Write-Host "Monitoring $($allComputers.Count) machine(s) every ${IntervalSeconds}s. Output: $OutputPath"
        Write-Host "Press Ctrl+C to stop."

        while ($true) {
            $elapsed = "{0:00}:{1:00}:{2:00}" -f $timer.Elapsed.Hours, $timer.Elapsed.Minutes, $timer.Elapsed.Seconds
            Write-Host "[$elapsed] Polling..."

            $successes = Invoke-Command @invokeParams -ComputerName $allComputers -ScriptBlock {
                [pscustomobject]@{
                    TimeStamp     = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss.ffff")
                    Hostname      = $env:COMPUTERNAME
                    Status        = "ConnectionSuccessful"
                    FullException = $null
                }
            }

            $failures = $AccessError |
                Where-Object { $_.FullyQualifiedErrorID -eq "AccessDenied,PSSessionStateBroken" } |
                ForEach-Object {
                    [pscustomobject]@{
                        TimeStamp     = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss.ffff")
                        Hostname      = $_.TargetObject
                        Status        = $_.FullyQualifiedErrorID
                        FullException = $_.Exception.Message
                    }
                }

            @($successes) + @($failures) |
                Where-Object { $_ } |
                Select-Object TimeStamp, Hostname, Status, FullException |
                Export-Csv $OutputPath -Encoding UTF8 -NoTypeInformation -Append

            $failCount = @($failures).Count
            Write-Host "[$elapsed] $($allComputers.Count - $failCount) OK, $failCount failed. Next poll in ${IntervalSeconds}s."
            Start-Sleep -Seconds $IntervalSeconds
        }
    }
}
