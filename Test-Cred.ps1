function Test-Cred {
<#
.SYNOPSIS
    Validates a PSCredential object against Active Directory via LDAP.

.DESCRIPTION
    Attempts a bind to the domain's LDAP root using the supplied credentials. Returns
    "Authenticated" if the bind succeeds and "Not authenticated" if it fails. Useful as
    a pre-flight check before running remote commands that require valid domain credentials,
    avoiding cryptic access-denied errors later in a script.

    If no credential is supplied, prompts interactively using the current user's domain
    and username as the default.

.PARAMETER Credentials
    A PSCredential object containing the domain account to validate.
    If omitted, Get-Credential is called interactively.

.OUTPUTS
    System.String — "Authenticated" or "Not authenticated".

.EXAMPLE
    $cred = Get-Credential
    Test-Cred -Credentials $cred
    Validates the credential and prints the result.

.EXAMPLE
    while ((Test-Cred $cred) -ne "Authenticated") { $cred = Get-Credential }
    Loop until valid credentials are entered — useful at the start of scripts that
    need domain access.

.NOTES
    Requires LDAP connectivity to a domain controller. Does not work in workgroup
    environments or against local accounts.
#>

    [CmdletBinding()]
    [OutputType([String])] 
       
    Param ( 
        [Parameter( 
            Mandatory = $false, 
            ValueFromPipeLine = $true, 
            ValueFromPipelineByPropertyName = $true
        )] 
        [Alias( 
            'PSCredential'
        )] 
        [ValidateNotNull()] 
        [System.Management.Automation.PSCredential]
        [System.Management.Automation.Credential()] 
        $Credentials
    )
    $Domain = $null
    $Root = $null
    $Username = $null
    $Password = $null
      
    If ($Credentials -eq $null) {
        Try {
            $Credentials = Get-Credential "$env:USERDOMAIN\$env:USERNAME" -ErrorAction Stop
        }
        Catch {
            $ErrorMsg = $_.Exception.Message
            Write-Warning "Failed to validate credentials: $ErrorMsg "
            Pause
            Break
        }
    }
      
    # Checking module
    Try {
        # Split username and password
        $Username = $credentials.username
        $Password = $credentials.GetNetworkCredential().password
  
        # Get Domain
        $Root = "LDAP://" + ([ADSI]'').distinguishedName
        $Domain = New-Object System.DirectoryServices.DirectoryEntry($Root, $UserName, $Password)
    }
    Catch {
        $_.Exception.Message
        Continue
    }
  
    If (!$domain) {
        Write-Warning "Something went wrong"
    }
    Else {
        If ($null -ne $domain.name) {
            return "Authenticated"
        }
        Else {
            return "Not authenticated"
        }
    }
}