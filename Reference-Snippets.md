# PowerShell Reference Snippets

Quick patterns and one-liners worth remembering. Each covers a technique that isn't obvious or is easy to forget.

---

## Capture Exit Code from Start-Process

The `-PassThru` flag returns the process object, but `.ExitCode` is only populated after the process exits.
For processes that don't expose it cleanly, use reflection:

```powershell
$proc = Start-Process -FilePath "C:\Temp\MyApp.exe" -ArgumentList "/silent" -Wait -PassThru -WindowStyle Hidden
$proc.HasExited  # should be $true after -Wait
$exitCode = $proc.GetType().GetField('exitCode', 'NonPublic, Instance').GetValue($proc)
Write-Output "Exit code: $exitCode"
```

> Source: `Capture-ExitCode.ps1` (originally used with ACUConfig.exe for Intel AMT)

---

## Get PC Owner/Manager from AD (via ManagedBy)

AD computer objects have a `ManagedBy` attribute that holds the user's DN.
This resolves it to a readable SamAccountName:

```powershell
Get-ADComputer -Identity "COMPUTERNAME" -Properties ManagedBy | Select-Object Name, @{
    N = 'Manager'
    E = { (Get-ADUser ($_.ManagedBy)).SamAccountName }
}

# Or in bulk from a list:
Get-Content C:\pclist.txt | ForEach-Object {
    Get-ADComputer -Identity $_ -Properties ManagedBy | Select-Object Name, @{
        N = 'Manager'
        E = { (Get-ADUser ($_.ManagedBy)).SamAccountName }
    }
}
```

> Source: `GetPCManager.ps1`

---

## Query Windows Event Log with FilterHashtable

`Get-WinEvent` with `-FilterHashtable` is significantly faster than `Get-EventLog` (uses ETW indexing).

```powershell
$eventIDs = 4733, 4732   # Security group member removed/added

Get-WinEvent -ComputerName "HOSTNAME" -MaxEvents 50 -ErrorAction SilentlyContinue -FilterHashtable @{
    StartTime    = ((Get-Date).AddDays(-1)).Date
    LogName      = 'Security'
    ProviderName = 'Microsoft-Windows-Security-Auditing'
    ID           = $eventIDs
} | Select-Object MachineName,
    @{ N = "TimeCreated"; E = { $_.TimeCreated.ToString("yyyy-MM-dd HH:mm:ss:ffffff") } },
    @{ N = "Message";     E = { ($_.Message -split '\n')[0] } } |
  Sort-Object TimeCreated
```

> Source: `Get-EventLogSample.ps1`

---

## Connect to VMware vCenter (PowerCLI)

```powershell
# Requires: Install-Module VMware.PowerCLI
Connect-VIServer vcenter.yourdomain.com -Credential (Get-Credential)
```

> Source: `Connect-UbiVCenter.ps1`

---

## Set PowerShell Web Proxy for the Session

Useful when running scripts behind a corporate proxy that isn't picked up automatically:

```powershell
$proxy = 'proxy.yourdomain.com:3128'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
[System.Net.WebRequest]::DefaultWebProxy = New-Object System.Net.WebProxy($proxy)
[System.Net.WebRequest]::DefaultWebProxy.Credentials = [System.Net.CredentialCache]::DefaultNetworkCredentials
[System.Net.WebRequest]::DefaultWebProxy.BypassProxyOnLocal = $true
```

> Source: `Set-PSProxy.ps1`

---

## Bulk Create Registry Keys from CSV Structure

Instead of writing individual `New-ItemProperty` calls, use `ConvertFrom-Csv | Set-ItemProperty`:

```powershell
$key = 'HKLM:\SYSTEM\YourCompany\AssetTag'
if (-not (Test-Path $key)) { New-Item -Path $key -Force | Out-Null }

'Name,Value,Type
DOMAIN,,STRING
REGION,,STRING
MACHINETYPE,,STRING
ENVIRONMENT,,STRING' | ConvertFrom-Csv | ForEach-Object {
    Set-ItemProperty -Path $key -Name $_.Name -Value $_.Value
}
```

> Source: `MakeRegistryKeys-Sample.ps1` (originally for Ubisoft GNS asset tagging)

---

## Intel AMT — Check AMT Status with meshcmd

`meshcmd` is a cross-platform tool from MeshCentral for querying Intel ME/AMT:

```powershell
# Check AMT status on local machine
& "C:\Tools\meshcmd.exe" amtinfo

# Output includes: AMT version, provisioning state, network settings
# "Not Supported" = no AMT hardware or ME firmware issue
# "In-Provisioning" or "Post-Provisioning" = AMT is active
```

> Source: `Lab-AMT-Powershell.ps1`

---

## Resolve Hostname from AD ManagedBy (DN to username)

When iterating `Get-ADComputer`, the `ManagedBy` property returns a full Distinguished Name like
`CN=John Doe,OU=Users,DC=domain,DC=com`. Extract just the CN name with a regex:

```powershell
$manager = $computer.ManagedBy -replace 'CN=(.+?),(?:OU|DC)=.+', '$1'
```

---

## Wrap a .PS1 as a Self-Contained .BAT

Useful for distributing a PS script to users who can't run .ps1 directly:

```powershell
function Convert-PowerShellToBatch {
    param([string][Alias("FullName")]$Path)
    $encoded = [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes(
        (Get-Content -Path $Path -Raw -Encoding UTF8)
    ))
    $newPath = [Io.Path]::ChangeExtension($Path, ".bat")
    "@echo off`npowershell.exe -NoExit -encodedCommand $encoded" | Set-Content -Path $newPath -Encoding Ascii
}

# Usage:
Convert-PowerShellToBatch -Path "C:\MyScript.ps1"   # creates MyScript.bat
# Or pipe from Get-ChildItem:
Get-ChildItem *.ps1 | Convert-PowerShellToBatch
```

> Source: `Convert-PowerShellToBatch.ps1` (already in PS-Portfolio — duplicated here for reference)
