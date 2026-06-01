function Get-HostAddress {
<#
.SYNOPSIS
    Resolves a hostname to its IPv4 address via DNS.
#>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory, ValueFromPipeline, ValueFromPipelineByPropertyName)]
        [Alias("ComputerName")]
        [string]$HostName
    )

    $address = Resolve-DnsName $HostName -ErrorAction Ignore -Type A |
        Select-Object -ExpandProperty IPAddress

    if ($address) { return $address }
    else           { Write-Error -ErrorAction Stop "Failed to resolve IP for $HostName" }
}
