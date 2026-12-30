# Ambiente de desenvolvimento para Windows Server 2025 e Windows 11

Use [AmbienteDev.ps1](AmbienteDev.ps1) em um Windows x64 limpo de laboratório, com internet e uma conta administrativa local. A base recebe o IIS e os programas. Cada cópia ganha nome, SQL Server Developer e certificados próprios. A máquina definitiva também pode ser instalada do zero.

## Comando para cada clone

Depois de preparar a imagem e criar a cópia conforme as instruções abaixo, abra **Windows PowerShell 5.1 x64 como administrador** no clone. Troque `DEV01` pelo nome definitivo, exclusivo na rede. Salve os trabalhos abertos antes de autorizar reinícios.

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "C:\Program Files\DevServer2025\AmbienteDev.ps1" -Mode Clone -NewName DEV01 -AutoRestart
```

O kit exige grupo de trabalho e UUID SMBIOS diferente da origem registrada. Confira na tela se está na cópia. Use 2 a 15 letras, dígitos ou hífens, sem hífen nas pontas e com pelo menos uma letra. Ele aplica o nome, reinicia se necessário, retoma no próximo login do mesmo administrador, instala a instância padrão se ausente e configura HTTPS e SQL TLS. Reserve tempo para o download do SQL. A base não guarda a mídia do motor. O nome de exibição no Proxmox deve ser ajustado separadamente.

Depois do último login, confira os resultados com `-Mode Verify`. Se mudou de perfil, execute `-Mode Assistants` no novo perfil administrativo para os aplicativos por usuário e repita a conferência.

## Antes de começar

1. Faça backup independente. Baixe os dois arquivos de uma revisão conhecida deste repositório. Revise o script e compare `Get-FileHash .\AmbienteDev.ps1` com a origem de confiança. Use um diretório local protegido. Nenhuma senha deve ir no comando, Git, logs ou guia.
2. Use Windows Server 2025 **Desktop Experience** ou Windows 11 com IIS disponível. Não use em controlador de domínio ou servidor de produção. Confira as licenças de desenvolvimento. Os modos de instalação aceitam os termos dos pacotes em modo silencioso. WinGet e acesso ao Chocolatey Community e aos fornecedores são necessários.
3. Use o Windows PowerShell do sistema, não o PowerShell 7 nem SYSTEM. Os exemplos com `Bypass` só afetam o processo iniciado. Sem parâmetros o script mostra o plano completo e não instala nada.

```powershell
.\AmbienteDev.ps1 -Mode Plan -ProfileOS Server2025 | Format-List *
.\AmbienteDev.ps1 -Mode Plan -ProfileOS Windows11 | Format-List *
.\AmbienteDev.ps1 -Mode HostPlan
.\AmbienteDev.ps1 -Mode Audit
```

O modo automático identifica edição e arquitetura. É possível exigir o perfil por `-ProfileOS` e validar o adaptador por `-ExpectedMac`. O inventário lista hora, rede, volumes, partições por posição, estado do C, WinRE, BitLocker e agente.

## Proxmox, disco e primeiro login

- Confirme nó, VMID, estado, snapshots, tarefas e espaço no armazenamento. Para esta configuração use Q35, UEFI com disco EFI, TPM 2.0, 4 vCPUs, 8 GiB de RAM, disco SATA thin com descarte e interface E1000 na rede correta. Instale a edição com interface gráfica pelo DVD. Mantenha partida manual e evite iniciar duas máquinas com o mesmo nome.
- Para expansão simples, a ordem física desejada em GPT é **EFI → MSR → recuperação → Windows (C:)**. Confira por `Offset`. Para uma instalação nova planeje as partições no WinPE antes de instalar. Se já instalou com a recuperação no final, não a apague. O modo `HostPlan` mostra a sequência de manutenção fora do Windows. As operações de disco no host são manuais.
- Em instalação existente, verifique criptografia, saúde, setores, identificadores, atributos GPT, WinRE e cópias de ReAgent.xml. Com a VM desligada normalmente, salve configuração, EFI, TPM e disco original. Modele e verifique o novo layout em outro volume. Copie cada região com a origem somente leitura e compare antes de ajustar. Preserve os GUIDs, ajuste os setores ocultos nos dois registros de boot NTFS de cada volume movido, as referências de recuperação e o tamanho do sistema de arquivos. Confira GPT e hash do Winre.wim. Nunca conecte as duas cópias com os mesmos identificadores. Guarde o original desconectado para reversão.
- Ative o QEMU Guest Agent nas opções do Proxmox. Monte a ISO oficial [VirtIO Windows](https://fedorapeople.org/groups/virt/virtio-win/direct-downloads/) e execute `-Mode GuestAgent` como administrador. Confirme o SHA-256 da ISO de origem. A versão 0.1.302 usada tem hash `303f7ae40dad495d6ae474fdc571df58958a4dbc5c37a522d80f9a203867949d`. O kit valida o catálogo vioserial de 2k25 ou w11 e só admite MSI x64 sem assinatura se coincidir com o hash conhecido dessa mídia. Usa pnputil, msiexec e serviço QEMU-GA automático. Desligue e ligue para aplicar o canal, confira `qm agent <VMID> ping` no nó. Ejete o DVD e use boot pelo disco.
- Após a troca, confira `-Mode Audit`, `reagentc /info`, volume limpo e recuperação saudável. Se a recuperação NTFS exigir reparo, valide o volume exato pelo caminho do WinRE e offset antes de usar `Repair-Volume -OfflineScanAndFix` nesse volume. Repita a leitura. Um estado habilitado não comprova um boot de recuperação.
- Para expandir **no clone**, faça backup e aumente o disco correto em Hardware no Proxmox. Execute `Update-HostStorageCache`, `-Mode Audit` e depois `-Mode ExtendC -ConfirmExtend`. Confirme a expansão até o máximo contíguo. O script recusa se outra partição vier depois do C. Confira novamente o WinRE.

```powershell
.\AmbienteDev.ps1 -Mode Clock
.\AmbienteDev.ps1 -Mode Rename -NewName TEMPLATE
# Reinicie e confira hostname antes do passo opcional.
.\AmbienteDev.ps1 -Mode Autologon
```

O fuso é São Paulo, com conferência do Windows Time e fontes de hora. O modo Autologon abre o [utilitário assinado da Microsoft](https://learn.microsoft.com/sysinternals/downloads/autologon). Digite a senha diretamente na janela, se desejar. O login automático pode expor a sessão e administradores podem recuperar o segredo salvo. Use **Disable** antes de distribuir a imagem. Nunca compartilhe uma imagem com credenciais gravadas.

## Instalar a base ou uma máquina definitiva

Monte a ISO da mesma versão, idioma e arquitetura do Windows instalado. Substitua D pela letra real ou omita `-SxsPath` se a origem não for necessária. Escolha **um** dos três exemplos.

```powershell
# Base Windows Server 2025
.\AmbienteDev.ps1 -Mode Base -ProfileOS Server2025 -SxsPath D:\sources\sxs -AutoRestart

