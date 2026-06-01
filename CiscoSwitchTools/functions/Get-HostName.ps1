function Get-HostName {
<#
.SYNOPSIS
    Resolves an IP address to its hostname via reverse DNS.
#>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory, ValueFromPipeline, ValueFromPipelineByPropertyName)]
        [Alias("IP")]
        [string]$HostAddress
    )

    $result = Resolve-DnsName $HostAddress -ErrorAction Ignore -Type PTR
    if ($result) { return $result | Select-Object -ExpandProperty NameHost }
    else          { Write-Error -ErrorAction Stop "Failed to resolve hostname for $HostAddress" }
}
