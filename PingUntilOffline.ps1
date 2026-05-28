function Ping-UntilOffline {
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