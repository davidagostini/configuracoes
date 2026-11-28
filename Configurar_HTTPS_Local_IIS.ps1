<#
.SYNOPSIS
  Configura o HTTPS do IIS local para o ambiente de desenvolvimento (Portal, TMS, WMS em https://localhost/...).

.DESCRIPTION
  Problema que resolve: o certificado do IIS e para o nome da maquina e nao para "localhost". Quando um app chama
  outro por https://localhost (SSO do GAM: TMS -> Portal), o .NET recusa o certificado (RemoteCertificateNameMismatch)
  e o GAM mostra GAM270 "Erro de acesso ao ... (Internal Server Error)".

  O que o script faz (idempotente, pode rodar de novo):
   1. Cria um certificado auto-assinado, valido por -Anos (padrao 20), com SAN: localhost, nome da maquina,
      nome completo (FQDN), 127.0.0.1, ::1, os IPv4 da maquina e -NomesExtras.
   2. Guarda no repositorio "WebHosting" (o do IIS) e confia nele em "Raiz Confiavel" (Chrome/Edge/.NET passam a aceitar).
   3. Liga o certificado ao http.sys na porta -Porta (443): troca o binding existente, mantendo o Application ID do IIS.
      Garante tambem que o site IIS escolhido tenha o binding HTTPS e esteja iniciado.
   4. Remove certificados antigos criados por este script (mesmo nome amigavel).
   5. Reinicia o IIS (iisreset) e confere o handshake TLS para cada nome (localhost, maquina, FQDN).

  Nao usa o modulo WebAdministration (que falha no PowerShell 7 por remoting). Roda no Windows PowerShell 5.1 e no 7.
  Exige Administrador (se nao estiver, o script se reabre elevado).

.PARAMETER Anos           Validade do certificado em anos (padrao 20).
.PARAMETER NomesExtras    Outros nomes DNS ou IPs para o SAN (ex.: 'dev.local','10.0.0.5').
.PARAMETER Porta          Porta HTTPS (padrao 443).
.PARAMETER NomeSite       Site IIS a configurar; por padrao usa Default Web Site ou o unico site existente.
.PARAMETER SemIPs         Nao inclui os IPs da maquina no SAN (so nomes + 127.0.0.1 + ::1).
.PARAMETER SemReiniciarIIS  Nao roda o iisreset no fim.
.PARAMETER Verificar      So mostra o estado atual (binding, certificados, handshake). Nao altera nada, nao exige Administrador.

.EXAMPLE
  pwsh -NoProfile -File .\Configurar_HTTPS_Local_IIS.ps1
.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File .\Configurar_HTTPS_Local_IIS.ps1 -Anos 10 -NomesExtras 'meuhost.local'
.EXAMPLE
  .\Configurar_HTTPS_Local_IIS.ps1 -Verificar

.NOTES
  Navegador Firefox usa repositorio proprio: importe o .cer (pasta %TEMP% ou Certificados > Raiz) ou ative
  security.enterprise_roots.enabled. Em outra maquina, rode o script la (nao copie o certificado: a chave e local).
  O Application ID padrao do IIS e {4dc3e181-e14b-4a21-b022-59fc669b0914}; se ja existir binding, o dele e mantido.
  Criado em 2026-11-15 (causa: GAM270 / RemoteCertificateNameMismatch no SSO TMS -> Portal local).
#>
[CmdletBinding()]
param(
    [int]$Anos = 20,
    [string[]]$NomesExtras = @(),
    [int]$Porta = 443,
    [string]$NomeSite = '',
    [switch]$SemIPs,
    [switch]$SemReiniciarIIS,
    [switch]$Verificar
)
$ErrorActionPreference = 'Stop'
$AppIdIIS = '{4dc3e181-e14b-4a21-b022-59fc669b0914}'
$Prefixo  = 'IIS local (Memphis)'

function Test-Admin {
    $p = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
    return $p.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Get-Binding([string]$ipport) {
    $txt = (& netsh http show sslcert ipport=$ipport 2>&1) | Out-String
    if ($txt -notmatch 'Certificate Hash') { return $null }
    [pscustomobject]@{
        Hash  = ([regex]::Match($txt, 'Certificate Hash\s*:\s*([0-9a-fA-F]{40})').Groups[1].Value).ToUpper()
        AppId = [regex]::Match($txt, 'Application ID\s*:\s*(\{[0-9a-fA-F-]+\})').Groups[1].Value
        Store = [regex]::Match($txt, 'Certificate Store Name\s*:\s*(\S+)').Groups[1].Value
    }
}

function Test-Handshake([string]$nome, [int]$porta) {
    $erros = $null; $cert = $null
    try {
        $c = New-Object Net.Sockets.TcpClient
        $c.Connect('127.0.0.1', $porta)
        $st = @{}
        $sb = { param($s, $x, $chain, $e) $st.e = $e; $st.t = $x.GetCertHashString().ToUpper(); $true }.GetNewClosure()
        $cb = [Net.Security.RemoteCertificateValidationCallback]$sb
        $s = New-Object Net.Security.SslStream($c.GetStream(), $false, $cb)
        $s.AuthenticateAsClient($nome)
        $erros = "$($st.e)"; $cert = [pscustomobject]@{ Thumbprint = $st.t }
        $s.Dispose(); $c.Close()
    } catch { return [pscustomobject]@{ Nome = $nome; Ok = $false; Detalhe = $_.Exception.Message; Thumbprint = $null } }
    [pscustomobject]@{ Nome = $nome; Ok = ($erros -eq 'None'); Detalhe = $erros; Thumbprint = $cert.Thumbprint }
}

$hostName = $env:COMPUTERNAME.ToLower()
$fqdn = try { [Net.Dns]::GetHostEntry('').HostName.ToLower() } catch { $hostName }
$nomesTeste = @('localhost', $hostName, $fqdn) | Select-Object -Unique

if ($Verificar) {
    Write-Host "== Estado atual (nada sera alterado) =="
    $dll = Join-Path $env:windir 'System32\inetsrv\Microsoft.Web.Administration.dll'
    if (Test-Path -LiteralPath $dll) {
        try {
            Add-Type -Path $dll
            $diagnosticoIIS = New-Object Microsoft.Web.Administration.ServerManager
            try {
                if ($diagnosticoIIS.Sites.Count -eq 0) { Write-Host 'Nenhum site IIS encontrado.' }
                foreach ($site in $diagnosticoIIS.Sites) {
                    Write-Host ("Site IIS: {0} - {1}" -f $site.Name, $site.State)
                    foreach ($binding in $site.Bindings) {
                        Write-Host ("  {0} {1}" -f $binding.Protocol, $binding.BindingInformation)
                    }
                }
            } finally { $diagnosticoIIS.Dispose() }
        } catch { Write-Warning "Nao foi possivel consultar os sites IIS: $($_.Exception.Message)" }
    } else { Write-Warning 'IIS ou biblioteca de administracao nao encontrados.' }
    foreach ($ip in "0.0.0.0:$Porta", "[::]:$Porta") {
        $b = Get-Binding $ip
        if ($b) { Write-Host ("binding {0}: hash {1} store {2} appid {3}" -f $ip, $b.Hash, $b.Store, $b.AppId) } else { Write-Host "binding ${ip}: (nenhum)" }
    }
    Write-Host "Certificados 'IIS local (Memphis)':"
    Get-ChildItem Cert:\LocalMachine\My, Cert:\LocalMachine\WebHosting, Cert:\LocalMachine\Root -ErrorAction SilentlyContinue |
        Where-Object { $_.FriendlyName -like "$Prefixo*" -or $_.FriendlyName -like 'IIS local 20 anos*' -or $_.FriendlyName -like 'IIS local localhost+*' } | ForEach-Object { "  {0} [{1}] {2} ate {3}" -f $_.Thumbprint, ($_.PSParentPath -replace '.*::',''), $_.FriendlyName, $_.NotAfter.ToString('yyyy-MM-dd') }
    $nomesTeste | ForEach-Object { Test-Handshake $_ $Porta } | Format-Table Nome, Ok, Detalhe, Thumbprint -AutoSize | Out-String | Write-Host
    return
}

if (-not (Test-Admin)) {
    Write-Host 'Reabrindo como Administrador...'
    $exe = (Get-Process -Id $PID).Path
    $argList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"", '-Anos', $Anos, '-Porta', $Porta)
    if ($NomeSite) { $argList += @('-NomeSite', "`"$NomeSite`"") }
    if ($NomesExtras.Count) { $argList += @('-NomesExtras', ($NomesExtras -join ',')) }
    if ($SemIPs) { $argList += '-SemIPs' }
    if ($SemReiniciarIIS) { $argList += '-SemReiniciarIIS' }
    Start-Process -FilePath $exe -ArgumentList $argList -Verb RunAs -Wait
    return
}

# Verificar IIS e escolher o site antes de alterar certificados ou bindings.
$iisAssembly = Join-Path $env:windir 'System32\inetsrv\Microsoft.Web.Administration.dll'
if (-not (Test-Path -LiteralPath $iisAssembly)) {
    throw 'IIS ou as ferramentas de administracao nao foram encontrados. Instale o IIS antes de executar.'
}
Add-Type -Path $iisAssembly
$iis = New-Object Microsoft.Web.Administration.ServerManager
try {
    $sites = @(foreach ($site in $iis.Sites) { $site })
    if ($NomeSite) {
        $siteAlvo = $sites | Where-Object { $_.Name -eq $NomeSite } | Select-Object -First 1
        if (-not $siteAlvo) { throw "Site IIS '$NomeSite' nao encontrado." }
    } else {
        $siteAlvo = $sites | Where-Object { $_.Name -eq 'Default Web Site' } | Select-Object -First 1
        if (-not $siteAlvo -and $sites.Count -eq 1) { $siteAlvo = $sites[0] }
        if (-not $siteAlvo) { throw 'Nao foi possivel escolher um site IIS. Informe -NomeSite com o nome desejado.' }
    }
    $NomeSite = $siteAlvo.Name
    $bindingEsperado = "*:${Porta}:"
    foreach ($site in $sites) {
        foreach ($binding in $site.Bindings) {
            if ($binding.Protocol -eq 'https' -and $binding.BindingInformation -eq $bindingEsperado -and $site.Name -ne $NomeSite) {
                throw "O binding HTTPS $bindingEsperado ja pertence ao site '$($site.Name)'. Escolha esse site com -NomeSite ou revise o conflito."
            }
        }
    }
    Write-Host "Site IIS selecionado: $NomeSite"
} finally {
    $iis.Dispose()
}

Write-Host "== 1/5 Certificado =="
$dns = @('localhost', $hostName, $fqdn) + ($NomesExtras | Where-Object { $_ -notmatch '^\d+\.\d+\.\d+\.\d+$' -and $_ -notmatch ':' }) | Select-Object -Unique
$ips = @('127.0.0.1', '::1') + ($NomesExtras | Where-Object { $_ -match '^\d+\.\d+\.\d+\.\d+$' })
if (-not $SemIPs) {
    $ips += (Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue | Where-Object { $_.IPAddress -notlike '169.254.*' -and $_.IPAddress -ne '127.0.0.1' }).IPAddress
}
$ips = $ips | Where-Object { $_ } | Select-Object -Unique
$san = '2.5.29.17={text}' + ((($dns | ForEach-Object { "DNS=$_" }) + ($ips | ForEach-Object { "IPAddress=$_" })) -join '&')
Write-Host ("SAN: " + (($dns + $ips) -join ', '))
$friendly = "$Prefixo - $Anos anos - $(Get-Date -Format 'yyyy-MM-dd')"
$cert = New-SelfSignedCertificate -Subject 'CN=localhost' -TextExtension $san -CertStoreLocation Cert:\LocalMachine\My `
    -NotAfter (Get-Date).AddYears($Anos) -KeyExportPolicy Exportable -KeyAlgorithm RSA -KeyLength 2048 -HashAlgorithm SHA256 -FriendlyName $friendly
$thumb = $cert.Thumbprint
Write-Host "Criado: $thumb (ate $($cert.NotAfter.ToString('yyyy-MM-dd')))"

Write-Host "== 2/5 WebHosting + Raiz Confiavel =="
Move-Item "Cert:\LocalMachine\My\$thumb" Cert:\LocalMachine\WebHosting
$cer = Join-Path $env:TEMP "iislocal-$thumb.cer"
Export-Certificate -Cert "Cert:\LocalMachine\WebHosting\$thumb" -FilePath $cer | Out-Null
Import-Certificate -FilePath $cer -CertStoreLocation Cert:\LocalMachine\Root | Out-Null
Write-Host "Arquivo publico do certificado (para Firefox/outras maquinas que precisem confiar): $cer"

Write-Host "== 3/5 Binding no http.sys (porta $Porta) =="
foreach ($ip in "0.0.0.0:$Porta", "[::]:$Porta") {
    $b = Get-Binding $ip
    if (-not $b -and $ip -like '[[]*') { continue }          # IPv6 so se ja existir
    $app = if ($b -and $b.AppId) { $b.AppId } else { $AppIdIIS }
    if ($b) { & netsh http delete sslcert ipport=$ip | Out-Null }
    $out = & netsh http add sslcert ipport=$ip certhash=$thumb appid=$app certstorename=WebHosting 2>&1 | Out-String
    if ($out -notmatch 'successfully') { throw "netsh add sslcert falhou em ${ip}: $out" }
    Write-Host "OK $ip (appid $app)"
}

Write-Host "== Site IIS e binding HTTPS =="
$iis = New-Object Microsoft.Web.Administration.ServerManager
try {
    $siteAlvo = $iis.Sites[$NomeSite]
    if (-not $siteAlvo) { throw "Site IIS '$NomeSite' nao esta mais disponivel." }
    $bindingEsperado = "*:${Porta}:"
    $bindingExistente = @($siteAlvo.Bindings | Where-Object {
        $_.Protocol -eq 'https' -and $_.BindingInformation -eq $bindingEsperado
    })
    if ($bindingExistente.Count -eq 0) {
        $siteAlvo.Bindings.Add($bindingEsperado, 'https') | Out-Null
        $iis.CommitChanges()
        Write-Host "Binding HTTPS $bindingEsperado criado no site '$NomeSite'."
    } else {
        Write-Host "Binding HTTPS $bindingEsperado ja existe no site '$NomeSite'."
    }
    if ($siteAlvo.State -ne [Microsoft.Web.Administration.ObjectState]::Started) {
        $siteAlvo.Start() | Out-Null
        Write-Host "Site '$NomeSite' iniciado."
    }
} finally {
    $iis.Dispose()
}

Write-Host "== 5/5 IIS e conferencia =="
if (-not $SemReiniciarIIS) { & iisreset | Out-Null; Start-Sleep -Seconds 3 }
$res = $nomesTeste | ForEach-Object { Test-Handshake $_ $Porta }
$res | Format-Table Nome, Ok, Detalhe, Thumbprint -AutoSize | Out-String | Write-Host
if (($res | Where-Object { -not $_.Ok -or $_.Thumbprint -ne $thumb }).Count -gt 0) {
    Write-Warning 'Alguma conferencia falhou (nome nao confere, certificado diferente ou IIS ainda subindo). Rode com -Verificar em alguns segundos.'
    exit 2
}
Write-Host "== 4/5 Limpeza de certificados antigos =="
Get-ChildItem Cert:\LocalMachine\My, Cert:\LocalMachine\WebHosting, Cert:\LocalMachine\Root |
    Where-Object { ($_.FriendlyName -like "$Prefixo*" -or $_.FriendlyName -like 'IIS local 20 anos*' -or $_.FriendlyName -like 'IIS local localhost+*') -and $_.Thumbprint -ne $thumb } |
    ForEach-Object { Write-Host "removendo $($_.Thumbprint) $($_.FriendlyName)"; Remove-Item $_.PSPath -Force }
Write-Host 'Pronto: https://localhost, https://<nome da maquina> e https://<FQDN> com certificado valido. Feche e reabra o navegador.'
