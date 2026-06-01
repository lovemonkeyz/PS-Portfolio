function Start-MachineFleet {
<#
.SYNOPSIS
    Powers on a fleet of computers via Intel AMT out-of-band management using meshcmd,
    then waits for each machine to come online and reports any that failed to boot.

.DESCRIPTION
    Uses meshcmd (free tool from MeshCentral) to send AMT power-on commands to each
    computer regardless of OS state — machines power on even if the OS is down or
    the machine is fully powered off, as long as they have power and AMT is provisioned.

    After issuing power-on to all machines, polls each one via Test-NetConnection until
    it responds, with a configurable timeout. Machines that do not come online within
    the timeout are reported in the output.

    Useful for:
      - Powering on a lab/classroom before a session
      - Bringing a floor of workstations online after a weekend power-off
      - Recovering machines after a power outage

.PARAMETER ComputerName
    Hostnames or IPs of machines to power on. Accepts pipeline input.

.PARAMETER AMTCredential
    Credential for AMT authentication (the AMT admin account, not Windows).

.PARAMETER MeshCmdPath
    Path to meshcmd.exe. Default: "meshcmd" (assumes it's in PATH).
    Download from: https://www.meshcommander.com/meshcommander/meshcmd

.PARAMETER TimeoutSeconds
    How long to wait for each machine to come online after powering on. Default: 300.

.EXAMPLE
    Start-MachineFleet -ComputerName "WS01","WS02","WS03" -AMTCredential (Get-Credential)
    Power on three machines using AMT.

.EXAMPLE
    Get-ADComputer -Filter * -SearchBase "OU=Labs,DC=contoso,DC=com" |
        Select-Object -ExpandProperty Name |
        Start-MachineFleet -AMTCredential $amtCred -TimeoutSeconds 600
    Power on all lab computers from AD, wait up to 10 minutes per machine.

.NOTES
    Requires Intel AMT provisioned on target machines and meshcmd in PATH or -MeshCmdPath.
    Download meshcmd: https://www.meshcommander.com/meshcommander/meshcmd
    AMT must be activated and the AMT credential must match what was set during provisioning.
    Works over the LAN (TCP port 16992/16993) — AMT operates independently of the OS.
#>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory, ValueFromPipeline, ValueFromPipelineByPropertyName)]
        [string[]]$ComputerName,

        [Parameter(Mandatory)]
        [PSCredential]$AMTCredential,

        [string]$MeshCmdPath     = "meshcmd",
        [int]$TimeoutSeconds     = 300
    )

    begin {
        $allComputers = [System.Collections.Generic.List[string]]::new()
    }

    process { $allComputers.AddRange($ComputerName) }

    end {
        $amtUser = $AMTCredential.UserName
        $amtPass = $AMTCredential.GetNetworkCredential().Password

        Write-Output "Sending AMT power-on to $($allComputers.Count) machines..."
        foreach ($computer in $allComputers) {
            Write-Verbose "Power on: $computer"
            & $MeshCmdPath amtpower --host $computer --user $amtUser --pass $amtPass --on 2>&1 | Out-Null
        }

        Write-Output "Waiting for machines to come online (timeout: ${TimeoutSeconds}s each)..."
        $results = $allComputers | ForEach-Object -Parallel {
            $computer = $_
            $timeout  = $using:TimeoutSeconds
            $deadline = (Get-Date).AddSeconds($timeout)

            do {
                Start-Sleep -Seconds 10
                $online = Test-NetConnection $computer -InformationLevel Quiet -ErrorAction SilentlyContinue -WarningAction SilentlyContinue
            } until ($online -or (Get-Date) -gt $deadline)

            [pscustomobject]@{
                ComputerName = $computer
                Online       = $online
                TimedOut     = -not $online
            }
        } -ThrottleLimit 50

        $results | Sort-Object ComputerName
        $failed = $results | Where-Object TimedOut
        if ($failed) {
            Write-Warning "$($failed.Count) machine(s) did not come online within ${TimeoutSeconds}s:"
            $failed | ForEach-Object { Write-Warning "  $($_.ComputerName)" }
        } else {
            Write-Output "All $($allComputers.Count) machines are online."
        }
    }
}
