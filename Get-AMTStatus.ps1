function Get-AMTStatus {
<#
.SYNOPSIS
    Checks Intel AMT status on remote computers — LMS service, firmware version,
    and overall AMT provisioning state via meshcmd.

.DESCRIPTION
    Connects to each target computer via Invoke-Command (WinRM) and collects:
      - Whether the Intel Management and Security Status (LMS) service is installed
        and running (LMS is required for local AMT communication)
      - AMT firmware version via the ME_System WMI class in root\Intel_ME
      - The machine's FQDN and DNS-resolved IP address
      - AMT provisioning status by running meshcmd amtinfo on the target

    Useful for auditing AMT readiness across a fleet before attempting remote
    out-of-band operations (KVM, power management, etc.).

.PARAMETER ComputerName
    One or more hostnames. Accepts pipeline input.

.PARAMETER MeshCmdPath
    Path to meshcmd.exe on the TARGET machines (not the local machine).
    Default: "meshcmd" — assumes it's in PATH on the targets.
    Download from: https://www.meshcommander.com/meshcommander/meshcmd

.PARAMETER Credential
    Windows credential for the Invoke-Command connection.

.EXAMPLE
    Get-AMTStatus -ComputerName "WS01","WS02"
    Check AMT status on two machines.

.EXAMPLE
    Get-ADComputer -Filter * -SearchBase "OU=Desktops,DC=contoso,DC=com" |
        Select-Object -ExpandProperty Name |
        Get-AMTStatus -Credential $adminCred |
        Where-Object { $_.AMTStatus -match "Not Supported" } |
        Select-Object ComputerName, Model
    Find all machines in the OU that don't support AMT.

.EXAMPLE
    Get-AMTStatus -ComputerName "WS01" | Select-Object *
    Full detail output including firmware version and FQDN.

.NOTES
    Requires WinRM on target machines.
    meshcmd must be present on the target machines (not the local machine).
    ME_System WMI class requires the Intel ME driver to be installed.
    LMS service is part of the Intel Management Engine Components package.
#>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory, ValueFromPipeline, ValueFromPipelineByPropertyName)]
        [string[]]$ComputerName,

        [string]$MeshCmdPath = "meshcmd",
        [PSCredential]$Credential
    )

    process {
        $invokeParams = @{ ComputerName = $ComputerName; ErrorAction = 'SilentlyContinue' }
        if ($Credential) { $invokeParams['Credential'] = $Credential }

        Invoke-Command @invokeParams -ScriptBlock {
            $meshCmd = $using:MeshCmdPath
            $cs      = Get-CimInstance -ClassName Win32_ComputerSystem

            $result = [pscustomobject]@{
                ComputerName  = $env:COMPUTERNAME
                Manufacturer  = $cs.Manufacturer
                Model         = if ($cs.Manufacturer -eq 'LENOVO') { $cs.SystemFamily } else { $cs.Model }
                LMSInstalled  = $null
                LMSRunning    = $null
                AMTFirmware   = $null
                FQDN          = $null
                IPAddress     = $null
                AMTStatus     = $null
            }

            # LMS service check
            $lms = Get-Service LMS -ErrorAction SilentlyContinue
            $result.LMSInstalled = ($null -ne $lms)
            $result.LMSRunning   = ($lms.Status -eq 'Running')

            # AMT firmware via WMI (requires Intel ME driver)
            $result.AMTFirmware = try {
                Get-CimInstance -ClassName ME_System -Namespace root\Intel_ME -ErrorAction Stop |
                    Select-Object -ExpandProperty FWVersion
            } catch { "Driver not installed" }

            # DNS FQDN and IP
            try {
                $dns = [System.Net.Dns]::GetHostEntry($env:COMPUTERNAME)
                $result.FQDN      = $dns.HostName
                $result.IPAddress = $dns.AddressList |
                    Where-Object { $_.AddressFamily -eq 'InterNetwork' } |
                    Select-Object -First 1 -ExpandProperty IPAddressToString
            } catch { }

            # AMT status via meshcmd
            $amtInfo = & $meshCmd amtinfo 2>&1
            $result.AMTStatus = if ($amtInfo -match 'Not Supported') {
                'Not Supported'
            } elseif ($amtInfo) {
                $amtInfo | Select-Object -First 1
            } else {
                'meshcmd not found or failed'
            }

            $result
        } | Select-Object ComputerName, Manufacturer, Model, LMSInstalled, LMSRunning, AMTFirmware, FQDN, IPAddress, AMTStatus
    }
}
