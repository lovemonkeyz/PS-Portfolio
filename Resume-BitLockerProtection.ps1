function Resume-BitLockerProtection {
<#
.SYNOPSIS
    Audits BitLocker status across remote computers and resumes suspended protection.

.DESCRIPTION
    Connects to each computer via Invoke-Command, checks the BitLocker status of the
    system drive, and resumes protection if it has been suspended (ProtectionStatus = Off
    but VolumeStatus = FullyEncrypted). Also attempts to fix a known issue where a
    corrupt ReAgent.xml prevents protection from resuming.

    Returns a status object per computer showing volume status, protection status,
    and what action was taken — useful for bulk compliance reporting.

.PARAMETER ComputerName
    One or more target computers. Accepts pipeline input.

.PARAMETER Credential
    Optional credential for the Invoke-Command connection.

.EXAMPLE
    Resume-BitLockerProtection -ComputerName "PC01","PC02","PC03"
    Checks and resumes BitLocker on three machines.

.EXAMPLE
    Get-ADComputer -Filter * -SearchBase "OU=Desktops,DC=contoso,DC=com" |
        Select-Object -ExpandProperty Name |
        Resume-BitLockerProtection -Credential $cred |
        Where-Object Action -ne "AlreadyProtected" |
        Export-Csv .\BitLockerAudit.csv -NoTypeInformation
    Audit all desktops, export anything that wasn't already in a good state.

.NOTES
    Requires WinRM on targets and local admin rights.
    Does not enable BitLocker on unencrypted machines — use Enable-BitLockerWithPin
    on the local machine for that.
#>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory, ValueFromPipeline, ValueFromPipelineByPropertyName)]
        [string[]]$ComputerName,

        [PSCredential]$Credential
    )

    process {
        $invokeParams = @{ ComputerName = $ComputerName; ErrorAction = 'SilentlyContinue' }
        if ($Credential) { $invokeParams['Credential'] = $Credential }

        Invoke-Command @invokeParams -ScriptBlock {
            $vol = Get-BitLockerVolume -MountPoint $env:SystemDrive -ErrorAction SilentlyContinue
            $result = [pscustomobject]@{
                ComputerName     = $env:COMPUTERNAME
                VolumeStatus     = $vol.VolumeStatus
                ProtectionStatus = $vol.ProtectionStatus
                Action           = 'None'
                Error            = $null
            }

            if ($null -eq $vol) {
                $result.Action = 'NoVolumeFound'
                return $result
            }

            if ($vol.VolumeStatus -notmatch "FullyEncrypted|EncryptionInProgress") {
                $result.Action = 'NotEncrypted'
                return $result
            }

            if ($vol.ProtectionStatus -eq 'On') {
                $result.Action = 'AlreadyProtected'
                return $result
            }

            # Protection is suspended — try to resume
            try {
                Resume-BitLocker -MountPoint $env:SystemDrive -ErrorAction Stop | Out-Null
                $result.Action = 'Resumed'
            }
            catch {
                # ReAgent.xml can block re-enabling on some machines
                $reagent = "C:\Windows\System32\Recovery\ReAgent.xml"
                if (Test-Path $reagent) {
                    Remove-Item $reagent -Force -ErrorAction SilentlyContinue
                    try {
                        Resume-BitLocker -MountPoint $env:SystemDrive -ErrorAction Stop | Out-Null
                        $result.Action = 'ResumedAfterReAgentFix'
                    }
                    catch {
                        $result.Action = 'ResumeFailed'
                        $result.Error  = $_.Exception.Message
                    }
                } else {
                    $result.Action = 'ResumeFailed'
                    $result.Error  = $_.Exception.Message
                }
            }

            $result
        } | Select-Object ComputerName, VolumeStatus, ProtectionStatus, Action, Error
    }
}
