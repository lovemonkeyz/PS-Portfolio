function Set-BIOSWakeOnLan {
<#
.SYNOPSIS
    Remotely enables Wake-on-LAN in the BIOS of HP and Lenovo enterprise workstations.

.DESCRIPTION
    Connects to each target computer via Invoke-Command and applies the BIOS settings
    required for Wake-on-LAN to function, using each manufacturer's WMI interface:

      Lenovo — root\wmi Lenovo_SetBiosSetting: sets WakeOnLan to "Primary"
      HP      — root/hp/instrumentedBIOS HP_BIOSSettingInterface: disables S5 power
                savings and enables WoL boot, with model-specific handling for
                common workstation models (Z4 G4, Z420 and similar)
      Dell    — Requires the DellSMBIOS PowerShell module (install from Dell command
                line tools). This function reports Dell machines as requiring manual
                steps and includes the commands needed.

    Returns a per-machine result object showing what was changed and whether the
    BIOS accepted each change.

.PARAMETER ComputerName
    One or more target hostnames. Accepts pipeline input.

.PARAMETER BIOSPassword
    BIOS setup password, if one is set on the target machines. Passed as SecureString.
    If omitted, changes are attempted without a password.

.PARAMETER Credential
    Optional Windows credential for the Invoke-Command connection.

.EXAMPLE
    Set-BIOSWakeOnLan -ComputerName "WS01","WS02"
    Enable WoL BIOS settings on two machines with no BIOS password.

.EXAMPLE
    $biosPass = Read-Host "BIOS password" -AsSecureString
    Get-ADComputer -Filter * -SearchBase "OU=Desktops,DC=contoso,DC=com" |
        Select-Object -ExpandProperty Name |
        Set-BIOSWakeOnLan -BIOSPassword $biosPass
    Apply to all desktops from AD using a BIOS password.

.NOTES
    Requires WinRM on target machines.
    HP WMI interface is available on HP Elite/Z-series workstations.
    Lenovo WMI interface is available on ThinkStation/ThinkPad business models.
    Dell requires the DellSMBIOS module: Install-Module -Name DellBIOSProvider.
    BIOS changes take effect on next reboot.
#>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory, ValueFromPipeline, ValueFromPipelineByPropertyName)]
        [string[]]$ComputerName,

        [SecureString]$BIOSPassword,
        [PSCredential]$Credential
    )

    process {
        $invokeParams = @{ ComputerName = $ComputerName; ErrorAction = 'SilentlyContinue' }
        if ($Credential) { $invokeParams['Credential'] = $Credential }

        Invoke-Command @invokeParams -ScriptBlock {
            $pass     = $using:BIOSPassword
            $passText = if ($pass) { [System.Runtime.InteropServices.Marshal]::PtrToStringAuto(
                [System.Runtime.InteropServices.Marshal]::SecureStringToBSTR($pass)) } else { '' }

            $result = [pscustomobject]@{
                ComputerName = $env:COMPUTERNAME
                Manufacturer = $null
                Model        = $null
                Changes      = @()
                Errors       = @()
            }

            $cs   = Get-CimInstance -ClassName Win32_ComputerSystem
            $result.Manufacturer = $cs.Manufacturer
            $result.Model        = if ($cs.Manufacturer -eq 'LENOVO') { $cs.SystemFamily } else { $cs.Model }

            if ($cs.Manufacturer -eq 'LENOVO') {
                $bios   = Get-WmiObject -Class Lenovo_SetBiosSetting -Namespace root\wmi -ErrorAction Stop
                $pwState = (Get-CimInstance -Class Lenovo_BiosPasswordSettings -Namespace root\wmi).PasswordState
                $setting = if ($pwState -eq 0) { "WakeOnLan,Primary," } else { "WakeOnLan,Primary,$passText,ascii,us" }
                $rc = $bios.SetBiosSetting($setting).Return
                if ($rc -eq 'Success') {
                    $saveClass = Get-WmiObject -Class Lenovo_SaveBiosSettings -Namespace root\wmi
                    $saveArg   = if ($pwState -eq 0) { "," } else { "$passText,ascii,us" }
                    $saveRc    = $saveClass.SaveBiosSettings($saveArg).Return
                    $result.Changes += "WakeOnLan=Primary (save: $saveRc)"
                } else {
                    $result.Errors += "WakeOnLan change failed: $rc"
                }
            }
            elseif ($cs.Manufacturer -match 'HP|Hewlett-Packard') {
                $bios       = Get-WmiObject -Namespace root/hp/instrumentedBIOS -Class HP_BIOSSettingInterface -ErrorAction Stop
                $pwSet      = (Get-WmiObject -Namespace root\HP\InstrumentedBIOS -Class HP_BIOSSetting |
                    Where-Object Name -eq "Setup Password").IsSet
                $pw         = if ($pwSet -eq 1) { "<utf-16/>$passText" } else { '' }

                $settings = if ($cs.Model -match 'Z4 G4') {
                    @(
                        @{ Name = 'Wake on LAN Power-on Password Policy'; Value = 'Bypass Password' }
                        @{ Name = 'Wake on LAN';                          Value = 'Boot to Hard Drive' }
                        @{ Name = 'S5 Maximum Power Savings';             Value = 'Disable' }
                        @{ Name = 'PCI Express Power Management';         Value = 'Disable' }
                    )
                } else {
                    # Default settings for most HP workstations
                    @(
                        @{ Name = 'S5 Maximum Power Savings'; Value = 'Disable' }
                        @{ Name = 'S5 Wake on LAN';           Value = 'Enable' }
                    )
                }

                foreach ($s in $settings) {
                    $rc = $bios.SetBiosSetting($s.Name, $s.Value, $pw).return
                    if ($rc -eq 0) { $result.Changes += "$($s.Name)=$($s.Value)" }
                    else           { $result.Errors  += "$($s.Name) failed (rc=$rc)" }
                }
            }
            elseif ($cs.Manufacturer -match 'Dell') {
                $result.Errors += "Dell requires DellSMBIOS module. Run manually:"
                $result.Errors += "  Install-Module DellBIOSProvider"
                $result.Errors += "  Set-Item -Path DellSmbios:\PowerManagement\WakeOnLan -Value LanOnly"
                $result.Errors += "  Set-Item -Path DellSmbios:\PowerManagement\AutoOn    -Value Disabled"
            }
            else {
                $result.Errors += "Unsupported manufacturer: $($cs.Manufacturer)"
            }

            $result
        }
    }
}