# Base Windows 11
.\AmbienteDev.ps1 -Mode Base -ProfileOS Windows11 -AutoRestart

# Máquina definitiva nova, já com o nome correto, sem usar uma base
.\AmbienteDev.ps1 -Mode Install -AutoRestart
```

O Server usa ServerManager e separa recursos legados. Para NetFx3 com mídia usa `Enable-WindowsOptionalFeature -Online -FeatureName NetFx3 -All -Source D:\sources\sxs -LimitAccess -NoRestart`. No Windows 11 o kit consulta o DISM e usa apenas recursos disponíveis. Confira os avisos da edição. A partir do [Windows 11 build 28000](https://learn.microsoft.com/dotnet/framework/install/dotnet-35-windows), o .NET 3.5 tem instalador independente. Aplicações legadas precisam de validação adicional. Não monte mídia de Server no cliente.

### O que entra na base

| Grupo | Componentes |
| --- | --- |
| Windows | Fuso de São Paulo, W32Time automático com a.ntp.br, b.ntp.br e time.windows.com fora de domínio. IIS, console, scripts de administração, autenticação, conteúdo estático, compressão, logs, filtros, WebDAV, WebSockets, ASP, ASP.NET, WAS, WCF, MSMQ e .NET Framework conforme perfil. WAS, W3SVC e aspnet_state automáticos. |
| Plataforma | PowerShell 7 pelo WinGet, Chocolatey 2.8.0 se ausente, URL Rewrite antes de ARR, .NET 10 SDK e Hosting Bundle. Pode reiniciar o IIS. |
| Ferramentas de dados | LocalDB 2022 16.0.1000.6, SQL Server Management Studio e DBeaver. O runtime LocalDB é local, separado do serviço MSSQLSERVER. Não inicialize bancos na imagem. |
| Desenvolvimento | Git, Notepad++, 7-Zip, OpenJDK 17.0.2, Microsoft OpenJDK 21 selecionado para Maven, Maven, Node.js, Python 3.12.9 e Visual Studio 2022 Community. |
| Web e armazenamento | Chrome, Firefox, Firefox Developer, Postman, Insomnia, Azure Storage Explorer, AzCopy 10, Azure CLI, S3 Browser e Ditto. |
| Perfil do usuário | Claude Desktop e Claude Code, Codex Desktop e CLI, Cursor e Cursor CLI, Antigravity e agy. Sem login nem chaves de API. |

O plano lista os nomes exatos dos recursos e pacotes. A lista é a do kit de desenvolvimento. A [lista geral de estação](choco.md) inclui outros programas, VPNs e acesso remoto. Não a execute em bloco na base. As versões fixadas preservam compatibilidade, revise-as antes de expor um serviço. O kit confere hashes ou identidade dos instaladores previstos e não usa `--ignore-checksums`.

### O que só entra na máquina definitiva

- A instalação completa ou o clone instala `sql-server-2025` versão de pacote `17.0.1000.20260902`, instância padrão Developer, autenticação integrada e TCP habilitado. Requer edição Developer 17 e privilégios SQL. Verifique as atualizações do SQL separadamente. Não cria contas da aplicação. Revise acessos de rede antes do uso.
- Gera dois certificados autoassinados de desenvolvimento, um do IIS em WebHosting e outro do SQL em My, válidos por dez anos. Contêm nome local, localhost e endereços da instalação. As chaves são não exportáveis. Adiciona a parte pública ao armazenamento de raízes local. O serviço SQL recebe leitura da chave correspondente. Não distribui confiança para clientes externos.
- Associa HTTPS ao Default Web Site na porta 443, preserva vínculos externos conflitantes e testa HTTPS. O serviço SQL pode reiniciar. O teste TCP na 1433 usa `Encrypt=True;TrustServerCertificate=False` e exige nome local correto e conexão criptografada. Não obriga todos os outros clientes a usar criptografia. Em clones antigos com SQL já instalado, revise o nome registrado e os servidores vinculados antes de permitir a correção.

## Atualizar, limpar e conferir

Execute **uma etapa de cada vez** após concluir os programas. Não inicie uma segunda instalação durante uma retomada. Se houver reinício, aguarde o login e a conclusão da tarefa.

```powershell
Set-Location "$env:ProgramFiles\DevServer2025"
.\AmbienteDev.ps1 -Mode VerifyBase
.\AmbienteDev.ps1 -Mode Update -AutoRestart
.\AmbienteDev.ps1 -Mode Clean
.\AmbienteDev.ps1 -Mode Audit
.\AmbienteDev.ps1 -Mode VerifyBase
# Para a máquina com SQL e HTTPS, substitua VerifyBase por Verify.
```

- `Update` usa o [Windows Update Agent](https://learn.microsoft.com/windows/win32/wua_sdk/searching--downloading--and-installing-updates) e a fonte configurada no Windows. Pesquisa software visível aplicável, ignora opcionais, prévias, upgrades de versão e drivers. Se exigir interação ou licença pendente, resolva no Windows Update e repita. Verifique o histórico e a nova pesquisa. Não atualiza aplicativos de terceiros.
- `Clean` mede bytes livres e exige pesquisa sem pendências e sem reinício. Usa [DISM /StartComponentCleanup](https://learn.microsoft.com/windows-hardware/manufacture/desktop/clean-up-the-winsxs-folder) sem ResetBase, remove instaladores reproduzíveis do cache temporário de Chocolatey do usuário e solicita limpeza da Otimização de Entrega e ReTrim quando disponíveis. Não limpa Downloads, Windows Installer, bancos, perfis ou o diretório SoftwareDistribution. Compare o volume antes e depois e a alocação thin no host. O tamanho virtual permanece o mesmo.
- `VerifyBase` confere HTTP local, serviços, módulos nativos, SDK, runtime, inventário e assistentes e procura instâncias SQL e certificados do kit indesejados. `Verify` testa HTTPS e SQL. Os testes não abrem cada interface gráfica. `-Mode Verify -RepairClock` autoriza correção do relógio e pula a checagem de assistentes. Não o use como verificação completa.

O modo Clean também confere o SHA-256 do pacote original do Chocolatey e do ZIP temporário da versão 2.8.0. Só remove arquivos extraídos do bootstrap quando correspondem ao conteúdo original. Uma cópia modificada é preservada. O kit deixa os registros de diagnóstico e o utilitário Autologon disponível para desativação.

Se estiver administrando pelo Guest Agent, use uma tarefa temporária sem gatilho no Agendador de Tarefas, executada somente quando o administrador estiver conectado, com privilégios mais altos. Aponte para o Windows PowerShell 5.1 x64 com os mesmos argumentos de Base, Update ou Clean. Confira computador, usuário, hash do script e resultado de cada fase. Exclua apenas as tarefas de lançamento criadas para esse fim depois de verificar o resultado. A tarefa interna de retomada é gerenciada pelo kit.

## Preparar a imagem para distribuição

A base de manutenção continua editável. Para replicar o Windows de forma suportada, preserve a base, use uma cópia de trabalho isolada e siga a [generalização com Sysprep](https://learn.microsoft.com/windows-hardware/manufacture/desktop/sysprep--generalize--a-windows-installation). Remova autologon e contas conectadas da imagem a distribuir. Confira aplicativos MSIX por usuário, ativação, compatibilidade com Sysprep e licenças. Teste a generalização e a primeira inicialização em cópia descartável antes de depender da imagem.

O kit não dispara Sysprep nem converte a VM. Após generalizar e desligar, capture a imagem sem iniciar de novo. Crie cada VM com ID, MAC e UUID próprios. Conclua a primeira inicialização, configure o usuário e execute o comando de clone no início deste guia. Renomear não substitui a generalização. Revalide softwares por usuário.

## Como retomar

O instalador guarda `AmbienteDev.ps1`, `source-uuid.txt`, `activity.log`, `status.json` e inventário `packages.json` em `C:\Program Files\DevServer2025`. O status é da execução mais recente. Consulte também `C:\ProgramData\chocolatey\logs\chocolatey.log` e `C:\Windows\Logs\CBS\CBS.log` localmente. Não publique logs brutos.

```powershell
Get-Content "$env:ProgramFiles\DevServer2025\activity.log" -Tail 25
Get-Content "$env:ProgramFiles\DevServer2025\status.json"
Get-ScheduledTask -TaskName DevServer2025-Resume -ErrorAction SilentlyContinue
```

Com `-AutoRestart` o kit usa a tarefa temporária DevServer2025-Resume, interativa, com limite de seis reinícios solicitados. O kit não grava a senha. Sem essa opção, o código 3010 pede reinício manual e repetição do mesmo comando. Código 1 pede revisão dos erros e nova execução do modo afetado. Código 0 indica que as verificações daquela etapa passaram. Se falhar o download, confira rede, origem, versão, assinatura e hash antes de repetir. Não desative as validações.

