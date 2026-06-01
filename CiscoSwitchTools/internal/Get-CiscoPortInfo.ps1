function Get-CiscoPortInfo {
    [CmdletBinding(PositionalBinding = $false)]
    param
    (
        [parameter(Mandatory = $true, ParameterSetName = "NoSession")]
        [String]$Switch,

        [parameter(Mandatory = $true, ParameterSetName = "NoSession")]
        [PSCredential]$Credential,

        [parameter(Mandatory = $true, ParameterSetName = "NoSession")]
        [parameter(Mandatory = $true, ParameterSetName = "Session")]
        [String]$Port,

        [parameter(Mandatory = $true, ParameterSetName = "Session")]
        [SSH.SshSession]$SSHSession
    )

    Write-Verbose "Looking up info for port $Port on $Switch"

    $internalSSHSession = @{ }

    if ($SSHSession) {
        Write-Debug "Got SSHSession as parameter, using that..."
        $internalSSHSession = $SSHSession
    }
    else {
        Write-Debug "Did not get a SSHSession, creating one for Get-PortInfo..."
        $internalSSHSession = New-SSHSession -ComputerName $Switch -Credential $Credential -AcceptKey
        if (-Not $internalSSHSession.Connected) {
            Write-Error -ErrorAction Stop "Failed to connect to $Switch"
        }
    }

    try {
        $SSHResponse = Invoke-SSHCommand -SSHSession $internalSSHSession -Command "show interface $Port status"

        # $outputExample = @(
        #     "Port      Name               Status       Vlan       Duplex  Speed Type",
        #     "Gi1/0/22  IT - Print/Install connected    102        a-full a-1000 10/100/1000BaseTX"
        # )

        # Name can contain spaces, need special handling
        $header = $SSHResponse.Output -match "Port"
        $nameStart = "$header".IndexOf("Name")
        $nameEnd = "$header".IndexOf("Status") - 1

        $s = $SSHResponse.Output -match $Port
        $name = "$s".Substring($nameStart, $nameEnd - $nameStart)

        # The rest of the string can just be split on white space...
        $s = "$s".Substring($nameEnd + 1)
        $a = $s -split '\s+'

        $status = $a[0]
        $vlan = $a[1]
        $duplex = $a[2]
        $speed = $a[3]
        $type = $a[4]

        $output = [pscustomobject]@{ }

        $output | Add-Member -MemberType NoteProperty -Name 'Port' -Value $Port
        $output | Add-Member -MemberType NoteProperty -Name 'Switch' -Value $internalSSHSession.Host

        $output | Add-Member -MemberType NoteProperty -Name 'Name' -Value $name
        $output | Add-Member -MemberType NoteProperty -Name 'VLAN' -Value $vlan
        $output | Add-Member -MemberType NoteProperty -Name 'Status' -Value $status
        $output | Add-Member -MemberType NoteProperty -Name 'Duplex' -Value $duplex
        $output | Add-Member -MemberType NoteProperty -Name 'Speed' -Value $speed
        $output | Add-Member -MemberType NoteProperty -Name 'Type' -Value $type

        $output
    }
    catch {
        Write-Error "Something went wrong, aborting..."
        throw $_
    }
    finally {
        # Bring down SSH session, if it was brought up here
        if (-Not $SSHSession) {
            Write-Debug "Bringing down the SSHSession for Get-PortInfo..."
            $SSHSessionRemoveResult = Remove-SSHSession -SSHSession $internalSSHSession

            if (-Not $SSHSessionRemoveResult) {
                Write-Error "Could not remove SSH Session $($internalSSHSession.SessionId):$($SSHSession.Host).";
            }
        }
    }
}