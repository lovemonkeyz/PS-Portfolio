function Get-CiscoPort {
    param
    (
        [parameter(Mandatory = $true)]
        [SSH.SshSession]$SSHSession,
        [parameter(Mandatory = $true)]
        [String]$HostMacAddress
    )

    $HostMacAddress = Format-CiscoMacAddress $HostMacAddress

    $SSHResponse = Invoke-SSHCommand -SSHSession $SSHSession -Command "show mac address-table address $HostMacAddress"

    # Parse for the port on which the MAC address can be found...
    $string = $SSHResponse.Output -match $HostMacAddress
    $port = ($string -split '\s+')[4]

    # Verify that it at least looks like a valid port
    if ($port -match "^[a-zA-Z]+\s*[0-9]+(\/[0-9]+)*$") {
        Write-Verbose "Found port $port"
        return $port
    }
    else {
        Write-Error -ErrorAction Stop "$($SSHSession.host) did not return a valid port for $HostMacAddress"
    }
}

function Get-CiscoMacAddress {
    param
    (
        [parameter(Mandatory = $true)]
        [SSH.SshSession]$SSHSession,
        [parameter(Mandatory = $true)]
        [String]$HostAddress
    )

    # Verify that it at looks like a valid IP
    # TODO: Switch to proper IP validation and limit it to relevant subnets.
    if (-not ($HostAddress -match "^[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}$")) {
        Write-Error -ErrorAction Stop "$($HostAddress) does not seem to be a valid IP address."
    }

    # Lookup MAC
    $SSHResponse = Invoke-SSHCommand -SSHSession $SSHSession -Command "show ip arp $HostAddress"

    # Parse for MAC adress...
    $string = $SSHResponse.Output -match $HostAddress

    $macRegEx = [Regex]"[a-zA-Z0-9]{4}\.[a-zA-Z0-9]{4}\.[a-zA-Z0-9]{4}"
    
    if ($macResult = $macRegEx.Match($string)) {
        $mac = $macResult.Captures[0].Value
        return $mac
    }
    else {
        Write-Error -ErrorAction Stop "$($SSHSession.host) did not return a valid MAC address for $HostAddress"
    }
}

function Get-CiscoPortChannel {
    param
    (
        [parameter(Mandatory = $true)]
        [SSH.SshSession]$SSHSession,
        [parameter(Mandatory = $true)]
        [String]$HostMacAddress
    )

    $os = Get-CiscoSwitchOS -SSHSession $SSHSession

    # Lookup Port Channel
    $SSHResponse = Invoke-SSHCommand -SSHSession $SSHSession -Command "show mac address-table address $HostMacAddress"


    if ($os -eq "IOS XE") {
        Write-Verbose "On IOS EX, using column index"
        
        # Get the Port column offsett
        $header = $SSHResponse.Output -match "Port"
        $columnIndex = "$header".IndexOf("Port")

        $s = $SSHResponse.Output -match $HostMacAddress
        $s = "$s".Substring($columnIndex)

        $portChannel = ($s -split '\s+')[0]

        Write-Verbose $portChannel
    }
    else {
        Write-Verbose "On NX-OS/IOS, using -spllit(7)"
        # Parse for port the MAC address can be found on...
        $string = $SSHResponse.Output -match $HostMacAddress
        $portChannel = ($string -split '\s+')[7]
    }
    

    # Verify that it at least looks like a valid port channel
    if ($portChannel -match "^[a-zA-Z]+\s*[0-9]+(\/[0-9]+)*$") {
        Write-Verbose "Found port $portChannel"
        return $portChannel
    }
    else {
        Write-Error -ErrorAction Stop "$($SSHSession.host) did not return a valid port channel for $HostMacAddress"
    }
}

function Get-CiscoInterface {
    param
    (
        [parameter(Mandatory = $true)]
        [SSH.SshSession]$SSHSession,
        [parameter(Mandatory = $true)]
        [String]$PortChannel
    )

    $os = Get-CiscoSwitchOS -SSHSession $SSHSession
    if ($os -eq "NX-OS") {
        Write-Verbose "On NX-OS, using port-channel"
        $SSHResponse = Invoke-SSHCommand -SSHSession $SSHSession -Command "show port-channel summary"
    }
    elseif ($os -eq "IOS" -or $os -eq "IOS XE") {
        Write-Verbose "On IOS, using etherchannel"
        $SSHResponse = Invoke-SSHCommand -SSHSession $SSHSession -Command "show etherchannel summary"
    }
    else {
        Write-Error -ErrorAction Stop "Unknown switch os!"
    }

    Write-Verbose "SSHResponse.OutputInterface: $($SSHResponse.Output)"

    # Parse for interface ...
    $string = $SSHResponse.Output -match "$PortChannel"
    $interface = ($string -split '\s+')[4]
    $interface = $interface.Substring(0, $interface.IndexOf("(")) 

    Write-Verbose "Interface: $($interface)"

    # Verify that it at least looks like a valid interface
    if ($interface -match "^[a-zA-Z]+\s*[0-9]+(\/[0-9]+)*$") {
        Write-Verbose "Found interface $interface"
        return $interface
    }
    else {
        Write-Error -ErrorAction Stop "$($SSHSession.host) did not return a valid interface for port channel $PortChannel"
    }
}

function Get-CiscoNeighbor {
    param
    (
        [parameter(Mandatory = $true)]
        [SSH.SshSession]$SSHSession,
        [parameter(Mandatory = $true)]
        [String]$Interface
    )
 
    $SSHResponse = Invoke-SSHCommand -SSHSession $SSHSession -Command "show cdp neighbors"


    # So tired of this crap!
    # Of course the ports are suddenly named with different names and more letters...

    # Parse for switch name

    #$i = 0
    #foreach ($row in $SSHResponse.Output) {
    #    # "show cpd neigbours" returns the interface as "Gi 0/1" instead of "Gi0/1", at least on the AS.
    #    # Strip it of whitespaces when matching...
    #    #if ($row -replace 'g?\s','' -match $Interface) { break }
    #    ++$i
    #}


    # So, basically we strip away the letter part.
    # But we also need to add a space at the end, otherwise 0/1 would also match 0/10 and that is
    # what was causing the loops at Eden.
    $shortInterface = $Interface -replace '[a-zA-Z]?', ''
    $shortInterface = $shortInterface + " "

    $i = 0
    foreach ($row in $SSHResponse.Output) {
        if ($row -match $shortInterface) { break }
        ++$i
    }
    if ($i -lt $SSHResponse.Output.Count) {
        $switch = $SSHResponse.Output[$i - 1]
        $switch = $switch -replace "[^a-zA-Z0-9\.\-]", "" # As it tends to get crap characters at the end from some switches...
        Write-Verbose "Found switch $switch"
    }
    else {
        Write-Error -ErrorAction Stop "$($SSHSession.host) did not return a valid neigbor for interface $Interface"
    }

    return $switch
}

function Format-CiscoMacAddress {
    param
    (
        [parameter(Mandatory = $true)]
        [String]$HostMacAddress
    )

    Write-Verbose "Checking if the MAC address ($HostMacAddress) seems sane..."
    # Remove all non alpha numerics
    $formattedMac = $HostMacAddress -replace "[^a-zA-Z0-9]", ""
    # Basic validity check
    if ($formattedMac -match "^[a-zA-Z0-9]{12}$") {
        # Format it for Cisco
        $formattedMac = $formattedMac.Insert(4, '.').Insert(9, '.')
        return $formattedMac
    }
    else {
        Write-Error -ErrorAction Stop "$($HostMacAddress) does not seem to be a valid MAC address."
    }
}