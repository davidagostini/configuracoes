<#
.SYNOPSIS
Automatiza as etapas locais descritas em sql.md.
.DESCRIPTION
Cria um certificado para o nome do computador e copia automaticamente a sua
parte publica para as Autoridades de Certificacao Raiz Confiaveis. Adiciona
uma regra para TCP 1433 nos perfis Domain, Private e Public e aplica o valor
ForcedPhysicalSectorSizeInBytes do guia. O ajuste exige reinicio do Windows.
Nao instala SQL Server, nao vincula o certificado a uma instancia e nao
modifica automaticamente strings de conexao em aplicacoes.
.PARAMETER SemAjusteNVMe
Ignora o ajuste de registro stornvme.
#>
[CmdletBinding()]
param(
    [switch]$SemAjusteNVMe,
    [int]$ValidadeAnos = 60
)

$ErrorActionPreference = 'Stop'
$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    throw 'Abra o PowerShell como administrador antes de executar este arquivo.'
}
if ($ValidadeAnos -lt 1 -or $ValidadeAnos -gt 60) {
    throw 'ValidadeAnos deve estar entre 1 e 60.'
}

$nome = $env:COMPUTERNAME
$fqdn = try { [System.Net.Dns]::GetHostEntry($nome).HostName } catch { $nome }
$dns = @($nome, $fqdn) | Where-Object { $_ } | Select-Object -Unique
$friendlyName = "SQL local - $nome"
$cert = Get-ChildItem Cert:\LocalMachine\My | Where-Object {
    $_.FriendlyName -eq $friendlyName -and $_.HasPrivateKey -and
    $_.NotAfter -gt (Get-Date).AddYears($ValidadeAnos).AddDays(-30)
} | Sort-Object NotAfter -Descending | Select-Object -First 1

if (-not $cert) {
    $cert = New-SelfSignedCertificate -DnsName $dns `
        -CertStoreLocation 'Cert:\LocalMachine\My' `
        -Provider 'Microsoft RSA SChannel Cryptographic Provider' `
        -KeySpec KeyExchange -KeyAlgorithm RSA -KeyLength 2048 `
        -HashAlgorithm SHA256 -NotAfter (Get-Date).AddYears($ValidadeAnos) `
        -FriendlyName $friendlyName
    Write-Host "Certificado criado: $($cert.Thumbprint)"
} else {
    Write-Host "Certificado existente reutilizado: $($cert.Thumbprint)"
}

$rootPath = "Cert:\LocalMachine\Root\$($cert.Thumbprint)"
if (-not (Test-Path -LiteralPath $rootPath)) {
    $publicFile = Join-Path $env:TEMP ("sql-publico-{0}.cer" -f [guid]::NewGuid())
    try {
        Export-Certificate -Cert $cert -FilePath $publicFile | Out-Null
        Import-Certificate -FilePath $publicFile -CertStoreLocation 'Cert:\LocalMachine\Root' | Out-Null
    } finally {
        Remove-Item -LiteralPath $publicFile -Force -ErrorAction SilentlyContinue
    }
}
if (-not (Test-Path -LiteralPath $rootPath)) { throw 'Nao foi possivel confirmar o certificado na loja Root.' }
Write-Host 'Certificado publico presente na raiz confiavel local.'

$ruleName = 'Assistente SQL Server TCP 1433'
if (-not (Get-NetFirewallRule -Name $ruleName -ErrorAction SilentlyContinue)) {
    New-NetFirewallRule -Name $ruleName -DisplayName $ruleName -Direction Inbound `
        -Protocol TCP -LocalPort 1433 -Action Allow -Profile Domain,Private,Public | Out-Null
} else {
    Set-NetFirewallRule -Name $ruleName -Enabled True -Direction Inbound -Action Allow -Profile Domain,Private,Public | Out-Null
    Get-NetFirewallRule -Name $ruleName | Get-NetFirewallPortFilter | Set-NetFirewallPortFilter -Protocol TCP -LocalPort 1433 | Out-Null
}
Write-Host 'Regra de firewall TCP 1433 presente para perfis Domain, Private e Public.'

if (-not $SemAjusteNVMe) {
    $key = 'HKLM:\SYSTEM\CurrentControlSet\Services\stornvme\Parameters\Device'
    New-Item -Path $key -Force | Out-Null
    New-ItemProperty -Path $key -Name 'ForcedPhysicalSectorSizeInBytes' `
        -PropertyType MultiString -Value '* 4095' -Force | Out-Null
    Write-Warning 'Ajuste stornvme aplicado. Reinicie o Windows para que entre em vigor.'
} else {
    Write-Host 'Registro stornvme nao alterado porque -SemAjusteNVMe foi informado.'
}

Write-Warning 'Este arquivo nao vincula o certificado ao SQL Server nem distribui confianca a outros computadores.'
Write-Host 'Para o SQL usar o certificado, ainda e preciso configurar a instancia e a permissao da chave privada.'
Write-Host "Exemplo do guia para configurar no cliente: $nome;TrustServerCertificate=yes"
