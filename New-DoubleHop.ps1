function New-DoubleHop {
<#
.SYNOPSIS
    Registers a named PSSessionConfiguration on a remote computer to enable credential delegation.

.DESCRIPTION
    PowerShell remoting does not forward credentials by default — a session on Server A cannot
    authenticate to Server B using the connecting user's credentials (the "double-hop problem").
    This function works around this by registering a PSSessionConfiguration called 'DoubleHop'
    on the target machine. The configuration runs as the supplied credential, so any commands
    executed in that configuration can reach a second hop.

    After running this function, connect with:
        Enter-PSSession -ComputerName <name> -ConfigurationName DoubleHop -Credential $cred

    Validates credentials via Test-Cred before attempting the remote registration.
    Requires Test-Cred.ps1 to be in the same directory (dot-sourced automatically).

.PARAMETER Credential
    Domain credential with administrative rights on the target computer.
    Used both to authenticate the remote connection and as the RunAs identity for the
    registered session configuration.

.PARAMETER ComputerName
    The hostname or IP address of the computer to configure.

.EXAMPLE
    $cred = Get-Credential
    New-DoubleHop -Credential $cred -ComputerName "SERVER01"
    Registers the DoubleHop session configuration on SERVER01.

.EXAMPLE
    New-DoubleHop -Cred $cred -pc "SERVER01"
    Same as above using the parameter aliases.

.NOTES
    The registered configuration persists until explicitly removed with:
        Invoke-Command -ComputerName SERVER01 { Unregister-PSSessionConfiguration -Name DoubleHop }
    Requires PSRemoting to be enabled on the target (Enable-PSRemoting).
#>
    param (
        [Parameter(Mandatory = $true)]
        [alias("Cred")]
        [PSCredential]$Credential,
        [Parameter(Mandatory = $true)]
        [alias("pc")]
        [string]$ComputerName
    )
    Write-Output "Validating credentials"
    . .\Test-Cred.ps1
    while ((Test-Cred $Credential) -ne "Authenticated") {
        #loop credential prompt until authenticated
        Write-Output "You have entered invalid credentials or something else went wrong, error: $(Test-Cred $Credential)"
        $Credential = Get-Credential
    }
    Write-Output "Registering Powershell session named 'DoubleHop' on $Computername"
    Invoke-Command $ComputerName -Credential $Credential -ScriptBlock { Register-PSSessionConfiguration -Name DoubleHop -RunAsCredential $using:credential -ErrorAction SilentlyContinue -Warningaction SilentlyContinue }
}