function New-DoubleHop {
    param (
        [Parameter(Mandatory = $true)]
        [alias("Cred")]
        [PSCredential]$Credential = $(throw "Credentials are required. I would suggest running '`$cred = Get-Credential' and supplying it with -credential = `$cred"),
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