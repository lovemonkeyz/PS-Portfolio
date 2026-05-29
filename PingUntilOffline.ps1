function Ping-UntilOffline {
<#
.SYNOPSIS
    Polls a computer until it stops responding to network pings and shows a popup alert.

.DESCRIPTION
    Continuously pings a computer every 5 seconds using Test-NetConnection until it goes
    offline. When the machine stops responding, a Windows popup notification is shown.
    Useful when waiting for a shutdown or restart to take effect before proceeding with
    the next step (e.g. imaging, BIOS changes).

    Pair with Ping-Loop.ps1 to monitor a full reboot cycle from offline to back online.

.PARAMETER computer
    The hostname or IP address of the computer to monitor.

.EXAMPLE
    Ping-UntilOffline -computer "DESKTOP-01"
    Alerts when DESKTOP-01 goes offline.

.EXAMPLE
    Invoke-Command DESKTOP-01 { Stop-Computer -Force }; Ping-UntilOffline -computer "DESKTOP-01"
    Trigger a remote shutdown and wait for it to complete.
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
    do {Start-Sleep 5}while (Test-NetConnection $computer -InformationLevel Quiet -ErrorAction SilentlyContinue -WarningAction SilentlyContinue)
    Write-Host "Computer offline"
    $wshell.Popup("$computer Computer offline", 0, "COMPUTER OFFLINE!", 0x0 + 0x30) | Out-Null
    $Global:ProgressPreference = $OriginalProgressPreference
}