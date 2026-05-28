function Ping-Loop {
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