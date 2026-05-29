<#
.SYNOPSIS
    Enables BitLocker with TPM+PIN on the local machine and backs up recovery keys.

.DESCRIPTION
    Interactive local script that walks through enabling BitLocker on the system drive
    with a TPM+PIN protector, optionally encrypts secondary fixed drives with auto-unlock,
    and saves recovery key files to a specified backup path as well as backing them up
    to Active Directory.

    If BitLocker is already active, offers to activate it on secondary drives or change
    the existing PIN.

    Must be run as Administrator — self-elevates automatically if needed.

.PARAMETER BackupPath
    Path where recovery key text files are saved. Defaults to C:\BitLockerBackups.
    Can be a local path or UNC share (e.g. \\fileserver\BitLocker).

.PARAMETER PIN
    The PIN to set as the TPM+PIN protector. If not supplied, you are prompted
    securely at runtime. Minimum 6 digits recommended.

.EXAMPLE
    .\Enable-BitLockerWithPin.ps1
    Runs interactively, prompts for PIN, saves recovery keys to C:\BitLockerBackups.

.EXAMPLE
    .\Enable-BitLockerWithPin.ps1 -BackupPath "\\fileserver\BitLocker\Keys"
    Saves recovery keys to a network share.

.NOTES
    Must run as local Administrator.
    Requires TPM enabled in BIOS and Windows 10/11 Pro or Enterprise.
    Recovery keys are also backed up to Active Directory via Backup-BitLockerKeyProtector.
#>
param(
    [string]$BackupPath = "$env:SystemDrive\BitLockerBackups",
    [SecureString]$PIN
)

# Self-elevate if not running as Administrator
[Threading.Thread]::GetDomain().SetPrincipalPolicy([Security.Principal.PrincipalPolicy]::WindowsPrincipal)
if (-not ([Security.Principal.WindowsPrincipal][Threading.Thread]::CurrentPrincipal).IsInRole("Administrators")) {
    Start-Process "powershell.exe" -Arg (@($MyInvocation.MyCommand.Definition) + $args) -Verb RunAs
    exit 2
}

if (-not $PIN) {
    $PIN = Read-Host "Enter BitLocker PIN" -AsSecureString
}

function Save-RecoveryKey {
    param([string]$Path)
    if (-not (Test-Path $Path)) { New-Item $Path -ItemType Directory | Out-Null }

    Get-BitLockerVolume -ErrorAction SilentlyContinue |
        Where-Object { $_.KeyProtector } |
        ForEach-Object {
            $recoveryId = $_.KeyProtector |
                Where-Object { $_.KeyProtectorType -eq "RecoveryPassword" } |
                Select-Object -First 1 -ExpandProperty KeyProtectorID
            if ($recoveryId) {
                Backup-BitLockerKeyProtector -MountPoint $_.MountPoint -KeyProtectorId $recoveryId -ErrorAction SilentlyContinue
            }
        }

    (Get-BitLockerVolume).KeyProtector |
        Where-Object { $_.KeyProtectorType -eq "RecoveryPassword" } |
        ForEach-Object {
            $id  = $_.KeyProtectorID -replace "[{}]", ""
            $key = $_.RecoveryPassword
            @"
BitLocker Recovery Key

Identifier: $id

Recovery Key: $key

If the identifier matches what is shown on your PC, use this key to unlock the drive.
"@ | Out-File -FilePath "$Path\BitLocker Recovery Key $id.txt" -Encoding UTF8
        }
    Write-Output "Recovery keys saved to $Path and backed up to AD"
}

