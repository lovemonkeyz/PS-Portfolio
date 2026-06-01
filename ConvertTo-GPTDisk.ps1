function ConvertTo-GPTDisk {
<#
.SYNOPSIS
    Converts MBR boot disks to GPT and configures BIOS for UEFI + Secure Boot on
    HP and Lenovo workstations. Designed for Windows 11 readiness preparation.

.DESCRIPTION
    Runs remotely via Invoke-Command on each target computer and performs:
      1. Checks if the boot disk is already GPT — skips conversion if so.
      2. Suspends BitLocker for one reboot cycle.
      3. Validates the conversion with mbr2gpt /validate /allowfullOS.
      4. Converts with MBR2GPT /convert /allowfullOS.
      5. Verifies success by reading C:\Windows\setupact.log.
      6. Configures BIOS via manufacturer WMI (HP/Lenovo) to enable UEFI boot,
         disable CSM/Legacy Support, enable Secure Boot, and enable PXE/network boot.

    Dell machines are flagged for manual BIOS configuration — the DellSMBIOS module
    is required for scripted Dell BIOS changes and must be staged separately.

    Returns a result object per machine showing each step's outcome.

.PARAMETER ComputerName
    One or more target hostnames. Accepts pipeline input.

.PARAMETER BIOSPassword
    BIOS setup password as a SecureString, if configured on the machines.

.PARAMETER Credential
    Optional Windows credential for the Invoke-Command connection.

.EXAMPLE
    ConvertTo-GPTDisk -ComputerName "WS01","WS02"
    Convert and reconfigure two machines with no BIOS password.

.EXAMPLE
    $biosPass = Read-Host "BIOS password" -AsSecureString
    Get-ADComputer -Filter * -SearchBase "OU=Desktops,DC=contoso,DC=com" |
        Select-Object -ExpandProperty Name |
        ConvertTo-GPTDisk -BIOSPassword $biosPass -Credential $adminCred |
        Export-Csv .\GPTResults.csv -NoTypeInformation
    Convert all desktops in an OU and export results.

.NOTES
    Requires WinRM on targets and local admin rights.
    mbr2gpt.exe is built into Windows 10/11 — no additional tools needed.
    BIOS changes and the conversion take effect fully on next reboot.
    After running, reboot machines and confirm Secure Boot is active.
    Dell BIOS config requires: Install-Module DellBIOSProvider on each target.
#>
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory, ValueFromPipeline, ValueFromPipelineByPropertyName)]
        [string[]]$ComputerName,

        [SecureString]$BIOSPassword,
        [PSCredential]$Credential
    )

    process {
        $invokeParams = @{ ComputerName = $ComputerName; ErrorAction = 'SilentlyContinue' }
        if ($Credential) { $invokeParams['Credential'] = $Credential }

        if (-not $PSCmdlet.ShouldProcess($ComputerName, "Convert MBR to GPT and configure BIOS")) { return }

        Invoke-Command @invokeParams -ScriptBlock {
            $pass     = $using:BIOSPassword
            $passText = if ($pass) { [System.Runtime.InteropServices.Marshal]::PtrToStringAuto(
                [System.Runtime.InteropServices.Marshal]::SecureStringToBSTR($pass)) } else { '' }

            $result = [pscustomobject]@{
                ComputerName  = $env:COMPUTERNAME
                Manufacturer  = $null
                DiskStyle     = $null
                Converted     = $false
                BIOSConfigured = $false
                Errors        = [System.Collections.Generic.List[string]]::new()
            }

            $cs = Get-CimInstance -ClassName Win32_ComputerSystem
            $result.Manufacturer = $cs.Manufacturer

            # Find boot disk partition style
            $bootDiskNumber = (Get-Partition -DriveLetter ($env:SystemDrive.TrimEnd(':'))).DiskNumber
            $bootDisk       = Get-Disk -Number $bootDiskNumber
            $result.DiskStyle = $bootDisk.PartitionStyle

            if ($bootDisk.PartitionStyle -eq 'GPT') {
                $result.Converted = $true  # Already GPT
            } elseif ($bootDisk.PartitionStyle -eq 'MBR') {
                if ($cs.Manufacturer -eq 'Dell') {
                    $result.Errors.Add("Dell detected — mbr2gpt conversion can proceed but BIOS changes require DellBIOSProvider module.")
                }

                # Suspend BitLocker for one reboot
                $blVol = Get-BitLockerVolume | Where-Object { $_.VolumeType -eq 'OperatingSystem' }
                if ($blVol.ProtectionStatus -eq 'On') {
                    Suspend-BitLocker -MountPoint $blVol.MountPoint -RebootCount 1 | Out-Null
                }

                # Validate
                $validation = mbr2gpt /validate /allowfullOS 2>&1
                if ($validation -match 'Validation completed successfully') {
                    # Convert
                    MBR2GPT /convert /allowfullOS | Out-Null
                    $log = Get-Content 'C:\Windows\setupact.log' -ErrorAction SilentlyContinue
                    if ($log | Select-String 'MBR2GPT: Conversion completed successfully') {
                        $result.Converted = $true
                    } else {
                        $result.Errors.Add("Conversion ran but success string not found in setupact.log. Check C:\Windows\setuperr.log")
                    }
                } else {
                    $result.Errors.Add("MBR2GPT validation failed. Check C:\Windows\setuperr.log for details.")
                }
            }

            # Configure BIOS (only if conversion succeeded or disk was already GPT)
            if ($result.Converted) {
                if ($cs.Manufacturer -eq 'LENOVO') {
                    try {
                        $bios    = Get-WmiObject -Class Lenovo_SetBiosSetting -Namespace root\wmi
                        $pwState = (Get-CimInstance -Class Lenovo_BiosPasswordSettings -Namespace root\wmi).PasswordState
                        $pw      = if ($pwState -ne 0) { ",$passText,ascii,us" } else { "," }
                        $changes = @(
                            "PXE IPV4 network stack,Enabled$pw"
                            "CSM,Disabled$pw"
                            "Network,UEFI$pw"
                            "Boot Mode,UEFI Only$pw"
                            "Boot Priority,UEFI First$pw"
                            "Secure Boot,Enabled$pw"
                        )
                        $allOk = $true
                        foreach ($c in $changes) { if ($bios.SetBiosSetting($c).Return -ne 'Success') { $allOk = $false } }
                        if ($allOk) {
                            $saveArg = if ($pwState -ne 0) { "$passText,ascii,us" } else { "," }
                            (Get-WmiObject -Class Lenovo_SaveBiosSettings -Namespace root\wmi).SaveBiosSettings($saveArg) | Out-Null
                            $result.BIOSConfigured = $true
                        } else {
                            $result.Errors.Add("One or more Lenovo BIOS changes failed.")
                        }
                    } catch { $result.Errors.Add("Lenovo BIOS WMI error: $($_.Exception.Message)") }
                }
                elseif ($cs.Manufacturer -match 'HP|Hewlett-Packard') {
                    try {
                        $bios  = Get-WmiObject -Namespace root/hp/instrumentedBIOS -Class HP_BIOSSettingInterface
                        $pwSet = (Get-WmiObject -Namespace root\HP\InstrumentedBIOS -Class HP_BIOSSetting |
                            Where-Object Name -eq 'Setup Password').IsSet
                        $pw    = if ($pwSet -eq 1) { "<utf-16/>$passText" } else { '' }
                        $settings = @(
                            @{ N = 'Network (PXE) Boot';                         V = 'Enable' }
                            @{ N = 'Configure Legacy Support and Secure Boot';   V = 'Legacy Support Disable and Secure Boot Enable' }
                        )
                        $allOk = $true
                        foreach ($s in $settings) { if ($bios.SetBiosSetting($s.N, $s.V, $pw).return -ne 0) { $allOk = $false } }
                        $result.BIOSConfigured = $allOk
                        if (-not $allOk) { $result.Errors.Add("One or more HP BIOS changes failed.") }
                    } catch { $result.Errors.Add("HP BIOS WMI error: $($_.Exception.Message)") }
                }
                elseif ($cs.Manufacturer -match 'Dell') {
                    $result.Errors.Add("Dell BIOS config requires DellBIOSProvider module. Install and run:")
                    $result.Errors.Add("  Set-Item -Path DellSmbios:\BootSequence\BootList -Value uefi")
                    $result.Errors.Add("  Set-Item -Path DellSmbios:\SecureBoot\SecureBoot -Value Enabled")
                }
            }

            $result
        }
    }
}
