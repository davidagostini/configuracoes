


# Ativar IIS via Linha de Comando


~~~code

pwsh -NoProfile -File "Configurar_HTTPS_Local_IIS.ps1"




$url = 'https://raw.githubusercontent.com/davidagostini/configuracoes/refs/heads/main/Configurar_HTTPS_Local_IIS.ps1'
$script = Join-Path $env:TEMP 'Configurar_HTTPS_Local_IIS.ps1'

Invoke-WebRequest -Uri $url -OutFile $script -ErrorAction Stop
powershell.exe -NoProfile -ExecutionPolicy Bypass -File $script



$url = 'https://raw.githubusercontent.com/davidagostini/configuracoes/refs/heads/main/Configurar-SQL-Local.ps1'
$script = Join-Path $env:TEMP 'Configurar-SQL-Local.ps1'

Invoke-WebRequest -Uri $url -OutFile $script -ErrorAction Stop
powershell.exe -NoProfile -ExecutionPolicy Bypass -File $script



$url = 'https://raw.githubusercontent.com/davidagostini/configuracoes/refs/heads/main/Configurar_HTTPS_Local_IIS.ps1'
$script = Join-Path $env:TEMP 'Configurar-SQL-Local.ps1'

Invoke-WebRequest -Uri $url -OutFile $script -ErrorAction Stop
powershell.exe -NoProfile -ExecutionPolicy Bypass -File $script


~~~
 
