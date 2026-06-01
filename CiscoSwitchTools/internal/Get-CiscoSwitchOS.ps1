function Get-CiscoSwitchOS {
    [CmdletBinding(PositionalBinding = $true)]
    param
    (
        [Parameter(Mandatory = $true, Position = 0, ParameterSetName = "NoSession")]
        [String]$HostAddress,
        [Parameter(Mandatory = $false)]
        [PSCredential]$Credential,
        [parameter(Mandatory = $true, ValueFromPipeline, ValueFromPipelineByPropertyName, ParameterSetName = "Session")]
        [SSH.SshSession]$SSHSession
    )

    if (-Not $Credential -and -not $SSHSession) {
        $Credential = Get-Credential
    }

    $internalSSHSession = @{ }

    if ($SSHSession) {
        Write-Verbose "Got SSHSession as parameter, using that..."
        $internalSSHSession = $SSHSession
    }
    else {
        Write-Verbose "Did not get a SSHSession, creating one for Get-SwitchOS..."
        Write-Verbose "Looking up switch OS on $HostAddress"

        $internalSSHSession = New-SSHSession -ComputerName $HostAddress -Credential $Credential -AcceptKey
        if (-Not $internalSSHSession.Connected)
        {
            Write-Error -ErrorAction Stop "Failed to connect to $HostAddress"
        }
    }    

    $SSHResponse = Invoke-SSHCommand -SSHSession $internalSSHSession -Command "show version"
    $string = $SSHResponse.Output -match "NX-OS|IOS" | Select-Object -First 1

    if ($string.Contains("NX-OS")) {
        $os = "NX-OS"
        Write-Verbose "Found $os on $($internalSSHSession.Host)"
    }
    elseif ($string.Contains("IOS XE")) {
        $os = "IOS XE"
        Write-Verbose "Found $os on $($internalSSHSession.Host)"
    }
    elseif ($string.Contains("IOS")) {
        $os = "IOS"
        Write-Verbose "Found $os on $($internalSSHSession.Host)"
    }
    else {
        $os = "Unknown"
        Write-Error -ErrorAction Stop "Unknown switch OS on $($internalSSHSession.Host)!"
    }

    $os

    # Bring down SSH session, if it was brought up here
    if (-Not $SSHSession) {
        Write-Verbose "Bringing down the SSHSession for Get-SwitchOS..."
        $SSHSessionRemoveResult = Remove-SSHSession -SSHSession $internalSSHSession

        if (-Not $SSHSessionRemoveResult) {
            Write-Error "Could not remove SSH Session $($internalSSHSession.SessionId):$($SSHSession.Host).";
        }
    }

}