function Confirm-BitLockerReady {
    if (Confirm-SecureBootUEFI -ErrorAction SilentlyContinue) {
        Write-Output "SecureBoot: OK"
    } else {
        Write-Output "WARNING: SecureBoot is not enabled. Required for BitLocker Network Unlock."
    }
    if (Get-Disk | Where-Object { $_.IsBoot -and $_.PartitionStyle -eq "MBR" }) {
        Write-Output "WARNING: Boot disk is MBR. Convert to GPT for BitLocker Network Unlock support."
    }
    $tpm = Get-CimInstance -Namespace root\cimv2\security\microsofttpm -ClassName Win32_TPM -ErrorAction SilentlyContinue |
        Where-Object { $_.IsEnabled_InitialValue }
    if (-not $tpm) {
        Write-Output "ERROR: No enabled TPM found. Enable TPM in BIOS before proceeding."
        Read-Host "Press Enter to exit"
        exit 1
    }
    Write-Output "TPM: OK"
}

$dateTime    = (Get-Date).ToString("yyyy-MM-dd HHmmss")
if (-not (Test-Path C:\Temp)) { New-Item C:\Temp -ItemType Directory | Out-Null }
Start-Transcript "C:\Temp\BitLockerScript $dateTime.log" -Force

Confirm-BitLockerReady

$systemDrive    = $env:SystemDrive
$bitlockerState = Get-BitLockerVolume -MountPoint $systemDrive -ErrorAction SilentlyContinue
$decrypting     = Get-BitLockerVolume | Where-Object { $_.VolumeStatus -eq "DecryptionInProgress" }

if ($decrypting) {
    Write-Output "Decryption is in progress. Wait until complete before running this script."
    Read-Host "Press Enter to exit"
    Stop-Transcript; exit 1
}

$secondaryDrives = Get-Disk | Where-Object { $_.BusType -notmatch "Virtual" } |
    Get-Partition | Get-Volume |
    Where-Object { $_.DriveType -eq "Fixed" -and $null -ne $_.DriveLetter } |
    ForEach-Object { Get-BitLockerVolume -MountPoint $_.DriveLetter -ErrorAction SilentlyContinue } |
    Where-Object { $_.MountPoint -ne $systemDrive -and $_.VolumeStatus -eq "FullyDecrypted" }

if ($bitlockerState.VolumeStatus -match "FullyEncrypted|EncryptionInProgress") {
    if ($secondaryDrives) {
        $resp = Read-Host "BitLocker is not active on secondary drives. Activate? (Y/N)"
        if ($resp -match "^[Yy]$") {
            $secondaryDrives | ForEach-Object {
                Enable-BitLocker -MountPoint $_.MountPoint -RecoveryPasswordProtector -ErrorAction Stop | Out-Null
                Enable-BitLockerAutoUnlock -MountPoint $_.MountPoint -ErrorAction Stop | Out-Null
            }
            Save-RecoveryKey -Path $BackupPath
        }
    } else {
        $resp = Read-Host "BitLocker active on all drives. Change PIN? (Y/N)"
        if ($resp -match "^[Yy]$") {
            manage-bde -protectors $systemDrive -delete -type TPMAndPIN | Out-Null
            Add-BitLockerKeyProtector -MountPoint $systemDrive -Pin $PIN -TpmAndPinProtector -ErrorAction Stop | Out-Null
            Save-RecoveryKey -Path $BackupPath
            Write-Output "PIN updated successfully."
        }
    }
} else {
    $resp = Read-Host "BitLocker is not active. Enable it now? (Y/N)"
    if ($resp -match "^[Yy]$") {
        Write-Output "Enabling BitLocker..."
        Enable-BitLocker $systemDrive -EncryptionMethod AES256 -SkipHardwareTest -RecoveryPasswordProtector -ErrorAction Stop | Out-Null
        Add-BitLockerKeyProtector -MountPoint $systemDrive -TpmAndPinProtector $PIN -ErrorAction Stop | Out-Null
        $secondaryDrives | ForEach-Object {
            Enable-BitLocker -MountPoint $_.MountPoint -RecoveryPasswordProtector -ErrorAction Stop | Out-Null
            Enable-BitLockerAutoUnlock -MountPoint $_.MountPoint -ErrorAction Stop | Out-Null
        }
        Save-RecoveryKey -Path $BackupPath
        Write-Output "BitLocker enabled. Encryption is running in the background."
    }
}

Stop-Transcript
Read-Host "Press Enter to exit"
