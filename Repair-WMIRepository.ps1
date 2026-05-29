function Repair-WMIRepository {
<#
.SYNOPSIS
    Resets a corrupted WMI repository and optionally reinstalls the SCCM/ConfigMgr client.

.DESCRIPTION
    Performs a full WMI repair on the local machine:
      1. Stops the WMI service (winmgmt) and all dependents
      2. Re-registers all DLLs in system32\wbem
      3. Resets the WMI repository (winmgmt /resetrepository)
      4. Re-registers all MOF files
      5. Restarts the WMI service

    If -ManagementPoint and -CCMSetupPath are supplied, also reinstalls the
    ConfigMgr/SCCM client after the WMI repair completes.

    Must be run as Administrator on the local machine. For remote repair, wrap in
    Invoke-Command.

.PARAMETER ManagementPoint
    FQDN of the SCCM/ConfigMgr Management Point for client reinstallation.
    If not specified, the SCCM reinstall step is skipped.

.PARAMETER CCMSetupPath
    Path to ccmsetup.exe. Can be a local path or a UNC path.
    If not specified, the SCCM reinstall step is skipped.

.EXAMPLE
    Repair-WMIRepository
    Repairs WMI only. No SCCM reinstall.

.EXAMPLE
    Repair-WMIRepository -ManagementPoint "cm01.contoso.com" -CCMSetupPath "\\cm01\client\ccmsetup.exe"
    Repairs WMI then reinstalls the ConfigMgr client.

.EXAMPLE
    Invoke-Command -ComputerName "PC01" -FilePath .\Repair-WMIRepository.ps1
    Run remotely. Dot-source first or use -FilePath.

.NOTES
    Must run as Administrator.
    The WMI repository reset is disruptive — any WMI-dependent services will restart.
    Inspired by: https://blogs.technet.microsoft.com/fieldcoding/2018/10/10/resetting-wmi-repository-dos-and-donts/
#>
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [string]$ManagementPoint,
        [string]$CCMSetupPath
    )

    $doSCCM = $ManagementPoint -and $CCMSetupPath

    #region Inner helpers
    function Set-ServiceStartType {
        param([System.ServiceProcess.ServiceController]$Svc, [string]$StartupType)
        Set-Service -Name $Svc.Name -StartupType $StartupType
    }

    function Stop-ServiceAndDependents {
        param([System.ServiceProcess.ServiceController]$Svc)
        $deps = ($Svc.DependentServices | ForEach-Object { $_.DisplayName }) -join ', '
        Write-Host "Stopping $($Svc.DisplayName) and dependents ($deps)"
        $Svc.Stop()
        $Svc.WaitForStatus([System.ServiceProcess.ServiceControllerStatus]::Stopped)
        Write-Host "Stopped $($Svc.DisplayName)"
    }

    function Start-ServiceAndDependents {
        param([System.ServiceProcess.ServiceController]$Svc)
        Write-Host "Starting $($Svc.DisplayName)"
        if ($Svc.Status -ne [System.ServiceProcess.ServiceControllerStatus]::Running) {
            try { $Svc.Start(); $Svc.WaitForStatus([System.ServiceProcess.ServiceControllerStatus]::Running) }
            catch { }
        }
        Write-Host "Started $($Svc.DisplayName)"
        foreach ($dep in $Svc.DependentServices) {
            if ($dep.StartType -eq [System.ServiceProcess.ServiceStartMode]::Automatic) {
                Start-ServiceAndDependents $dep
            }
        }
    }

    function Register-DllFile { param([string]$Path); Write-Host "Registering $Path"; regsvr32.exe $Path /s }

    function Register-MofFile {
        param([System.IO.FileSystemInfo]$Item)
        $content = Get-Content $Item.FullName -Raw -ErrorAction SilentlyContinue
        if (@('uninstall','remove') | Where-Object { $Item.Name.ToLowerInvariant().Contains($_) }) {
            Write-Host "Skipping $($Item.Name)"; return
        }
        if ($content -match '#pragma (autorecover|deleteinstance|deleteclass)') {
            Write-Host "Skipping $($Item.Name)"; return
        }
        Write-Host "Registering $($Item.FullName)"
        mofcomp $Item.FullName
    }
    #endregion

    if (-not $PSCmdlet.ShouldProcess($env:COMPUTERNAME, "Reset WMI repository")) { return }

    Set-Location "$env:windir\system32\wbem"

    if ($doSCCM) {
        Write-Host "Uninstalling SCCM client"
        Start-Process -FilePath "C:\Windows\ccmsetup\ccmsetup.exe" -ArgumentList "/uninstall" -Wait

        Write-Host "Cleaning SCCM registry traces"
        Set-Location HKLM:
        'SOFTWARE\Microsoft\CCM','SOFTWARE\Microsoft\CCMSetup','SOFTWARE\Microsoft\SMS',
        'SOFTWARE\Microsoft\SystemCertificates\SMS' | ForEach-Object {
            Remove-Item $_ -Recurse -Force -ErrorAction SilentlyContinue
        }
        Set-Location C:
        "$env:windir\ccmsetup","$env:windir\CCM","$env:windir\smscfg.ini" | ForEach-Object {
            Remove-Item $_ -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    Write-Host "Cleaning legacy WMI repository backups"
    "Repository.001","Repository.old","Repository-old","Repository_old",
    "Repository.bad","Repository-bad","Repository_bad" | ForEach-Object {
        if (Test-Path ".\$_") { Remove-Item ".\$_" -Force -Recurse }
    }

    $wmisvc = Get-Service 'winmgmt'
    Set-ServiceStartType $wmisvc 'Disabled'
    Stop-ServiceAndDependents $wmisvc

    $wbemItems = Get-ChildItem "$env:windir\system32\wbem" -Recurse |
        Where-Object { $_.FullName -notmatch 'AutoRecover' }

    Write-Host "Re-registering DLLs"
    $wbemItems | Where-Object { $_.Extension -eq '.dll' } |
        ForEach-Object { Register-DllFile $_.FullName }

    Write-Host "Registering WMI provider server"
    wmiprvse /regserver

    Write-Host "Resetting WMI repository"
    winmgmt /resetrepository

    Set-ServiceStartType $wmisvc 'Automatic'
    Start-ServiceAndDependents $wmisvc

    Write-Host "Re-registering MOF files"
    $wbemItems | Where-Object { $_.Extension -in '.mof','.mfl' } |
        ForEach-Object { Register-MofFile $_ }

    if ($doSCCM) {
        Write-Host "Reinstalling SCCM client from $CCMSetupPath"
        $env:SEE_MASK_NOZONECHECKS = 1
        $installArgs = "SMSMP=$ManagementPoint SMSCACHEDIR=C:\ SMSCACHESIZE=10000 CCMLOGMAXSIZE=1000000 RESETKEYINFORMATION=TRUE SMSDIRECTORYLOOKUP=NOWINS"
        Start-Process -FilePath $CCMSetupPath -ArgumentList $installArgs
        do { Start-Sleep -Seconds 5 }
        while (Get-Process -Name ccmsetup -ErrorAction SilentlyContinue)
        Remove-Item -LiteralPath 'env:SEE_MASK_NOZONECHECKS' -ErrorAction SilentlyContinue
    }

    Write-Host "WMI repair complete. Please reboot."
}
