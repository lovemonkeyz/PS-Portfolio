function Ping-Loop {
<#
.SYNOPSIS
    Monitors a computer through a reboot cycle and reports how long it was offline.

.DESCRIPTION
    Waits for a computer to stop responding to network pings, starts a timer, then waits
    for it to come back online. On return, prints the elapsed reboot time and shows a
    Windows popup notification. Useful when you've triggered a restart and want to know
    when the machine is ready again without manually refreshing.

    Uses Test-NetConnection internally, suppresses progress output during polling to keep
    the console clean, and restores the original ProgressPreference when done.

.PARAMETER computer
    The hostname or IP address of the computer to monitor.

.EXAMPLE
    Ping-Loop -computer "DESKTOP-01"
    Waits for DESKTOP-01 to reboot and reports the time it was offline.

.EXAMPLE
    Invoke-Command DESKTOP-01 { Restart-Computer -Force }; Ping-Loop -computer "DESKTOP-01"
    Trigger a remote restart and immediately start monitoring the reboot cycle.

.NOTES
    Requires network access to the target. Will wait indefinitely if the machine never
    goes offline or never comes back — add a timeout if running unattended.
#>
    Param
    (
        [Parameter(Mandatory = $true,
            ValueFromPipeLine = $true)]
        [string] $computer
    )
    ## Ping until response
    #create popup
    $wshell = New-Object -ComObject Wscript.Shell
    #Save Progress preference of original value
    $OriginalProgressPreference = $Global:ProgressPreference
    #Set Progress Preference to not show progress for the first do{}while{} loop
    $Global:ProgressPreference = 'SilentlyContinue'
    #Read computer name from input to ping.
    Write-Host "Waiting for computer to stop responding"
    do {}while (Test-NetConnection $computer -InformationLevel Quiet -ErrorAction SilentlyContinue -WarningAction SilentlyContinue)
    $timer = [System.Diagnostics.Stopwatch]::new()
    $timer.Start()
    Write-Host "Computer offline, timer started"
    # $stopwatch =  [system.diagnostics.stopwatch]::StartNew()
    Write-Host "Waiting for computer to respond"
    do { Start-Sleep 5 }until(Test-NetConnection $computer -InformationLevel Quiet -ErrorAction SilentlyContinue -WarningAction SilentlyContinue)
    $timer.Stop()
    Write-Output "$($computer) is now online."
    Write-Output "Reboot took: $($timer.elapsed.hours) hours, $($timer.elapsed.minutes) minutes and $($timer.elapsed.seconds) seconds"
    $wshell.Popup("$computer Computer online", 0, "COMPUTER ONLINE!", 0x0 + 0x30) | Out-Null
    $Global:ProgressPreference = $OriginalProgressPreference
}