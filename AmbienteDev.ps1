#requires -Version 5.1
<#
.SYNOPSIS
  Install and verify a Windows Server 2025 or Windows 11 development machine.
  Run with 64-bit Windows PowerShell as an interactive administrator.
  Default behavior is a read-only plan. See AmbienteDev.md before using Clone.
#>
[CmdletBinding()]
param(
    [ValidateSet('Plan','Base','VerifyBase','Update','Clean','Install','Verify','Clone','Assistants','Audit','Clock','GuestAgent','ExtendC','Rename','Autologon','HostPlan','Template','SessionState','LoginUpdates','IISCleanup')][string]$Mode='Plan',
    [string]$GrokInstaller,
    [ValidatePattern('^[A-Fa-f0-9]{64}$')][string]$GrokSha256,
    [string]$ExpectedMac,
    [string]$NewName,
    [switch]$AutoRestart,
    [string]$SxsPath,
    [ValidateSet('Auto','Server2025','Windows11')][string]$ProfileOS='Auto',
    [switch]$ConfirmExtend,
    [switch]$RepairClock,
    [switch]$Resume
)
$ErrorActionPreference='Stop'
if ($RepairClock -and $Mode -notin 'Verify','VerifyBase') {throw 'Use -RepairClock only with -Mode Verify.'}
$ProgressPreference='SilentlyContinue'
$ClientFeatures=@(
    'IIS-WebServerRole',
    'IIS-WebServer',
    'IIS-CommonHttpFeatures',
    'IIS-DefaultDocument',
    'IIS-StaticContent',
    'IIS-HttpErrors',
    'IIS-HttpLogging',
    'IIS-NetFxExtensibility45',
    'NetFx3',
    'IIS-ASPNET45',
    'IIS-RequestFiltering',
    'IIS-NetFxExtensibility',
    'IIS-ManagementConsole',
    'WAS-ProcessModel',
    'WAS-WindowsActivationService',
    'WAS-NetFxEnvironment',
    'WAS-ConfigurationAPI',
    'MSMQ',
    'MSMQ-Services',
    'MSMQ-Server',
    'WCF-HTTP-Activation',
    'WCF-NonHTTP-Activation',
    'WCF-HTTP-Activation45',
    'WCF-MSMQ-Activation45',
    'WCF-Pipe-Activation45',
    'WCF-TCP-Activation45',
    'IIS-HttpRedirect',
    'IIS-WebDAV',
    'IIS-CustomLogging',
    'IIS-LoggingLibraries',
    'IIS-ODBCLogging',
    'IIS-RequestMonitor',
    'IIS-HttpTracing',
    'IIS-HttpCompressionDynamic',
    'IIS-BasicAuthentication',
    'IIS-CertProvider',
    'IIS-ClientCertificateMappingAuthentication',
    'IIS-DigestAuthentication',
    'IIS-IISCertificateMappingAuthentication',
    'IIS-IPSecurity',
    'IIS-URLAuthorization',
    'IIS-WindowsAuthentication',
    'IIS-ApplicationInit',
    'IIS-ASPNET',
    'IIS-ServerSideIncludes',
    'IIS-WebSockets',
    'IIS-ManagementScriptingTools',
    'IIS-ManagementService'
)
$Features=@(
    'NET-Framework-Core','NET-Framework-45-Core','Web-Server','Web-Default-Doc',
    'Web-Static-Content','Web-Http-Errors','Web-Http-Logging','Web-Filtering',
    'Web-Net-Ext','Web-Net-Ext45','Web-Asp-Net','Web-Asp-Net45','Web-Mgmt-Console',
    'WAS-Process-Model','WAS-NET-Environment','WAS-Config-APIs','MSMQ-Server',
    'NET-HTTP-Activation','NET-Non-HTTP-Activ','NET-WCF-HTTP-Activation45',
    'NET-WCF-MSMQ-Activation45','NET-WCF-Pipe-Activation45','NET-WCF-TCP-Activation45',
    'Web-Http-Redirect','Web-DAV-Publishing','Web-Custom-Logging','Web-Log-Libraries',
    'Web-ODBC-Logging','Web-Request-Monitor','Web-Http-Tracing','Web-Dyn-Compression',
    'Web-Basic-Auth','Web-CertProvider','Web-Client-Auth','Web-Digest-Auth',
    'Web-Cert-Auth','Web-IP-Security','Web-Url-Auth','Web-Windows-Auth','Web-AppInit',
    'Web-Includes','Web-WebSockets','Web-Scripting-Tools','Web-Mgmt-Service'
)
$Packages=@(
    'urlrewrite','iis-arr','dotnet-10.0-sdk','dotnet-10.0-windowshosting',
    'sql-server-2025','sqllocaldb','sql-server-management-studio','dbeaver',
    '7zip.install','notepadplusplus','git','googlechrome','firefox','firefox-dev',
    'postman','insomnia-rest-api-client','microsoftazurestorageexplorer','azcopy10',
    'ditto','openjdk','microsoft-openjdk-21','maven','s3browser',
    'nodejs','azure-cli','python','visualstudio2022community'
)
$Versions=@{'sqllocaldb'='16.0.1000.6';'openjdk'='17.0.2';'python'='3.12.9';'sql-server-2025'='17.0.1000.20260902'}
$Tz='E. South America Standard Time'
$SiteName='Default Web Site'
$Task='DevServer2025-Resume'
$Machine=$env:COMPUTERNAME
$Root=Join-Path $env:ProgramFiles 'DevServer2025'
$ScriptFile=Join-Path $Root 'AmbienteDev.ps1'
$Log=Join-Path $Root 'activity.log'
$StateFile=Join-Path $Root 'status.json'
$ErrorsFound=New-Object Collections.Generic.List[string]
$Feed='https://community.chocolatey.org/api/v2/'
$PSExe="$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
$Choco="$env:ProgramData\chocolatey\bin\choco.exe"
$Staged=$false
$RestartNeeded=$false
$DidChange=$false

# Per-user applications. Keep separate from the machine-wide Chocolatey inventory.
$AiTools=[ordered]@{
    'Claude Code'=@{
        Command='claude.exe'; Folder="$env:USERPROFILE\.local\bin"
        Url='https://downloads.claude.ai/claude-code-releases/2.1.353/win32-x64/claude.exe'
        Hash='133e0a0bcd1da2ce0184474e050d8976e76b8697e499b46b537adb4af905c9db'
    }
    'Codex CLI'=@{
        Command='codex.exe'; Folder="$env:LOCALAPPDATA\Programs\OpenAI\Codex\bin"
        Url='https://github.com/openai/codex/releases/download/rust-v0.179.0/codex-x86_64-pc-windows-msvc.exe'
        Hash='a6820f2e507da17ca63f7d27b0ab1dae8481895f99f8f3192924c6c0fddd2213'
    }
    'Antigravity CLI'=@{
        Command='agy.exe'; Folder="$env:LOCALAPPDATA\agy\bin"
        Url='https://storage.googleapis.com/antigravity-public/antigravity-cli/1.6.1-5833254750781440/windows-x64/cli_windows_x64.exe'
        Hash='D198EFC2F2B164E5F8662646967354DF2FF73F7D36180FF4D5D9833A2190060B'
    }
    'Cursor CLI'=@{
        Command='cursor-agent.cmd'; Folder="$env:LOCALAPPDATA\cursor-agent"; Release='2026.12.15-99da7c2'
        Url='https://downloads.cursor.com/lab/2026.12.15-99da7c2/windows/x64/agent-cli-package.zip'
        Hash='da84f801731f98867a219aa98735f049268db689df1c160467e36dfa4e58ac85'
    }
    'Cursor'=@{
        Program='cursor\Cursor.exe'; Arguments='/VERYSILENT /SUPPRESSMSGBOXES /NORESTART /MERGETASKS="addtopath,!runcode"'
        Url='https://downloads.cursor.com/production/5f33098fd15d430a926ed47b4670d4ee2d1ee805/win32/x64/user-setup/CursorUserSetup-x64-3.35.11.exe'
        Hash='0DDCAE271D2080A0F57A4764BDBBDFD2862078389BD015592CE48519E2861DAF'
    }
    'Antigravity'=@{
        Program='Antigravity\Antigravity.exe'; Arguments='/S'
        Url='https://storage.googleapis.com/antigravity-public/antigravity-hub/2.42.0-6194469217894400/windows-x64/Antigravity-x64.exe'
        Hash='6F166F858139D01D7BCC1BD42A495E0279DCCA3837D1BEE5853347F22798E587'
    }
    'Claude Desktop'=@{
        Package='Claude'; Family='Claude_pzs8sxrjxfjjc'; Publisher='CN="Anthropic, PBC",*'
        Url='https://claude.ai/api/desktop/win32/x64/msix/latest/redirect'
    }
    'Codex Desktop'=@{
        Package='OpenAI.Codex'; Family='OpenAI.Codex_2p2nqsd0c76g0'; Publisher='CN=50BDFD77-8903-4850-9FFE-6E8522F64D5B'
        Url='https://persistent.oaistatic.com/codex-app-prod/ChatGPT-x64.msix'
    }
}

function Write-Status([string]$Message) {
    $line='{0} {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'),$Message
    Write-Host $line
    if ($Staged) {Add-Content -LiteralPath $Log -Value $line -Encoding UTF8}
}
function Save-Status([string]$Phase) {
    if ($Staged) {
        [ordered]@{computer=$Machine;time=(Get-Date -Format o);mode=$Mode;phase=$Phase;errors=$ErrorsFound.ToArray()} |
            ConvertTo-Json | Set-Content -LiteralPath $StateFile -Encoding UTF8
    }
}
function Invoke-Step([string]$Label,[scriptblock]$Work) {
    Write-Status "START $Label"
    Save-Status $Label
    try { & $Work; Write-Status "OK    $Label" }
    catch {
        $msg=($Label+' - '+$_.Exception.Message)
        $ErrorsFound.Add($msg)
        Write-Status "ERROR $msg"
    }
}
function Test-Mac([string]$Actual,[string]$Expected) {
    $a=$Actual -replace '[-:]',''
    $e=$Expected -replace '[-:]',''
    return ($e -match '^[A-Fa-f0-9]{12}$' -and $a -eq $e)
}
function Get-DevPlatform {
    $os=Get-CimInstance Win32_OperatingSystem
    if ($os.OSArchitecture -notmatch '64' -or $env:PROCESSOR_ARCHITECTURE -ne 'AMD64') {throw 'Use x64 Windows.'}
    if ($os.ProductType -eq 1 -and [int]$os.BuildNumber -ge 22000 -and $os.Caption -match 'Windows 11') {return 'Windows11'}
    if ($os.ProductType -eq 3 -and $os.Caption -match 'Windows Server 2025' -and
        (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion').InstallationType -eq 'Server') {return 'Server2025'}
    throw 'Use Windows Server 2025 Desktop Experience or Windows 11 x64. Domain controllers are excluded.'
}
function Get-ClientSelection {
    $all=@(Get-WindowsOptionalFeature -Online)
    $absent=@($ClientFeatures | Where-Object {$_ -notin $all.FeatureName})
    if ($absent.Count) {Write-Warning "Unavailable in this Windows edition/build: $absent"}
    $required='IIS-WebServer','IIS-ASPNET45','IIS-ManagementConsole','IIS-ManagementScriptingTools','IIS-RequestFiltering','WAS-ProcessModel'
    foreach ($n in $required) {if ($n -in $absent) {throw "Required Windows feature unavailable: $n"}}
    $all | Where-Object {$_.FeatureName -in $ClientFeatures}
}
function Install-ClientWeb {
    $todo=@(Get-ClientSelection | Where-Object State -ne Enabled)
    foreach ($legacy in $false,$true) {
        $names=@($todo | Where-Object {($_.FeatureName -in 'NetFx3','IIS-ASPNET','IIS-NetFxExtensibility','WAS-NetFxEnvironment','WCF-HTTP-Activation','WCF-NonHTTP-Activation') -eq $legacy} | Select-Object -ExpandProperty FeatureName)
        if (!$names.Count) {continue}
        $opts=@{Online=$true;FeatureName=$names;All=$true;NoRestart=$true;ErrorAction='Stop'}
        if ($legacy -and $SxsPath) {
            if (!(Test-Path -LiteralPath $SxsPath -PathType Container)) {throw 'Invalid sources\sxs path.'}
            $opts.Source=$SxsPath
            $opts.LimitAccess=$true
        }
        $result=Enable-WindowsOptionalFeature @opts
        $script:DidChange=$true
        if ($result.RestartNeeded) {Request-SetupRestart 'Windows 11 features'}
    }
}
function Show-Base {
    Get-CimInstance Win32_OperatingSystem | Format-List Caption,Version,BuildNumber
    Get-NetAdapter | Format-Table Name,Status,MacAddress
    Get-TimeZone | Format-List Id
    w32tm /query /status
    $win=Get-Partition -DriveLetter ($env:SystemDrive.TrimEnd(':'))
    $parts=@(Get-Partition -DiskNumber $win.DiskNumber | Sort-Object Offset)
    $parts | Format-Table PartitionNumber,DriveLetter,Type,Offset,Size
    $parts | Get-Volume -ErrorAction SilentlyContinue | Format-Table DriveLetter,FileSystem,HealthStatus,SizeRemaining,Size
    fsutil dirty query $env:SystemDrive
    reagentc /info
    if ($LASTEXITCODE) {throw 'Cannot read WinRE.'}
    if ($win.Offset -ne $parts[-1].Offset) {Write-Warning 'A partition follows Windows. Inspect before extending the disk.'}
    if (Get-Command manage-bde.exe -ErrorAction SilentlyContinue) {manage-bde.exe -status $env:SystemDrive}
    Get-Service QEMU-GA -ErrorAction SilentlyContinue | Format-Table Name,Status,StartType
}
function Install-Guest {
    $dir=if ($SystemProfile -eq 'Windows11') {'w11'} else {'2k25'}
    $media=@(Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=5' | Where-Object {
        Test-Path -LiteralPath ($_.DeviceID+'\guest-agent\qemu-ga-x86_64.msi')
    })
    if ($media.Count -ne 1) {throw 'Mount exactly one official virtio-win ISO with the x64 agent.'}
    $dvd=$media[0].DeviceID
    $path="$dvd\vioserial\$dir\amd64"
    $msi="$dvd\guest-agent\qemu-ga-x86_64.msi"
    foreach ($item in "$path\vioser.cat",$msi) {
        $sig=Get-AuthenticodeSignature -LiteralPath $item
        if ($item -eq $msi -and $sig.Status -eq 'NotSigned' -and
            (Get-FileHash -LiteralPath $item -Algorithm SHA256).Hash -eq '19DCF8ABC30F70C2EB6E87282601FD0476E4E0B19936F63D9C80BE30DB0796ED') {
            Write-Status 'Known x64 MSI from verified Fedora virtio-win 0.1.302 (SHA-256 match, unsigned MSI).'
            continue
        }
        if ($sig.Status -ne 'Valid' -or $sig.SignerCertificate.Subject -notmatch 'Red Hat|Microsoft Windows Hardware Compatibility Publisher') {throw "Check signature of $item"}
        Write-Status "Verified $item $($sig.SignerCertificate.Subject)"
    }
    & pnputil.exe /add-driver "$path\vioser.inf" /install
    $driverResult=$LASTEXITCODE
    if ($driverResult -notin 0,3010) {throw "vioserial exit $driverResult"}
    if (!(Get-Service QEMU-GA -ErrorAction SilentlyContinue)) {
        $p=Start-Process msiexec.exe -ArgumentList ('/i "'+$msi+'" /qn /norestart REBOOT=ReallySuppress') -Wait -PassThru
        if ($p.ExitCode -notin 0,3010) {throw "QEMU-GA MSI exit $($p.ExitCode)"}
        if ($p.ExitCode -eq 3010) {$driverResult=3010}
    }
    if ($driverResult -eq 3010) {Write-Warning 'Restart Windows, then run GuestAgent again.';exit 3010}
    Set-Service QEMU-GA -StartupType Automatic
    Start-Service QEMU-GA
    Get-Service QEMU-GA | Format-Table Name,Status,StartType
    Write-Status 'Verify qm agent VMID ping on the Proxmox node.'
}
function Assert-Target {
    if ($PSVersionTable.PSEdition -ne 'Desktop' -or ![Environment]::Is64BitProcess) {
        throw 'Use 64-bit Windows PowerShell 5.1, not pwsh.'
    }
    $os=Get-CimInstance Win32_OperatingSystem
    $me=[Security.Principal.WindowsIdentity]::GetCurrent()
    if (!(New-Object Security.Principal.WindowsPrincipal($me)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        throw 'Run as administrator.'
    }
    if ($me.IsSystem) {throw 'Run in an interactive administrator session.'}
    if ($ProfileOS -ne 'Auto' -and $SystemProfile -ne $ProfileOS) {throw 'Wrong operating system profile.'}
    if ($ExpectedMac -and !(@(Get-NetAdapter | Where-Object {Test-Mac $_.MacAddress $ExpectedMac}).Count)) {
        throw 'VM network adapter does not match. Aborting before changes.'
    }
    if ($Mode -eq 'Base' -and (Get-Service -Name 'MSSQLSERVER','MSSQL$*' -ErrorAction SilentlyContinue)) {throw 'Existing SQL service. Use a clean base.'}
    if ($Mode -eq 'Clone') {
        if ($NewName -eq 'TEMPLATE') {throw 'Select a unique final name.'}
        if ($NewName -notmatch '^(?![0-9]+$)[A-Za-z0-9][A-Za-z0-9-]{0,13}[A-Za-z0-9]$') {throw 'Supply a valid 2-15 character Windows computer name.'}
        if ((Get-CimInstance Win32_ComputerSystem).PartOfDomain) {throw 'Clone mode supports a standalone workgroup only.'}
        $stamp=Join-Path $Root 'source-uuid.txt'
        $current=[guid](Get-CimInstance Win32_ComputerSystemProduct).UUID
        if (!(Test-Path $stamp)) {throw 'No base identity recorded.'}
        $source=[guid](Get-Content $stamp -Raw).Trim()
        if ($source -eq [guid]::Empty -or $current -eq [guid]::Empty -or $source -eq $current) {
            throw 'Clone requires a different SMBIOS UUID from the recorded source.'
        }
    }
}
function Initialize-LocalCopy {
    if (!(Test-Path -LiteralPath $Root)) {New-Item -ItemType Directory -Path $Root | Out-Null}
    if ((Get-Item -LiteralPath $Root).Attributes -band [IO.FileAttributes]::ReparsePoint) {throw 'Unexpected setup folder link.'}
    if ($PSCommandPath -ne $ScriptFile) {
        Copy-Item -LiteralPath $PSCommandPath -Destination $ScriptFile -Force
        if ((Get-FileHash $ScriptFile).Hash -ne (Get-FileHash $PSCommandPath).Hash) {throw 'Staged script mismatch.'}
    }
    $script:Staged=$true
    $stamp=Join-Path $Root 'source-uuid.txt'
    if ($Mode -in 'Install','Base' -and !(Test-Path $stamp)) {
        (Get-CimInstance Win32_ComputerSystemProduct).UUID | Set-Content $stamp -Encoding Ascii
    }
}
function Set-ResumeTask {
    $me=[Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $arg='-NoProfile -ExecutionPolicy Bypass -File "'+$ScriptFile+'" -Mode '+$Mode+' -AutoRestart -Resume'
    if ($ExpectedMac) {$arg+=" -ExpectedMac $ExpectedMac"}
    if ($NewName -and $Mode -eq 'Clone') {$arg+=" -NewName $NewName"}
    if ($SxsPath) {
        if ($SxsPath -notmatch '^[A-Za-z]:\\[a-zA-Z0-9 ._\\-]+$') {throw 'Use a local drive path to sources\sxs.'}
        $arg+=' -SxsPath "'+$SxsPath.TrimEnd('\')+'"'
    }
    $existing=Get-ScheduledTask -TaskName $Task -TaskPath '\' -ErrorAction SilentlyContinue
    if ($existing -and $existing.Description -ne 'DevServer2025 temporary logon continuation') {throw 'Task name already in use.'}
    $action=New-ScheduledTaskAction -Execute $PSExe -Argument $arg -WorkingDirectory $Root
    $trigger=New-ScheduledTaskTrigger -AtLogOn -User $me
    $principal=New-ScheduledTaskPrincipal -UserId $me -LogonType Interactive -RunLevel Highest
    $settings=New-ScheduledTaskSettingsSet -ExecutionTimeLimit (New-TimeSpan -Hours 8) -MultipleInstances IgnoreNew -StartWhenAvailable
    Register-ScheduledTask -TaskName $Task -TaskPath '\' -Action $action -Trigger $trigger -Principal $principal -Settings $settings -Description 'DevServer2025 temporary logon continuation' -Force | Out-Null
}
function Clear-ResumeTask {
    $t=Get-ScheduledTask -TaskName $Task -TaskPath '\' -ErrorAction SilentlyContinue
    if ($t.Description -eq 'DevServer2025 temporary logon continuation') {
        Unregister-ScheduledTask -TaskName $Task -TaskPath '\' -Confirm:$false
    }
}
function Request-SetupRestart([string]$Reason) {
    Write-Status "RESTART REQUIRED - $Reason"
    Save-Status "Restart required - $Reason"
    if (!$AutoRestart) {exit 3010}
    $track=Join-Path $Root 'restart-count.txt'
    $count=0
    if (Test-Path $track) {$count=[int](Get-Content $track -Raw)}
    if ($count -ge 6) {throw 'Stopped after six restarts. Check CBS, Windows Update and setup logs.'}
    ($count+1) | Set-Content -LiteralPath $track -Encoding Ascii
    if (!(Get-ScheduledTask -TaskName $Task -TaskPath '\' -ErrorAction SilentlyContinue)) {Set-ResumeTask}
    & "$env:windir\System32\shutdown.exe" /r /t 0 /d p:2:4 /c 'DevServer2025 setup'
    if ($LASTEXITCODE -ne 0) {throw "Could not schedule restart ($LASTEXITCODE)"}
    exit 3010
}
function Test-ServicingRestart {
    return ((Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending') -or
       (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired'))
}
function Test-ClockStatus([string]$Status,[int]$MaxAge=86400) {
    # en-US output of w32tm /query /status /verbose. Fail closed on unrecognized output.
    if ($Status -notmatch '(?im)^Leap Indicator:\s*[012]\b' -or
        $Status -notmatch '(?im)^Stratum:\s*(?:[1-9]|1[0-5])\b' -or
        $Status -notmatch '(?im)^Last Successful Sync Time:\s*\d' -or
        $Status -notmatch '(?im)^Last Sync Error:\s*0\b' -or
        $Status -notmatch '(?im)^Source:[ \t]*(\S[^\r\n]*)') {return $false}
    if ($Matches[1] -match 'Local CMOS|Free-running|unspecified|unknown') {return $false}
    if ($Status -notmatch '(?im)^Time since Last Good Sync Time:\s*(\d+(?:\.\d+)?)s') {return $false}
    if ([double]$Matches[1] -gt $MaxAge) {return $false}
    if ($Status -notmatch '(?im)^Phase Offset:\s*([+-]?\d+(?:\.\d+)?)s') {return $false}
    return [Math]::Abs([double]$Matches[1]) -le 2
}
function Confirm-ServerClock([switch]$Resync) {
    $age=86400
    if ($Resync) {
        $age=180
        $reply=(& w32tm.exe /resync /rediscover | Out-String).Trim()
        if ($LASTEXITCODE -ne 0 -or $reply -notmatch 'command completed successfully') {
            Write-Status "W32Time request - $reply"
        }
        Start-Sleep -Seconds 5
    }
    $status=(& w32tm.exe /query /status /verbose | Out-String)
    $valid=($LASTEXITCODE -eq 0 -and (Test-ClockStatus $status $age))
    $details=($status -split '\r?\n' | Where-Object {$_ -match '^(Source|Last Successful Sync Time|Phase Offset|Last Sync Error):'}) -join ' / '
    Write-Status "Local time $((Get-Date).ToString('o')) - $Tz - $details"
    return $valid
}
function Get-AgreedOffset([double[]]$Samples) {
    if ($Samples.Count -lt 2) {throw 'Too few fresh HTTPS time samples.'}
    $sorted=@($Samples | Sort-Object)
    for ($i=1;$i -lt $sorted.Count;$i++) {
        if (($sorted[$i]-$sorted[$i-1]) -le 3) {
            return ($sorted[$i]+$sorted[$i-1])/2
        }
    }
    throw 'HTTPS clocks disagree.'
}
function Get-WebClockOffset {
    # Separate HTTPS origins, normal TLS verification, no redirects, short round trip.
    $samples=@()
    foreach ($server in 'www.cloudflare.com','www.google.com','github.com') {
        $response=$null
        try {
            $url="https://$server/?timecheck=$([guid]::NewGuid().ToString('N'))"
            $request=[Net.WebRequest]::Create($url)
            $request.Method='HEAD'
            $request.AllowAutoRedirect=$false
            $request.Headers['Cache-Control']='no-cache, no-store'
            $request.Timeout=6000
            $start=[datetime]::UtcNow
            $timer=[Diagnostics.Stopwatch]::StartNew()
            $response=$request.GetResponse()
            $elapsed=$timer.Elapsed.TotalSeconds
            if ($elapsed -gt 3 -or [int]$response.StatusCode -ne 200 -or [int]$response.Headers['Age'] -gt 0) {continue}
            $utc=[datetimeoffset]::ParseExact($response.Headers['Date'],'r',[cultureinfo]::InvariantCulture).UtcDateTime
            $offset=($utc-$start).TotalSeconds+0.5-($elapsed/2)
            $samples+=$offset
            Write-Status ('HTTPS time sample {0} offset {1:F2}s' -f $server,$offset)
        } catch {Write-Status "No usable HTTPS time sample from $server"}
        finally {if ($response) {$response.Close()}}
    }
    return Get-AgreedOffset $samples
}
function Confirm-WebClock([switch]$Adjust,[switch]$Maintenance) {
    if ((Get-CimInstance Win32_ComputerSystem).PartOfDomain) {throw 'Check the domain time hierarchy.'}
    $offset=Get-WebClockOffset
    if ($Maintenance -and $Adjust -and [math]::Abs($offset) -gt 2) {
        # Limit unattended maintenance to small, reproducible corrections.
        $second=Get-WebClockOffset
        if ([math]::Abs($second) -gt 30 -or [math]::Abs($offset) -gt 30 -or [math]::Abs($offset-$second) -gt 2) {
            throw 'Clock drift exceeds the maintenance limit or readings disagree. Check the time source.'
        }
        $offset=($offset+$second)/2
    }
    if ([math]::Abs($offset) -gt 2 -and $Adjust -and [math]::Abs($offset) -le 43200) {
        Write-Status ('Adjusting standalone clock by {0:F2} seconds' -f $offset)
        Set-Date -Adjust ([timespan]::FromSeconds($offset)) | Out-Null
        $offset=Get-WebClockOffset
    }
    if ([math]::Abs($offset) -gt 2) {throw "Clock differs from HTTPS references by $offset seconds."}
    Write-Status "WARNING Local clock verified by HTTPS at $((Get-Date).ToString('o')). Automatic NTP sync unconfirmed."
}
function Set-ServerClock {
    if ((Get-TimeZone).Id -ne $Tz) {Set-TimeZone -Id $Tz}
    if ((Get-TimeZone).Id -ne $Tz) {throw 'Time zone mismatch.'}
    Set-Service W32Time -StartupType Automatic
    Start-Service W32Time
    if (!(Get-CimInstance Win32_ComputerSystem).PartOfDomain) {
        w32tm.exe /config '/manualpeerlist:a.ntp.br,0x8 b.ntp.br,0x8 time.windows.com,0x8' /syncfromflags:manual /update | Out-Host
        if ($LASTEXITCODE) {throw 'Failed to configure NTP'}
        Restart-Service W32Time
    }
}
function Install-WebStack {
    if ($SystemProfile -eq 'Windows11') {Install-ClientWeb;return}
    $available=@(Get-WindowsFeature)
    $unknown=@($Features | Where-Object {$_ -notin $available.Name})
    if ($unknown.Count) {Write-Status "Unrecognized ServerManager names: $unknown"}
    $missing=@($available | Where-Object {$_.Name -in $Features -and !$_.Installed} | Select-Object -ExpandProperty Name)
    $legacy=@('NET-Framework-Core','Web-Net-Ext','Web-Asp-Net','WAS-NET-Environment','NET-HTTP-Activation','NET-Non-HTTP-Activ')
    foreach ($group in 'Base','Legacy') {
        $names=@($missing | Where-Object {($_ -in $legacy) -eq ($group -eq 'Legacy')})
        if (!$names.Count) {continue}
        $opts=@{Name=$names;ErrorAction='Stop'}
        if ($group -eq 'Legacy') {
            $path=$SxsPath
            if (!$path) {
                foreach ($drive in Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=5') {
                    $p=$drive.DeviceID+'\sources\sxs'
                    if (Test-Path $p) {$path=$p; break}
                }
            }
            if ($path) {
                if (!(Test-Path -LiteralPath $path -PathType Container)) {throw "Missing component source $path"}
                $opts.Source=$path
                if ('NET-Framework-Core' -in $names) {
                    Write-Status "Enabling NetFx3 from $path with Windows Update disabled for this operation"
                    $result=Enable-WindowsOptionalFeature -Online -FeatureName NetFx3 -All -LimitAccess -Source $path -NoRestart
                    if ($result.RestartNeeded) {Request-SetupRestart 'NetFx3'}
                    if ((Get-WindowsOptionalFeature -Online -FeatureName NetFx3).State -ne 'Enabled') {throw 'NetFx3 was not enabled.'}
                    $script:DidChange=$true
                    $names=@($names | Where-Object {$_ -ne 'NET-Framework-Core'})
                    if (!$names.Count) {continue}
                    $opts.Name=$names
                }
            } else {
                Write-Status 'No matching DVD source found. Online .NET 3.5 may take a long time. Check CBS.log for progress.'
            }
        }
        Write-Status "Adding Windows features - $names"
        try {$r=Install-WindowsFeature @opts}
        catch {
            if ($group -eq 'Legacy' -and $_.Exception.Message -match '800700b7') {
                throw 'Legacy features returned 0x800700B7. Check CBS.log for FodWU. Retry with matching Server 2025 media and sources\sxs.'
            }
            throw
        }
        if ($r.RestartNeeded -eq 'Yes') {Request-SetupRestart 'Windows features'}
        if (!$r.Success) {throw "Feature group $group failed. Check DISM and a matching sources\sxs."}
        $script:DidChange=$true
    }
    if ($unknown.Count) {throw "Unknown role services: $unknown"}
}
function Start-WebServices {
    foreach ($svc in 'WAS','W3SVC','aspnet_state') {
        Set-Service $svc -StartupType Automatic
        Start-Service $svc
    }
}

function Get-PowerShell7Path {
    $pwsh=Join-Path $env:ProgramFiles 'PowerShell\7\pwsh.exe'
    if (Test-Path -LiteralPath $pwsh) {return $pwsh}
    # WinGet uses MSIX by default starting at PowerShell 7.6.
    $app=Get-AppxPackage -Name Microsoft.PowerShell -ErrorAction SilentlyContinue |
        Where-Object {$_.Status -eq 'Ok' -and $_.Version -like '7.*' -and $_.Publisher -like 'CN=Microsoft Corporation*'} |
        Sort-Object {[version]$_.Version} -Descending | Select-Object -First 1
    if ($app) {
        foreach ($dir in @($app.InstallLocation, "$env:LOCALAPPDATA\Microsoft\WindowsApps\$($app.PackageFamilyName)")) {
            if (!$dir) {continue}
            $candidate=Join-Path $dir 'pwsh.exe'
            if (Test-Path -LiteralPath $candidate -ErrorAction SilentlyContinue) {return $candidate}
        }
    }
}
function Install-PowerShell7 {
    if (Get-PowerShell7Path) {return}
    if (!(Get-Command winget.exe -ErrorAction SilentlyContinue)) {
        Add-AppxPackage -RegisterByFamilyName -MainPackage Microsoft.DesktopAppInstaller_8wekyb3d8bbwe
    }
    & winget.exe install --id Microsoft.PowerShell --exact --source winget --silent --accept-package-agreements --accept-source-agreements --disable-interactivity
    if ($LASTEXITCODE -in 3010,1641) {Request-SetupRestart 'PowerShell'}
    $code=$LASTEXITCODE
    for ($attempt=0;$attempt -lt 6;$attempt++) {
        if (Get-PowerShell7Path) {return}
        Start-Sleep -Seconds 2
    }
    throw "PowerShell 7 missing after WinGet exit $code. Checked MSI and MSIX."
}
function Install-PackageManager {
    $existing=Get-Command choco.exe -ErrorAction SilentlyContinue
    if ($existing) {$script:Choco=$existing.Source}
    if (!(Test-Path $Choco)) {
        $cache=Join-Path $Root 'bootstrap-2.8.0'
        $zip="$cache.zip"
        Invoke-WebRequest -UseBasicParsing -Uri ($Feed+'package/chocolatey/2.8.0') -OutFile $zip
        if ((Get-FileHash $zip -Algorithm SHA256).Hash -ne 'EE434A25EE80583A667647F117BD9D18DFCE4AEFBB3B17BF05F5A54A63641A93') {
            throw 'Chocolatey bootstrap verification failed.'
        }
        Expand-Archive -LiteralPath $zip -DestinationPath $cache -Force
        & $PSExe -NoProfile -ExecutionPolicy Bypass -File "$cache\tools\chocolateyInstall.ps1"
        if ($LASTEXITCODE -ne 0 -or !(Test-Path $Choco)) {throw 'Chocolatey bootstrap failed.'}
        $own="$env:ProgramData\chocolatey\lib\chocolatey"
        if (!(Test-Path $own)) {New-Item -Path $own -ItemType Directory | Out-Null}
        if (!(Test-Path "$own\chocolatey.nupkg")) {Copy-Item $zip "$own\chocolatey.nupkg"}
    }
    $env:ChocolateyInstall=Split-Path (Split-Path $Choco)
    $env:Path=[Environment]::GetEnvironmentVariable('Path','Machine')+';'+[Environment]::GetEnvironmentVariable('Path','User')
    & $Choco --version
    if ($LASTEXITCODE -ne 0) {throw 'Chocolatey check failed.'}
}
function Get-Inventory {
    $list=@{}
    $rows=& $Choco list --limit-output --no-color
    if ($LASTEXITCODE -ne 0) {throw "choco list failed ($LASTEXITCODE)"}
    foreach ($row in $rows) {if ($row -match '^([a-zA-Z0-9._-]+)\|([^| ]+)$') {$list[$Matches[1]]=$Matches[2]}}
    return $list
}
function Get-InstallArgs([string]$Id) {
    $a=@('install',$Id,'-y','--no-progress','--limit-output','--execution-timeout=7200','--use-package-exit-codes','--source',$Feed)
    if ($Versions[$Id]) {$a+="--version=$($Versions[$Id])"}
    if ($Id -eq 'firefox-dev') {$a+='--pre'}
    if ($Id -eq 'sql-server-2025') {$a+='--params=/TCPENABLED:1 /SUPPRESSPRIVACYSTATEMENTNOTICE:True'}
    return $a
}
function Assert-GoogleSignature([string]$Path) {
    $signature=Get-AuthenticodeSignature -LiteralPath $Path
    if ($signature.Status -ne 'Valid' -or $signature.SignerCertificate.Subject -notmatch '^CN=Google LLC(?:,|$)') {
        throw 'Expected a valid Google LLC digital signature.'
    }
}
function Get-ChromeMsiHash {
    # Google updates this URL independently of the community package release.
    $download=Join-Path $Root ("Chrome-{0}.msi" -f [guid]::NewGuid())
    try {
        Invoke-WebRequest -UseBasicParsing -Uri 'https://dl.google.com/dl/chrome/install/googlechromestandaloneenterprise64.msi' -OutFile $download -TimeoutSec 600
        Assert-GoogleSignature $download
        return (Get-FileHash -LiteralPath $download -Algorithm SHA256).Hash
    } finally {
        if (Test-Path -LiteralPath $download) {Remove-Item -LiteralPath $download -Force}
    }
}
function Install-One([string]$Id) {
    if ($Id -eq 'sql-server-2025' -and (Get-Service MSSQLSERVER -ErrorAction SilentlyContinue)) {
        Write-Status 'Default SQL service present. Verify the edition before configuring it.'
        return
    }
    if ($Inventory[$Id]) {
        if ($Versions[$Id] -and $Inventory[$Id] -ne $Versions[$Id]) {
            throw "Existing $Id $($Inventory[$Id]) differs from $($Versions[$Id]). No automatic downgrade."
        }
        Write-Status "Found $Id $($Inventory[$Id])"
        return
    }
    if ($Id -eq 'iis-arr' -and !$Inventory['urlrewrite']) {throw 'URL Rewrite is required first.'}
    if ($Id -in 'urlrewrite','dotnet-10.0-windowshosting' -and !(Get-Service W3SVC -ErrorAction SilentlyContinue)) {throw 'IIS is required first.'}
    if ($Id -eq 'sql-server-2025' -and (Test-ServicingRestart)) {Request-SetupRestart 'SQL prerequisite'}
    $a=Get-InstallArgs $Id
    if ($Id -eq 'googlechrome') {
        $signedHash=Get-ChromeMsiHash
        Write-Status 'Using the SHA-256 of the current Google-signed 64-bit Enterprise MSI.'
        $a+=@("--checksum64=$signedHash",'--checksumtype64=sha256')
    }
    for ($n=0;$n -lt 3;$n++) {
        & $Choco @a
        $rc=$LASTEXITCODE
        if ($rc -ne 1618) {break}
        Start-Sleep -Seconds 25
    }
    if ($rc -in 3010,1641,350,1604) {Request-SetupRestart "$Id returned $rc"}
    if ($rc -ne 0) {throw "Chocolatey exit $rc. See chocolatey.log."}
    $script:Inventory=Get-Inventory
    if (!$Inventory[$Id] -or ($Versions[$Id] -and $Inventory[$Id] -ne $Versions[$Id])) {throw "Package verification failed for $Id"}
    if ($Id -in 'urlrewrite','iis-arr','dotnet-10.0-windowshosting') {$script:DidChange=$true}
    if (Test-ServicingRestart) {Request-SetupRestart "$Id servicing"}
}
function Set-JavaChoice {
    $j=Get-ChildItem "$env:ProgramFiles\Microsoft" -Directory -Filter 'jdk-21*' | Where-Object {Test-Path "$($_.FullName)\bin\javac.exe"} | Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if (!$j) {throw 'Microsoft JDK 21 not found.'}
    $env:JAVA_HOME=$j.FullName
    [Environment]::SetEnvironmentVariable('JAVA_HOME',$env:JAVA_HOME,'Machine')
    [Environment]::SetEnvironmentVariable('JAVA21_HOME',$env:JAVA_HOME,'Machine')
    $j17=Get-ChildItem "$env:ChocolateyInstall\lib\openjdk","$env:SystemDrive\tools","$env:ProgramFiles\OpenJDK" -Directory -Recurse -Filter 'jdk-17.0.2' -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($j17) {[Environment]::SetEnvironmentVariable('JAVA17_HOME',$j17.FullName,'Machine')}
}
function Get-HostNames {
    $names=@($Machine.ToLowerInvariant(),'localhost')
    try {$names+=[Net.Dns]::GetHostEntry('').HostName.ToLowerInvariant()} catch {}
    return @($names | Where-Object {$_ -match '^[a-zA-Z0-9.-]+$'} | Select-Object -Unique)
}
function Get-ServerCert([string]$Role,[string]$Store) {
    $friendly="DevServer2025 $Role $Machine"
    $storePath="Cert:\LocalMachine\$Store"
    $cert=Get-ChildItem $storePath | Where-Object {$_.FriendlyName -eq $friendly -and $_.HasPrivateKey -and $_.NotAfter -gt (Get-Date).AddDays(30)} |
        Sort-Object NotAfter -Descending | Select-Object -First 1
    if (!$cert) {
        $names=Get-HostNames
        $parts=@($names | ForEach-Object {"DNS=$_"})
        $ips=@('127.0.0.1','::1')+@(Get-NetIPAddress -AddressFamily IPv4 -AddressState Preferred | Where-Object {$_.IPAddress -notmatch '^(169\.254\.|127\.)'} | Select-Object -ExpandProperty IPAddress)
        $parts+=@($ips | Select-Object -Unique | ForEach-Object {"IPAddress=$_"})
        $subject=if ($Role -eq 'SQL') {$Machine} else {'localhost'}
        $settings=@{
            Type='Custom'; Subject="CN=$subject"; FriendlyName=$friendly
            TextExtension=@(('2.5.29.17={text}'+($parts -join '&')),'2.5.29.37={text}1.3.6.1.5.5.7.3.1')
            KeyUsage=@('DigitalSignature','KeyEncipherment'); KeyAlgorithm='RSA'; KeyLength=2048
            HashAlgorithm='SHA256'; KeyExportPolicy='NonExportable'; NotAfter=(Get-Date).AddYears(10)
            CertStoreLocation='Cert:\LocalMachine\My'
            Provider='Microsoft RSA SChannel Cryptographic Provider'; KeySpec='KeyExchange'
        }
        $cert=New-SelfSignedCertificate @settings
        if ($Store -ne 'My') {
            Move-Item -LiteralPath "Cert:\LocalMachine\My\$($cert.Thumbprint)" -Destination $storePath
            $cert=Get-Item "$storePath\$($cert.Thumbprint)"
        }
    }
    if (!(Test-Path "Cert:\LocalMachine\Root\$($cert.Thumbprint)")) {
        $trust=New-Object Security.Cryptography.X509Certificates.X509Store('Root','LocalMachine')
        $trust.Open('ReadWrite')
        try {$trust.Add([Security.Cryptography.X509Certificates.X509Certificate2]::new($cert.RawData))} finally {$trust.Close()}
    }
    Write-Status "$Role certificate expires $($cert.NotAfter.ToString('yyyy-MM-dd'))"
    return $cert
}
function Test-LocalWeb {
    foreach ($name in Get-HostNames) {
        $client=New-Object Net.Sockets.TcpClient
        try {
            $client.Connect('127.0.0.1',443)
            $ssl=[Net.Security.SslStream]::new($client.GetStream(),$false)
            $ssl.AuthenticateAsClient($name)
            $leaf=Get-Item "Cert:\LocalMachine\WebHosting\$($ssl.RemoteCertificate.GetCertHashString())"
            if ($leaf.FriendlyName -ne "DevServer2025 IIS $Machine") {throw 'Unexpected IIS certificate.'}
            $ssl.Dispose()
        } finally {$client.Dispose()}
    }
    $result=Invoke-WebRequest -Uri 'https://localhost/' -UseBasicParsing -TimeoutSec 15
    Write-Status "HTTPS localhost $($result.StatusCode)"
}
function Set-LocalWeb {
    Import-Module WebAdministration
    if (!(Test-Path "IIS:\Sites\$SiteName")) {throw 'Default Web Site is missing.'}
    $bindings=@(Get-WebBinding -Protocol https | Where-Object {$_.bindingInformation -match ':443:'})
    $binding=Get-WebBinding -Name $SiteName -Protocol https | Where-Object {$_.bindingInformation -eq '*:443:'}
    if ($bindings.Count -gt 1 -or ($bindings.Count -and !$binding)) {throw 'Existing HTTPS binding on port 443 requires review.'}
    if ($binding -and $binding.certificateHash) {
        $old=Get-Item "Cert:\LocalMachine\$($binding.certificateStoreName)\$($binding.certificateHash)"
        if ($old.FriendlyName -notlike 'DevServer2025 IIS *') {throw 'Existing certificate is managed externally.'}
    } else {
        if (Test-Path 'IIS:\SslBindings\0.0.0.0!443') {throw 'An existing HTTP.sys certificate requires review.'}
    }
    $crt=Get-ServerCert IIS WebHosting
    if (!$binding) {
        New-WebBinding -Name $SiteName -Protocol https -Port 443 -IPAddress '*'
        $binding=Get-WebBinding -Name $SiteName -Protocol https | Where-Object {$_.bindingInformation -eq '*:443:'}
    }
    if ($binding.certificateHash -ne $crt.Thumbprint) {
        try {$binding.AddSslCertificate($crt.Thumbprint,'WebHosting')}
        catch {if ($old) {$binding.AddSslCertificate($old.Thumbprint,'WebHosting')}; throw}
    }
    if ((Get-Website -Name $SiteName).State -ne 'Started') {Start-Website -Name $SiteName}
    Test-LocalWeb
}

function Invoke-Db([string]$Query,[switch]$Tls) {
    $server='lpc:.'
    $security='Encrypt=False'
    if ($Tls) {$server="tcp:$Machine,1433";$security='Encrypt=True;TrustServerCertificate=False'}
    $db=[System.Data.SqlClient.SqlConnection]::new("Server=$server;Database=master;Integrated Security=True;Connect Timeout=8;Pooling=False;$security")
    try {
        $db.Open()
        $cmd=$db.CreateCommand()
        $cmd.CommandText=$Query
        return $cmd.ExecuteScalar()
    } finally {$db.Dispose()}
}
function Wait-Engine {
    for ($n=0;$n -lt 18;$n++) {
        try {$id=Invoke-Db "SELECT CONVERT(varchar(5),SERVERPROPERTY('ProductMajorVersion'))+' '+CONVERT(varchar(120),SERVERPROPERTY('Edition'))"; break}
        catch {if ($n -eq 17) {throw}; Start-Sleep 5}
    }
    if ($id -notmatch '^17 .*Developer') {throw "Refusing to modify this instance - $id"}
    Write-Status "SQL engine $id"
}
function Restart-Engine {
    $agent=(Get-Service SQLSERVERAGENT -ErrorAction SilentlyContinue).Status -eq 'Running'
    if ($agent) {Stop-Service SQLSERVERAGENT}
    if ((Get-Service MSSQLSERVER).Status -eq 'Running') {Stop-Service MSSQLSERVER}
    Start-Service MSSQLSERVER
    Wait-Engine
    if ($agent) {Start-Service SQLSERVERAGENT}
}
function Test-Engine {
    $value=Invoke-Db -Tls "SELECT CONVERT(nvarchar(128),@@SERVERNAME)+'|'+encrypt_option FROM sys.dm_exec_connections WHERE session_id=@@SPID"
    if ($value -ne "$Machine|TRUE") {throw "Unexpected SQL name or encryption flag - $value"}
    Write-Status "Verified SQL TLS with name validation on $Machine"
}
function Set-Engine {
    $svc=Get-CimInstance Win32_Service -Filter "Name='MSSQLSERVER'"
    if (!$svc) {throw 'Default SQL Server instance missing.'}
    if ($svc.State -ne 'Running') {Start-Service MSSQLSERVER}
    Wait-Engine
    $instance=(Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Microsoft SQL Server\Instance Names\SQL').MSSQLSERVER
    if ($instance -notlike 'MSSQL17.*') {throw 'Unexpected registry instance ID.'}
    $reg="HKLM:\SOFTWARE\Microsoft\Microsoft SQL Server\$instance\MSSQLServer\SuperSocketNetLib"
    $previous=(Get-ItemProperty -LiteralPath $reg).Certificate
    if ($previous) {
        $prior=Get-Item "Cert:\LocalMachine\My\$previous"
        if ($prior.FriendlyName -notlike 'DevServer2025 SQL *') {throw 'Refusing to replace a third-party SQL certificate.'}
    }
    $oldName=Invoke-Db "SELECT name FROM sys.servers WHERE server_id=0"
    $rename=($Machine -ne $oldName)
    if ($rename) {
        if ($Mode -ne 'Clone' -or $Machine -ne $NewName -or $oldName -notmatch '^[A-Za-z0-9-]+$') {throw "Unexpected SQL identity $oldName. Review clone settings."}
        if ((Invoke-Db "SELECT COUNT(*) FROM sys.servers WHERE server_id>0") -ne 0) {throw 'Review linked servers before renaming.'}
        [void](Invoke-Db "EXEC master.dbo.sp_dropserver @server=N'$oldName'")
        try {[void](Invoke-Db "EXEC master.dbo.sp_addserver @server=N'$Machine', @local='local'")}
        catch {[void](Invoke-Db "EXEC master.dbo.sp_addserver @server=N'$oldName', @local='local'");throw}
    }
    $cert=Get-ServerCert SQL My
    $keyPath=Join-Path "$env:ProgramData\Microsoft\Crypto\RSA\MachineKeys" $cert.PrivateKey.CspKeyContainerInfo.UniqueKeyContainerName
    $acl=Get-Acl $keyPath
    $rule=[Security.AccessControl.FileSystemAccessRule]::new($svc.StartName,'Read','Allow')
    $acl.AddAccessRule($rule)
    Set-Acl -LiteralPath $keyPath -AclObject $acl
    if ($previous -ne $cert.Thumbprint -or $rename) {
        Set-ItemProperty $reg -Name Certificate -Value $cert.Thumbprint.ToLowerInvariant()
        try {Restart-Engine; Test-Engine}
        catch {
            $fail=$_.Exception.Message
            Set-ItemProperty $reg -Name Certificate -Value ([string]$previous)
            Restart-Engine
            throw "Certificate change reverted. $fail"
        }
    } else {Test-Engine}
}
function Get-AiVersion($tool) {
    if ($tool.Package) {
        $pkg=Get-AppxPackage -Name $tool.Package | Where-Object {
            $_.PackageFamilyName -eq $tool.Family -and $_.Status -eq 'Ok'
        } | Select-Object -First 1
        return $pkg.Version
    }
    if ($tool.Program) {
        foreach ($folder in "$env:LOCALAPPDATA\Programs",$env:ProgramFiles) {
            $exe=Join-Path $folder $tool.Program
            if (Test-Path -LiteralPath $exe -PathType Leaf) {return (Get-Item -LiteralPath $exe).VersionInfo.ProductVersion}
        }
        return
    }
    $cmd=Get-Command $tool.Command -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if (!$cmd) {return}
    $exe=$cmd.Source
    $output=& $exe --version
    if ($LASTEXITCODE -ne 0 -or !($output -match '\d+\.\d+')) {throw "Version check failed for $exe"}
    return ($output | Select-Object -First 1)
}
function Add-AiFolder([string]$folder) {
    $key=[Microsoft.Win32.Registry]::CurrentUser.CreateSubKey('Environment')
    try {
        $raw=[string]$key.GetValue('Path','',[Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
        if ($folder -notin ([Environment]::ExpandEnvironmentVariables($raw) -split ';')) {
            $newPath=(@($raw.TrimEnd(';'),$folder) | Where-Object {$_}) -join ';'
            [Environment]::SetEnvironmentVariable('Path',$newPath,'User')
            if ($newPath -match '%[^%]+%') {$key.SetValue('Path',$newPath,[Microsoft.Win32.RegistryValueKind]::ExpandString)}
        }
    } finally {$key.Dispose()}
}
function Save-AiDownload($tool,$file) {
    & "$env:SystemRoot\System32\curl.exe" --proto '=https' --proto-redir '=https' -fsSL --connect-timeout 25 --max-time 1200 --retry 2 -o $file $tool.Url
    if ($LASTEXITCODE) {throw "Download failed ($LASTEXITCODE)"}
    if (!$tool.Package -and (!$tool.Hash -or (Get-FileHash -LiteralPath $file).Hash -ne $tool.Hash)) {
        throw 'SHA-256 mismatch. Check the release before retrying.'
    }
}
function Install-AiMsix($tool,$file) {
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zip=[IO.Compression.ZipFile]::OpenRead($file)
    try {
        $xml=New-Object Xml.XmlDocument
        $xml.XmlResolver=$null
        $xml.Load($zip.GetEntry('AppxManifest.xml').Open())
        $id=$xml.Package.Identity
        if ($id.Name -ne $tool.Package -or $id.ProcessorArchitecture -ne 'x64' -or $id.Publisher -notlike $tool.Publisher) {
            throw 'Unexpected MSIX identity.'
        }
    } finally {$zip.Dispose()}
    Add-AppxPackage -Path $file -ErrorAction Stop
}
function Install-CursorAgent($tool,$file) {
    $versions=Join-Path $tool.Folder 'versions'
    $dest=Join-Path $versions $tool.Release
    if (!(Test-Path -LiteralPath $dest)) {
        $null=New-Item -Path $versions -ItemType Directory -Force
        $stage=Join-Path $versions ('stage-'+[guid]::NewGuid().ToString('N'))
        $null=New-Item -Path $stage -ItemType Directory
        try {
            & "$env:SystemRoot\System32\tar.exe" -xf $file -C $stage
            if ($LASTEXITCODE) {throw 'Cursor CLI extraction failed.'}
            [IO.Directory]::Move("$stage\dist-package",$dest)
        } finally {
            if (!(Get-ChildItem -LiteralPath $stage -Force)) {[IO.Directory]::Delete($stage)}
        }
    }
    foreach ($name in 'node.exe','index.js','cursor-agent.ps1','cursor-agent.cmd') {
        if (!(Test-Path -LiteralPath "$dest\$name" -PathType Leaf)) {throw "Missing Cursor CLI file $name in $dest"}
    }
    foreach ($name in 'cursor-agent','agent') {
        foreach ($ext in 'ps1','cmd') {
            $target=Join-Path $tool.Folder "$name.$ext"
            if (!(Test-Path -LiteralPath $target)) {[IO.File]::Copy("$dest\cursor-agent.$ext",$target,$false)}
        }
    }
}
function Install-AiTool($tool) {
    if ($tool.Command) {
        $exe=Join-Path $tool.Folder $tool.Command
        if (Test-Path -LiteralPath $exe -PathType Leaf) {
            Add-AiFolder $tool.Folder
            return
        }
    }
    $ext=if ($tool.Package) {'msix'} elseif ($tool.Release) {'zip'} else {'exe'}
    $file=Join-Path $env:TEMP ('Dev2025-'+[guid]::NewGuid().ToString('N')+'.'+$ext)
    try {
        Save-AiDownload $tool $file
        if ($tool.Package) {Install-AiMsix $tool $file}
        elseif ($tool.Program) {
            $p=Start-Process -FilePath $file -ArgumentList $tool.Arguments -PassThru -Wait
            if ($p.ExitCode -ne 0) {throw "Installer exit $($p.ExitCode)"}
        } else {
            if ($tool.Release) {Install-CursorAgent $tool $file}
            else {
                $null=New-Item -Path $tool.Folder -ItemType Directory -Force
                [IO.File]::Copy($file,$exe,$false)
            }
            Add-AiFolder $tool.Folder
        }
    } finally {
        if (Test-Path -LiteralPath $file -PathType Leaf) {Remove-Item -LiteralPath $file -Force}
    }
}
function Invoke-AiTools([switch]$Install) {
    $oldPath=$env:Path
    try {
        foreach ($label in $AiTools.Keys) {
            $tool=$AiTools[$label]
            Invoke-Step "AI - $label" {
                $env:Path=[Environment]::GetEnvironmentVariable('Path','Machine')+';'+[Environment]::GetEnvironmentVariable('Path','User')
                $version=Get-AiVersion $tool
                if (!$version -and $Install) {
                    Install-AiTool $tool
                    $env:Path=[Environment]::GetEnvironmentVariable('Path','Machine')+';'+[Environment]::GetEnvironmentVariable('Path','User')
                    $version=Get-AiVersion $tool
                }
                if (!$version) {throw "Not detected for $env:USERNAME"}
                Write-Status "$Label $version"
            }
        }
    } finally {$env:Path=$oldPath}
}

function Test-Setup {
    Invoke-Step 'Time zone and source' {
        if ((Get-TimeZone).Id -ne $Tz) {throw 'Time zone mismatch.'}
        if (Confirm-ServerClock) {return}
        $canAdjust=($Mode -notin 'Verify','VerifyBase' -or $RepairClock)
        if ($canAdjust -and (Confirm-ServerClock -Resync)) {return}
        Confirm-WebClock -Adjust:$canAdjust -Maintenance:$RepairClock
    }
    Invoke-Step 'Windows components' {
        if ($SystemProfile -eq 'Windows11') {
            $missing=@(Get-ClientSelection | Where-Object State -ne Enabled | Select-Object -ExpandProperty FeatureName)
        } else {
            $installed=@(Get-WindowsFeature | Where-Object Installed | Select-Object -ExpandProperty Name)
            $missing=@($Features|Where-Object {$_ -notin $installed})
        }
        if ($missing.Count) {throw "Missing roles: $missing"}
        foreach ($s in 'W3SVC','WAS','aspnet_state') {if ((Get-Service $s).Status -ne 'Running') {throw "$s stopped"}}
    }
    Invoke-Step 'IIS native modules' {
        [xml]$app=Get-Content "$env:SystemRoot\System32\inetsrv\config\applicationHost.config" -Raw
        $modules=$app.configuration.'system.webServer'.globalModules.add.name
        foreach ($m in 'RewriteModule','ApplicationRequestRouting','AspNetCoreModuleV2') {
            if ($m -notin $modules) {throw "Module missing - $m"}
        }
    }
    if ($Mode -in 'Base','VerifyBase') {
        Invoke-Step 'Base without SQL service or kit certificates' {
            if (Get-Service -Name 'MSSQLSERVER','MSSQL$*' -ErrorAction SilentlyContinue) {throw 'SQL instance in base.'}
            if (Get-ChildItem Cert:\LocalMachine\My,Cert:\LocalMachine\WebHosting | Where-Object FriendlyName -like 'DevServer2025 *') {throw 'Kit certificates already exist.'}
            if ((Invoke-WebRequest -UseBasicParsing http://localhost/ -TimeoutSec 20).StatusCode -ne 200) {throw 'Local IIS HTTP check failed.'}
        }
    } else {
        Invoke-Step 'HTTPS' {Test-LocalWeb}
        Invoke-Step 'SQL Server 2025 Developer' {Wait-Engine; Test-Engine}
    }
    Invoke-Step 'PowerShell 7' {
        $pw=Get-PowerShell7Path
        if (!$pw) {throw 'PowerShell 7 missing (MSI and MSIX).'}
        $version=& $pw -NoLogo -NoProfile -NonInteractive -Command '$PSVersionTable.PSVersion.ToString()'
        if ($LASTEXITCODE -ne 0 -or !($version -match '^7\.')) {throw 'PowerShell check failed.'}
        Write-Status "PowerShell $version"
    }
    Invoke-Step 'LocalDB 2022' {
        $local="$env:ProgramFiles\Microsoft SQL Server\160\Tools\Binn\SqlLocalDB.exe"
        if (!(Test-Path $local)) {$local=(Get-Command SqlLocalDB.exe).Source}
        $output=& $local versions
        if (($output -join ' ') -notmatch '16\.0\.') {throw 'LocalDB 16 runtime missing.'}
    }
    Invoke-Step 'Google Chrome signature' {
        $browser=Join-Path $env:ProgramFiles 'Google\Chrome\Application\chrome.exe'
        Assert-GoogleSignature $browser
        Write-Status "Google Chrome $((Get-Item -LiteralPath $browser).VersionInfo.ProductVersion)"
    }
    Invoke-Step 'SDK 10' {
        $sdk=& "$env:ProgramFiles\dotnet\dotnet.exe" --list-sdks
        if (!($sdk -match '^10\.')) {throw '.NET 10 SDK not found.'}
    }
    Invoke-Step 'Package inventory' {
        $actual=Get-Inventory
        $bad=@(foreach ($id in $Packages) {
            if ($id -eq 'sql-server-2025') {continue}
            if (!$actual[$id] -or ($Versions[$id] -and $actual[$id] -ne $Versions[$id])) {$id}
        })
        if ($Staged) {$actual | ConvertTo-Json | Set-Content (Join-Path $Root 'packages.json') -Encoding UTF8}
        if ($bad.Count) {throw "Missing or mismatched packages - $bad"}
    }
}
function Find-Updates($Session) {
    $searcher=$Session.CreateUpdateSearcher()
    $searcher.Online=$true
    Write-Status 'Scanning Windows Update online'
    $scan=$searcher.Search("IsInstalled=0 and IsHidden=0 and Type='Software'")
    if ([int]$scan.ResultCode -ne 2) {throw "Windows Update search result $($scan.ResultCode)"}
    foreach ($u in $scan.Updates) {
        if ($u.BrowseOnly -or $u.Title -match 'Preview|Previa|Insider' -or
            ($u.Categories | Where-Object CategoryID -eq '3689bdc8-b205-4af4-8d4a-a63924c5e9d5')) {
            Write-Status "Skipped optional/upgrade: $($u.Title)"
        } else {$u}
    }
}
function Install-Updates {
    $session=New-Object -ComObject Microsoft.Update.Session
    for ($pass=1;$pass -le 8;$pass++) {
        if ((Test-ServicingRestart) -or (New-Object -ComObject Microsoft.Update.SystemInfo).RebootRequired) {Request-SetupRestart 'Windows Update pending'}
        $items=@(Find-Updates $session)
        if (!$items.Count) {Write-Status 'No applicable non-optional software updates left.';return}
        foreach ($u in $items) {
            Write-Status "Downloading $($u.Title)"
            if (!$u.EulaAccepted -or $u.InstallationBehavior.CanRequestUserInput) {throw 'Review license or interactive install in Windows Update.'}
            $set=New-Object -ComObject Microsoft.Update.UpdateColl
            [void]$set.Add($u)
            if (!$u.IsDownloaded) {
                $down=$session.CreateUpdateDownloader()
                $down.Updates=$set
                $res=$down.Download()
                if (!$u.IsDownloaded) {throw ('Download 0x{0:X8}' -f $res.GetUpdateResult(0).HResult)}
            }
            Write-Status "Installing $($u.Title)"
            $installer=$session.CreateUpdateInstaller()
            $installer.Updates=$set
            $result=$installer.Install()
            $one=$result.GetUpdateResult(0)
            Write-Status ('Result {0} 0x{1:X8} reboot {2}' -f $one.ResultCode,$one.HResult,$result.RebootRequired)
            if ($result.RebootRequired) {Request-SetupRestart 'Windows Update'}
            if ([int]$one.ResultCode -ne 2) {throw "Check Windows Update history for $($u.Title)"}
        }
    }
    throw 'Rescan after eight update passes.'
}
function Clear-BootstrapCopy {
    $dir=Join-Path $Root 'bootstrap-2.8.0'
    $zip="$dir.zip"
    $original=Join-Path $env:ProgramData 'chocolatey\lib\chocolatey\chocolatey.nupkg'
    if (!(Test-Path -LiteralPath $zip -PathType Leaf) -or !(Test-Path -LiteralPath $original -PathType Leaf)) {return}
    $expected='EE434A25EE80583A667647F117BD9D18DFCE4AEFBB3B17BF05F5A54A63641A93'
    foreach ($item in $zip,$original) {
        if ((Get-FileHash -LiteralPath $item).Hash -ne $expected) {return}
    }
    if (Test-Path -LiteralPath $dir) {
        if ((Get-Item -LiteralPath $dir).Attributes -band [IO.FileAttributes]::ReparsePoint) {return}
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $arc=[IO.Compression.ZipFile]::OpenRead($zip)
        try {
            $pending=New-Object 'Collections.Generic.Stack[string]'
            $pending.Push($dir)
            $dirs=New-Object 'Collections.Generic.Stack[string]'
            while ($pending.Count) {
                $path=$pending.Pop()
                $dirs.Push($path)
                foreach ($item in Get-ChildItem -LiteralPath $path -Force) {
                    if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) {continue}
                    if ($item.PSIsContainer) {$pending.Push($item.FullName);continue}
                    $name=$item.FullName.Substring($dir.Length+1).Replace('\','/')
                    $entry=$arc.GetEntry($name)
                    if (!$entry) {$entry=$arc.GetEntry($name.Replace('/','\'))}
                    if (!$entry -or $entry.Length -ne $item.Length) {continue}
                    $stream=$entry.Open()
                    try {$h=(Get-FileHash -InputStream $stream -Algorithm SHA256).Hash} finally {$stream.Dispose()}
                    if ((Get-FileHash -LiteralPath $item.FullName).Hash -eq $h) {Remove-Item -LiteralPath $item.FullName -Force}
                }
            }
            while ($dirs.Count) {
                $path=$dirs.Pop()
                if (!(Get-ChildItem -LiteralPath $path -Force)) {[IO.Directory]::Delete($path,$false)}
            }
        } finally {$arc.Dispose()}
    }
    Remove-Item -LiteralPath $zip
    Write-Status 'Removed redundant bootstrap downloads. Original Chocolatey package verified.'
}
function Clear-DevCache {
    if ((Test-ServicingRestart) -or (New-Object -ComObject Microsoft.Update.SystemInfo).RebootRequired) {throw 'Restart before cleanup.'}
    $session=New-Object -ComObject Microsoft.Update.Session
    if (@(Find-Updates $session).Count) {throw 'Finish Windows Update before cleanup.'}
    $before=(Get-Volume -DriveLetter C).SizeRemaining
    Write-Status "Free bytes before cleanup $before"
    & dism.exe /Online /Cleanup-Image /StartComponentCleanup /NoRestart
    if ($LASTEXITCODE -ne 0) {throw "DISM returned $LASTEXITCODE"}
    Clear-BootstrapCopy
    # Remove only reproducible installer downloads in the current user's temp folder.
    $cache=Join-Path $env:TEMP 'chocolatey'
    if (Test-Path -LiteralPath $cache -PathType Container) {
        $todo=New-Object 'Collections.Generic.Stack[string]'
        $todo.Push($cache)
        while ($todo.Count) {
            $dir=Get-Item -LiteralPath $todo.Pop()
            if ($dir.Attributes -band [IO.FileAttributes]::ReparsePoint) {continue}
            foreach ($file in Get-ChildItem -LiteralPath $dir.FullName) {
                if ($file.Attributes -band [IO.FileAttributes]::ReparsePoint) {continue}
                if ($file.PSIsContainer) {$todo.Push($file.FullName);continue}
                if ($file.Extension -in '.exe','.msi','.zip','.nupkg','.msix','.iso','.cab','.7z','.msu') {
                    Remove-Item -LiteralPath $file.FullName -ErrorAction Continue
                }
            }
        }
    }
    if (Get-Command Delete-DeliveryOptimizationCache -ErrorAction SilentlyContinue) {Delete-DeliveryOptimizationCache -Force -ErrorAction Continue}
    try {Optimize-Volume -DriveLetter C -ReTrim -ErrorAction Stop} catch {Write-Warning $_.Exception.Message}
    $after=(Get-Volume -DriveLetter C).SizeRemaining
    Write-Status "Free bytes after cleanup $after. Difference $($after-$before)"
}
# Optional template steps, kept separate from the unattended base and clone.
function Get-MaintenanceFolder {
    $path=Join-Path $env:ProgramFiles 'AGL-Manutencao'
    $item=[IO.Directory]::CreateDirectory($path)
    if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) {throw 'Unexpected maintenance link.'}
    return $path
}
function Set-LocalSessionState {
    $path=Get-MaintenanceFolder
    $reg=Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\aspnet_state\Parameters'
    if ($reg.Port -ne 42424 -or $reg.AllowRemoteConnection -ne 0) {throw 'Review ASP.NET State service port and remote connections.'}
    Start-WebServices
    $listener=@(Get-NetTCPConnection -LocalPort 42424 -State Listen)
    $pidState=(Get-CimInstance Win32_Service -Filter "Name='aspnet_state'").ProcessId
    if (!$listener.Count -or @($listener | Where-Object {$_.LocalAddress -notin '127.0.0.1','::1' -or $_.OwningProcess -ne $pidState}).Count) {
        throw 'Expected local ASP.NET State service only.'
    }
    $backup=Join-Path $path ('IIS-'+(Get-Date -Format 'yyyyMMdd-HHmmssfff'))
    New-Item -ItemType Directory -Path $backup | Out-Null
    $files=@{}
    foreach ($arch in 'Framework64','Framework') {
        $files[$arch]="$env:windir\Microsoft.NET\$arch\v4.0.30319\Config\web.config"
        [IO.File]::Copy($files[$arch],"$backup\$arch.bak",$false)
    }
    Write-Status "IIS backup $backup"
    $change={
        $ErrorActionPreference='Stop'
        Add-Type -AssemblyName System.Web
        $c=[System.Web.Configuration.WebConfigurationManager]::OpenWebConfiguration($null)
        $s=$c.GetSection('system.web/sessionState')
        if ($s.Mode -notin 'InProc','StateServer' -or
           ($s.Mode -eq 'StateServer' -and $s.StateConnectionString -ne 'tcpip=loopback:42424')) {
            throw 'Existing session provider requires manual review.'
        }
        $s.Mode='StateServer'
        $s.StateConnectionString='tcpip=loopback:42424'
        $s.StateNetworkTimeout=[TimeSpan]::FromSeconds(999999)
        $s.Timeout=[TimeSpan]::FromMinutes(99999)
        $s.Cookieless='UseCookies'
        $s.CookieName='ASP.NET_SessionId'
        $s.UseHostingIdentity=$true
        $s.CompressionEnabled=$false
        $s.RegenerateExpiredSessionId=$false
        $c.Save([System.Configuration.ConfigurationSaveMode]::Modified)
    }
    $edited=@()
    try {
        foreach ($arch in 'Framework','Framework64') {
            $sys=if ($arch -eq 'Framework') {'SysWOW64'} else {'System32'}
            if ((Get-FileHash $files[$arch]).Hash -ne (Get-FileHash "$backup\$arch.bak").Hash) {throw 'Concurrent configuration change.'}
            $encoded=[Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($change.ToString()))
            & "$env:windir\$sys\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -NonInteractive -EncodedCommand $encoded
            if ($LASTEXITCODE) {throw "Session state failed in $arch"}
            $edited+=$arch
            $s=([xml](Get-Content -LiteralPath $files[$arch] -Raw)).configuration.'system.web'.sessionState
            if ($s.mode -ne 'StateServer' -or $s.timeout -ne '99999' -or $s.stateNetworkTimeout -ne '999999') {throw 'Session verification failed.'}
        }
    } catch {
        foreach ($arch in $edited) {[IO.File]::Copy("$backup\$arch.bak",$files[$arch],$true)}
        throw
    }
}
function Install-DevOffice {
    $dir=Get-MaintenanceFolder
    $xml='<Configuration><Add OfficeClientEdition="64" Channel="Current"><Product ID="O365BusinessRetail"><Language ID="pt-br"/></Product></Add><Updates Enabled="TRUE" Channel="Current"/><Display Level="None" AcceptEULA="TRUE"/><Property Name="FORCEAPPSHUTDOWN" Value="FALSE"/><Property Name="AUTOACTIVATE" Value="0"/></Configuration>'
    $config="$dir\Office.xml"
    if ((Test-Path $config) -and (Get-Content $config -Raw).Trim() -ne $xml) {throw 'Review existing Office.xml.'}
    $key='HKLM:\SOFTWARE\Microsoft\Office\ClickToRun\Configuration'
    $inventory=Get-Inventory
    if (Test-Path $key) {
        if (!$inventory.ContainsKey('office365business')) {throw 'Existing Office is not managed by this kit.'}
    } else {
        if ($inventory.ContainsKey('office365business')) {throw 'Review partial Office installation.'}
        $previous=Get-ItemProperty 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*','HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*' -ErrorAction SilentlyContinue |
            Where-Object DisplayName -Match '^Microsoft (Office|365|Project|Visio)'
        if ($previous) {throw 'Review existing Office components first.'}
        Set-Content -LiteralPath $config -Value $xml -Encoding Ascii
        $short=(New-Object -ComObject Scripting.FileSystemObject).GetFile($config).ShortPath
        if ($short -match ' ') {throw 'Office requires a configuration path without spaces.'}
        & $Choco install office365business -y --no-progress --source $Feed --params "/configpath:$short" --execution-timeout=5400
        if ($LASTEXITCODE -notin 0,3010) {throw "Office exit $LASTEXITCODE"}
    }
    $o=Get-ItemProperty $key
    if ($o.ProductReleaseIds -ne 'O365BusinessRetail' -or $o.ClientCulture -ne 'pt-br' -or $o.Platform -ne 'x64' -or $o.UpdatesEnabled -ne 'True') {throw 'Review Office edition, language and updates.'}
    if (!(Test-Path $config)) {Set-Content -LiteralPath $config -Value $xml -Encoding Ascii}
    foreach ($app in 'WINWORD','EXCEL','POWERPNT','OUTLOOK') {
        if (!(Test-Path "$env:ProgramFiles\Microsoft Office\root\Office16\$app.exe")) {throw "Missing $app"}
    }
}
function Install-ProfileTools {
    foreach ($id in 'Anomaly.OpenCode','Anomaly.OpenCode.Desktop') {
        & winget.exe list --id $id --exact --source winget --disable-interactivity --accept-source-agreements | Out-Null
        if ($LASTEXITCODE -eq 0) {continue}
        & winget.exe install --id $id --exact --scope user --source winget --silent --accept-package-agreements --accept-source-agreements --disable-interactivity
        if ($LASTEXITCODE -ne 0) {throw "WinGet $id exit $LASTEXITCODE"}
    }
    $grok="$env:USERPROFILE\.grok\bin\grok.exe"
    if (!(Test-Path $grok)) {
        if (!$GrokInstaller -or !$GrokSha256) {throw 'Supply the reviewed official Grok Windows installer and SHA-256, or install Grok first.'}
        $file=Get-Item -LiteralPath $GrokInstaller
        if ($file.Extension -ne '.ps1' -or (Get-FileHash $file.FullName).Hash -ne $GrokSha256) {throw 'Grok installer mismatch.'}
        & $PSExe -NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -File $file.FullName
        if ($LASTEXITCODE -or !(Test-Path $grok)) {throw 'Check the Grok CLI installation.'}
    }
    & $grok --version
    if ($LASTEXITCODE) {throw 'Grok CLI check failed.'}
}
function Disable-ArcTrayStartup {
    $key='HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run'
    $name='AzureArcSetup'
    $run=Get-Item -LiteralPath $key
    $entry=$run.GetValue($name)
    if (!$entry) {return}
    $expected="$env:SystemRoot\AzureArcSetup\Systray\AzureArcSysTray.exe"
    if ($entry.Trim('"') -ne $expected -or $run.GetValueKind($name) -ne 'ExpandString') {throw 'Review nonstandard AzureArcSetup startup entry.'}
    $entry=$run.GetValue($name,$null,'DoNotExpandEnvironmentNames')
    $backup=Join-Path (Get-MaintenanceFolder) 'AzureArcSetup-Run.txt'
    if (!(Test-Path $backup)) {Set-Content -LiteralPath $backup -Value $entry -Encoding Unicode}
    if ((Get-Content -LiteralPath $backup -Raw).Trim() -ne $entry) {throw 'Check startup backup first.'}
    Remove-ItemProperty -LiteralPath $key -Name $name
    if ((Get-Item -LiteralPath $key).GetValue($name)) {throw 'Azure Arc tray startup still present.'}
}
function Set-DevDesktop {
    $theme='HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize'
    if (!(Test-Path $theme)) {New-Item $theme -Force | Out-Null}
    foreach ($name in 'AppsUseLightTheme','SystemUsesLightTheme') {
        New-ItemProperty -Path $theme -Name $name -Value 0 -PropertyType DWord -Force | Out-Null
    }
    $folder="$env:LOCALAPPDATA\AGL\Identidade"
    [void][IO.Directory]::CreateDirectory($folder)
    $wall=Join-Path $folder 'Identidade-Desktop.ps1'
    $body=@'
# Wallpaper for the interactive user.
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName System.Windows.Forms
Add-Type -Namespace DesktopI9 -Name Native -MemberDefinition '[System.Runtime.InteropServices.DllImport("user32.dll", CharSet=System.Runtime.InteropServices.CharSet.Unicode, SetLastError=true)] public static extern bool SystemParametersInfo(int action, int param, string file, int flags);'
$computer = [Environment]::MachineName.ToUpperInvariant()
$ip = $null
for ($i=0; $i -lt 20; $i++) {
    $ips = foreach ($nic in [Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()) {
        if ($nic.OperationalStatus -ne 'Up' -or $nic.NetworkInterfaceType -eq 'Loopback') { continue }
        $properties = $nic.GetIPProperties()
        if ($properties.GatewayAddresses.Address.AddressFamily -notcontains 'InterNetwork') { continue }
        foreach ($entry in $properties.UnicastAddresses) {
            if ($entry.Address.AddressFamily -eq 'InterNetwork' -and $entry.Address.IPAddressToString -notlike '169.254.*') {
                $entry.Address.IPAddressToString
            }
        }
    }
    $ip = $ips | Sort-Object | Select-Object -First 1
    if ($ip) { break }
    Start-Sleep -Seconds 2
}
if (!$ip) { $ip = 'Sem IPv4' }
$size = [Windows.Forms.Screen]::PrimaryScreen.Bounds
$w = $size.Width
$h = $size.Height
$unit = [Math]::Min($w/16.0, $h/9.0)
$img = [Drawing.Bitmap]::new($w,$h)
$g = [Drawing.Graphics]::FromImage($img)
$font1 = [Drawing.Font]::new('Segoe UI Semibold',[single]($unit * 0.88),[Drawing.GraphicsUnit]::Pixel)
$font2 = [Drawing.Font]::new('Consolas',[single]($unit * 0.46),[Drawing.GraphicsUnit]::Pixel)
$fmt = [Drawing.StringFormat]::new()
$fmt.Alignment = 'Center'
$fmt.LineAlignment = 'Center'
$file = Join-Path $PSScriptRoot 'Identidade.bmp'
try {
    $g.Clear([Drawing.Color]::Black)
    $g.TextRenderingHint = 'AntiAliasGridFit'
    $g.DrawString($computer,$font1,[Drawing.Brushes]::White,[single]($w*0.58),[single]($h*0.45),$fmt)
    $g.DrawString($ip,$font2,[Drawing.Brushes]::Gainsboro,[single]($w*0.58),[single]($h*0.45+$unit*0.86),$fmt)
    $img.Save($file,[Drawing.Imaging.ImageFormat]::Bmp)
} finally {
    $fmt.Dispose()
    $font1.Dispose()
    $font2.Dispose()
    $g.Dispose()
    $img.Dispose()
}
Set-ItemProperty 'HKCU:\Control Panel\Desktop' WallpaperStyle '6'
Set-ItemProperty 'HKCU:\Control Panel\Desktop' TileWallpaper '0'
Set-ItemProperty 'HKCU:\Control Panel\Colors' Background '0 0 0'
if (![DesktopI9.Native]::SystemParametersInfo(20,0,$file,3)) { throw 'Falha ao aplicar o papel de parede.' }
"$computer $ip $w x $h" | Set-Content (Join-Path $PSScriptRoot 'Identidade.txt') -Encoding UTF8
'@
    Set-Content -LiteralPath $wall -Value $body -Encoding UTF8
    $shell=New-Object -ComObject WScript.Shell
    $link=$shell.CreateShortcut(([Environment]::GetFolderPath('Startup')+'\Identidade do Windows.lnk'))
    $link.TargetPath=$PSExe
    $link.Arguments='-NoProfile -NonInteractive -WindowStyle Hidden -File "'+$wall+'"'
    $link.WorkingDirectory=$folder
    $link.Save()
    & $PSExe -NoProfile -NonInteractive -File $wall
    if ($LASTEXITCODE) {throw 'Desktop wallpaper failed.'}
    $desk=[Environment]::GetFolderPath('DesktopDirectory')
    $apps=Get-StartApps
    foreach ($app in 'Claude','ChatGPT','Grok Build','OpenCode') {
        $entry=$apps | Where-Object Name -eq $app | Select-Object -First 1
        if (!$entry -and $app -eq 'ChatGPT') {$entry=$apps | Where-Object AppID -like 'OpenAI.Codex_2p2nqsd0c76g0!*' | Select-Object -First 1}
        if (!$entry) {Write-Warning "Check Start Menu shortcut for $app";continue}
        if (!(Test-Path "$desk\$app.lnk")) {
            $link=$shell.CreateShortcut("$desk\$app.lnk")
            $link.TargetPath="$env:windir\explorer.exe"
            $link.Arguments='shell:AppsFolder\'+$entry.AppID
            $link.Save()
        }
    }
    if (!(Test-Path "$desk\Grok.lnk") -and !(Test-Path "$desk\Grok.url")) {
        $link=$shell.CreateShortcut("$desk\Grok.url")
        $link.TargetPath='https://grok.com/'
        $link.Save()
    }
    if (!(Test-Path "$desk\PowerShell 7.lnk")) {
        $link=$shell.CreateShortcut("$desk\PowerShell 7.lnk")
        $link.TargetPath=(Get-PowerShell7Path)
        $link.Save()
    }
    $file="$env:LOCALAPPDATA\Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState\settings.json"
    if (!(Test-Path $file)) {throw 'Open Terminal once to create its settings and retry.'}
    $json=[IO.File]::ReadAllText($file)
    $profile=($json | ConvertFrom-Json).profiles.list | Where-Object {$_.source -eq 'Windows.Terminal.PowershellCore' -and !$_.hidden} | Select-Object -First 1
    $pattern='("defaultProfile"\s*:\s*")\{?[a-f0-9-]{36}\}?(")'
    if (!$profile.guid -or [regex]::Matches($json,$pattern,'IgnoreCase').Count -ne 1) {throw 'Review Windows Terminal settings manually.'}
    $new=$json -replace $pattern,('$1'+$profile.guid+'$2')
    if (($new | ConvertFrom-Json).defaultProfile -ne $profile.guid) {throw 'Terminal profile mismatch.'}
    if ($new -ne $json) {
        [IO.File]::Copy($file,"$file.$(Get-Date -Format yyyyMMddHHmmss).bak",$false)
        [IO.File]::WriteAllText($file,$new,[Text.UTF8Encoding]::new($false))
    }
}
function Set-WeeklyIISCleanup {
    $dir=Get-MaintenanceFolder
    $path=Join-Path $dir 'Limpar-IIS-Dev.ps1'
    $body=@'
#requires -Version 5.1
# Local development only. Default IIS daily W3C files, no custom paths.
[CmdletBinding(SupportsShouldProcess)]
param()
$ErrorActionPreference='Stop'
$root=$env:SystemDrive+'\'
foreach ($part in 'inetpub','logs','LogFiles') {
    $root=Join-Path $root $part
    if (!(Test-Path -LiteralPath $root -PathType Container)) {return}
    if ((Get-Item -LiteralPath $root -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) {throw 'Unexpected IIS path link.'}
}
$cutoff=[datetime]::UtcNow.AddDays(-1)
$count=0
$bytes=0L
$busy=0
foreach ($site in Get-ChildItem -LiteralPath $root -Directory) {
    if ($site.Name -notmatch '^W3SVC[0-9]+$' -or ($site.Attributes -band [IO.FileAttributes]::ReparsePoint)) {continue}
    foreach ($file in Get-ChildItem -LiteralPath $site.FullName -File -Filter 'u_ex*.log') {
        if ($file.Name -notmatch '^u_ex[0-9]{6}\.log$' -or $file.LastWriteTimeUtc -ge $cutoff -or
            ($file.Attributes -band [IO.FileAttributes]::ReparsePoint)) {continue}
        if ($file.Name -in ('u_ex'+(Get-Date -Format yyMMdd)+'.log'),('u_ex'+[datetime]::UtcNow.ToString('yyMMdd')+'.log')) {continue}
        if (!$PSCmdlet.ShouldProcess($file.FullName,'Remove closed IIS development log')) {continue}
        try {
            $h=[IO.File]::Open($file.FullName,'Open','Read','None')
            $h.Dispose()
            Remove-Item -LiteralPath $file.FullName -ErrorAction Stop
            $count++
            $bytes+=$file.Length
        } catch [IO.IOException] { $busy++ }
    }
}
"Removed=$count Bytes=$bytes Busy=$busy"
'@
    [void][scriptblock]::Create($body)
    $name='AGL-IIS-Limpeza-Semanal'
    $old=Get-ScheduledTask -TaskPath '\' -TaskName $name -ErrorAction SilentlyContinue
    if ($old -and ($old.State -eq 'Running' -or $old.Actions.Arguments -notlike "*$path*")) {throw 'Review existing IIS task.'}
    [IO.File]::WriteAllText($path,$body,[Text.UTF8Encoding]::new($false))
    $action=New-ScheduledTaskAction -Execute $PSExe -WorkingDirectory $dir -Argument ('-NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy RemoteSigned -File "'+$path+'"')
    $trigger=New-ScheduledTaskTrigger -Weekly -WeeksInterval 1 -DaysOfWeek Sunday -At '03:00'
    $settings=New-ScheduledTaskSettingsSet -StartWhenAvailable -MultipleInstances IgnoreNew -ExecutionTimeLimit (New-TimeSpan -Minutes 30)
    $principal=New-ScheduledTaskPrincipal -UserId 'S-1-5-18' -LogonType ServiceAccount -RunLevel Highest
    Register-ScheduledTask -TaskName $name -Action $action -Trigger $trigger -Principal $principal -Settings $settings -Force | Out-Null
    if ((Get-ScheduledTask -TaskName $name).State -ne 'Ready') {throw 'Check weekly IIS cleanup.'}
}
function Set-LoginUpdates {
    $dir=Get-MaintenanceFolder
    $file="$dir\Atualizar-Login.ps1"
    $body=@'
#requires -Version 5.1
[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateSet('Maquina','Perfil')][string]$Area,
    [switch]$Conferir
)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$dir = if ($Area -eq 'Maquina') { $PSScriptRoot } else { "$env:LOCALAPPDATA\AGL-Manutencao" }
[IO.Directory]::CreateDirectory($dir) | Out-Null
$log = "$dir\$Area.log"
if ((Test-Path $log) -and (Get-Item $log).Length -gt 1MB) {
    [IO.File]::Copy($log,"$log.old",$true)
    [IO.File]::Delete($log)
}
$script:falhas = 0
function Registrar([string]$texto) {
    Add-Content -LiteralPath $log -Value "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') $texto" -Encoding UTF8
}
function Falha([string]$texto) {
    $script:falhas++
    Registrar "ERRO $texto"
}
function Ocupado([string[]]$nomes) {
    return [bool](Get-Process -Name $nomes -ErrorAction SilentlyContinue)
}
function Executar([string]$nome,[string]$exe,[string]$opcoes,[int]$limite=600) {
    # Sem entrada interativa. Apenas o resultado vai ao log.
    $proc = New-Object System.Diagnostics.Process
    $proc.StartInfo.FileName = $exe
    $proc.StartInfo.Arguments = $opcoes
    $proc.StartInfo.UseShellExecute = $false
    $proc.StartInfo.CreateNoWindow = $true
    $proc.StartInfo.RedirectStandardInput = $true
    $proc.StartInfo.RedirectStandardOutput = $true
    $proc.StartInfo.RedirectStandardError = $true
    try {
        Registrar "Inicio $nome"
        [void]$proc.Start()
        $proc.StandardInput.Close()
        $proc.BeginOutputReadLine()
        $proc.BeginErrorReadLine()
        if (!$proc.WaitForExit($limite*1000)) {
            Falha "$nome excedeu o prazo, processo mantido"
            throw 'Prazo'
        }
        $rc = $proc.ExitCode
        if ($rc -in 3010,1641) {
            Registrar "$nome requer reinicio ($rc)"
            throw 'Reinicio pendente'
        } elseif ($rc -eq 0 -or ($nome -like 'WinGet *' -and $rc -eq -1978335189)) {
            Registrar "OK $nome ($rc)"
        } else { Falha "$nome ($rc)" }
    } finally { $proc.Dispose() }
}
function AtualizarPacotes {
    $choco = 'C:\ProgramData\chocolatey\bin\choco.exe'
    $fixos = 'python','python3','python312','openjdk','sqllocaldb','sql-server-2025'
    Registrar "Chocolatey conferir. Preservar $fixos"
    $linhas = & $choco outdated --limit-output --no-color
    if ($LASTEXITCODE -notin 0,2) { throw "Chocolatey $LASTEXITCODE" }
    foreach ($linha in $linhas) {
        if ($linha -notmatch '^([\w.-]+)\|[^|]+\|[^|]+\|(true|false)$') { continue }
        $id = $Matches[1]
        if ($Matches[2] -eq 'true' -or $id -in $fixos) { Registrar "Fixo $id"; continue }
        if (!(Test-Path -LiteralPath "C:\ProgramData\chocolatey\lib\$id\$id.nuspec")) { continue }
        if ($Conferir) { Registrar "Disponivel $id"; continue }
        $op = "upgrade $id -y --no-progress --fail-on-not-installed --use-package-exit-codes"
        if ($id -eq 'office365business') {
            $cfg = (New-Object -ComObject Scripting.FileSystemObject).GetFile("$PSScriptRoot\Office.xml").ShortPath
            if ($cfg -notmatch '^[a-z]:[\\\w.~-]+$') { throw 'Office.xml' }
            $op += " --params `"/configpath:$cfg`""
        }
        Executar "Chocolatey $id" $choco $op 5400
    }
    Registrar 'Chocolatey conferido'
    $office = Get-ScheduledTask -TaskPath '\Microsoft\Office\' -TaskName 'Office Automatic Updates 2.0' -ErrorAction SilentlyContinue
    if ($office -and $office.State -eq 'Ready') {
        if (!$Conferir) { $office | Start-ScheduledTask }
        Registrar 'Office Click-to-Run habilitado'
    }
}
function AtualizarMsix([string]$nome,[string]$familia,[string]$url) {
    $atual = Get-AppxPackage -Name $nome | Where-Object PackageFamilyName -eq $familia
    if (!$atual) { Falha "MSIX $nome ausente"; return }
    Registrar "MSIX $nome $($atual.Version)"
    if ($Conferir) { return }
    if (Get-Process | Where-Object { $_.Path -like "$($atual.InstallLocation)\*" }) {
        Registrar "Adiado $nome em uso"
        return
    }
    $tmp = Join-Path $dir ([guid]::NewGuid().ToString()+'.msix')
    $etag = "$dir\$nome-$($atual.Version).etag"
    try {
        $opts = @('--fail','--silent','--location','--proto','=https','--max-time','900','--etag-save',"$tmp.tag")
        if (Test-Path $etag) { $opts += '--etag-compare',$etag }
        $http = & "$env:SystemRoot\System32\curl.exe" @opts -o $tmp -w '%{http_code}' $url
        if ($http -eq '304') { Registrar "$nome sem mudanca"; return }
        if ($LASTEXITCODE -ne 0 -or $http -ne '200') { throw 'Download' }
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $zip = [IO.Compression.ZipFile]::OpenRead($tmp)
        try {
            $reader = [IO.StreamReader]::new($zip.GetEntry('AppxManifest.xml').Open())
            try { $identidade = ([xml]$reader.ReadToEnd()).Package.Identity } finally { $reader.Dispose() }
        } finally { $zip.Dispose() }
        if ($identidade.Name -ne $nome -or $identidade.Publisher -ne $atual.Publisher) { throw 'Identidade' }
        if ([version]$identidade.Version -gt [version]$atual.Version) {
            if ((Get-AuthenticodeSignature -FilePath $tmp).Status -ne 'Valid') { throw 'Assinatura' }
            Add-AppxPackage -Path $tmp
            Registrar "Instalado $nome $($identidade.Version)"
        } elseif (Test-Path "$tmp.tag") { [IO.File]::Copy("$tmp.tag",$etag,$true) }
    } finally {
        [IO.File]::Delete($tmp)
        [IO.File]::Delete("$tmp.tag")
    }
}
function AtualizarPerfil {
    $wg = "$env:LOCALAPPDATA\Microsoft\WindowsApps\winget.exe"
    $modo = if ($Conferir) { 'list' } else { 'upgrade' }
    foreach ($id in 'Microsoft.PowerShell','Anomaly.OpenCode','Anomaly.OpenCode.Desktop') {
        $op = "$modo --id $id --exact --source winget --disable-interactivity --accept-source-agreements"
        if (!$Conferir) {
            if (($id -eq 'Microsoft.PowerShell' -and (Ocupado 'pwsh')) -or
                ($id -like 'Anomaly.*' -and (Ocupado @('opencode','opencode-desktop','opencode-cli')))) {
                Registrar "Adiado $id em uso"
                continue
            }
            $op += ' --silent --accept-package-agreements'
        }
        Executar "WinGet $id" $wg $op 1200
    }
    $clis = [ordered]@{
        claude = "$env:USERPROFILE\.local\bin\claude.exe"
        codex = "$env:LOCALAPPDATA\Programs\OpenAI\Codex\bin\codex.exe"
        grok = "$env:USERPROFILE\.grok\bin\grok.exe"
        agy = "$env:LOCALAPPDATA\agy\bin\agy.exe"
        'cursor-agent' = "$env:LOCALAPPDATA\cursor-agent\cursor-agent.cmd"
    }
    foreach ($nome in $clis.Keys) {
        $exe = $clis[$nome]
        if (!(Test-Path -LiteralPath $exe -PathType Leaf)) { Falha "$nome ausente"; continue }
        if ($Conferir) { Registrar "Encontrado $nome"; continue }
        if (Ocupado $nome) { Registrar "Adiado $nome em uso"; continue }
        if ($nome -eq 'cursor-agent') {
            Executar $nome "$env:SystemRoot\System32\cmd.exe" ('/d /s /c ""{0}" update --channel cursor"' -f $exe)
        } else { Executar $nome $exe 'update' }
    }
    try { AtualizarMsix 'Claude' 'Claude_pzs8sxrjxfjjc' 'https://claude.ai/api/desktop/win32/x64/msix/latest/redirect' }
    catch { Falha "Claude MSIX linha $($_.InvocationInfo.ScriptLineNumber)" }
    try { AtualizarMsix 'OpenAI.Codex' 'OpenAI.Codex_2p2nqsd0c76g0' 'https://persistent.oaistatic.com/codex-app-prod/ChatGPT-x64.msix' }
    catch { Falha "OpenAI MSIX linha $($_.InvocationInfo.ScriptLineNumber)" }
}
try {
    Registrar "Inicio $Area conferir=$Conferir"
    if (!$Conferir) {
        for ($i=0; $i -lt 60; $i++) {
            $ocupada = (Ocupado @('choco','setup','msiexec')) -or
                ((Get-ScheduledTask -TaskName DevServer2025-Resume -ErrorAction SilentlyContinue).State -eq 'Running') -or
                ($Area -eq 'Perfil' -and (Get-ScheduledTask -TaskName AGL-Atualizar-Maquina).State -eq 'Running')
            if (!$ocupada) { break }
            Start-Sleep -Seconds 30
        }
        if ($ocupada) { Registrar 'Adiado por instalacao em andamento'; exit 0 }
    }
    if ($Area -eq 'Maquina') { AtualizarPacotes } else { AtualizarPerfil }
} catch { Falha "Interrupcao linha $($_.InvocationInfo.ScriptLineNumber) $($_.Exception.GetType().Name)" }
Registrar "Fim $Area falhas=$script:falhas"
if ($script:falhas) { exit 1 }
exit 0
'@
    [void][scriptblock]::Create($body)
    $sid=[Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    foreach ($area in 'Maquina','Perfil') {
        $old=Get-ScheduledTask -TaskPath '\' -TaskName "AGL-Atualizar-$area" -ErrorAction SilentlyContinue
        if ($old -and ($old.State -eq 'Running' -or $old.Actions.Arguments -notlike "*$file*")) {throw "Review task $area"}
    }
    [IO.File]::WriteAllText($file,$body,[Text.UTF8Encoding]::new($false))
    foreach ($area in 'Maquina','Perfil') {
        $taskName="AGL-Atualizar-$area"
        $level=if ($area -eq 'Maquina') {'Highest'} else {'Limited'}
        $trigger=New-ScheduledTaskTrigger -AtLogOn -User $sid
        $trigger.Delay=if ($area -eq 'Maquina') {'PT1M'} else {'PT2M'}
        $principal=New-ScheduledTaskPrincipal -UserId $sid -LogonType Interactive -RunLevel $level
        $options=New-ScheduledTaskSettingsSet -MultipleInstances IgnoreNew -StartWhenAvailable -ExecutionTimeLimit (New-TimeSpan -Hours 4)
        $argsLine='-NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy RemoteSigned -File "'+$file+'" -Area '+$area
        $action=New-ScheduledTaskAction -Execute $PSExe -Argument $argsLine -WorkingDirectory $dir
        Register-ScheduledTask -TaskName $taskName -Action $action -Principal $principal -Trigger $trigger -Settings $options -Force | Out-Null
        if ((Get-ScheduledTask -TaskName $taskName).State -ne 'Ready') {throw "Task $taskName is not ready."}
    }
}

function Start-Install {
    Invoke-Step 'Sao Paulo time zone and Windows Time service' {Set-ServerClock}
    if (Confirm-ServerClock -Resync) {Write-Status 'OK    Clock synchronized'}
    else {
        try {Confirm-WebClock -Adjust}
        catch {Write-Status "PENDING Clock sync. $($_.Exception.Message) Will check again during verification."}
    }
    if ($Mode -eq 'Clone' -and $NewName -ne $Machine) {
        $key='HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon'
        $domain=(Get-ItemProperty -LiteralPath $key -Name DefaultDomainName -ErrorAction SilentlyContinue).DefaultDomainName
        Rename-Computer -NewName $NewName -Force
        if ($domain -eq $Machine) {Set-ItemProperty -LiteralPath $key -Name DefaultDomainName -Value $NewName}
        Request-SetupRestart "Apply $NewName"
    }
    if ($Mode -in 'Install','Base') {
        if (Test-ServicingRestart) {Request-SetupRestart 'Pending Windows servicing'}
        Invoke-Step 'IIS, WAS, WCF, MSMQ and .NET Framework' {Install-WebStack}
        Invoke-Step 'IIS services and ASP.NET State' {Start-WebServices}
        Invoke-Step 'WinGet Microsoft.PowerShell' {Install-PowerShell7}
        Install-PackageManager
        $script:Inventory=Get-Inventory
        $first=@('urlrewrite','iis-arr','dotnet-10.0-sdk','dotnet-10.0-windowshosting','sql-server-2025')
        foreach ($id in $first) {
            if ($Mode -eq 'Base' -and $id -eq 'sql-server-2025') {continue}
            Invoke-Step $id {Install-One $id}}
        if ($DidChange -and (Get-Service W3SVC -ErrorAction SilentlyContinue)) {
            Invoke-Step 'Reload IIS' {& "$env:windir\System32\iisreset.exe" /restart; if ($LASTEXITCODE) {throw "IIS reset exit $LASTEXITCODE"}}
        }
    }
    if ($Mode -eq 'Clone' -and !(Get-Service MSSQLSERVER -ErrorAction SilentlyContinue)) {
        Install-PackageManager
        $script:Inventory=Get-Inventory
        Invoke-Step 'SQL Server Developer on clone' {Install-One 'sql-server-2025'}
    }
    if ($Mode -ne 'Base') {
        Invoke-Step 'IIS certificate, ten years' {Set-LocalWeb}
        Invoke-Step 'SQL certificate, ten years' {Set-Engine}
    }
    if ($Mode -in 'Install','Base') {
        foreach ($id in $Packages) {
            if ($id -in $first) {continue}
            Invoke-Step $id {Install-One $id}
            if ($id -eq 'microsoft-openjdk-21') {Invoke-Step 'Select JDK 21 for Maven' {Set-JavaChoice}}
        }
    }
}
function Invoke-SetupChecks {
    if ($Mode -in 'SessionState','Template','LoginUpdates','IISCleanup') {return}
    if ($Mode -notin 'Update','Clean','Assistants') {Test-Setup}
    if ($Mode -in 'Install','Base','Assistants') {Invoke-AiTools -Install}
    elseif ($Mode -in 'Verify','VerifyBase' -and !$RepairClock) {Invoke-AiTools}
}
if ($Mode -eq 'Plan') {
    $target=if ($ProfileOS -eq 'Auto') {Get-DevPlatform} else {$ProfileOS}
    $planned=if ($target -eq 'Windows11') {$ClientFeatures} else {$Features}
    [pscustomobject]@{Platform=$target;TimeZone=$Tz;Features=$planned;WinGet='Microsoft.PowerShell';Packages=$Packages;AiComponents=@($AiTools.Keys);Versions=$Versions;CertificateYears=10;AutoRestart=[bool]$AutoRestart;Mode=$Mode;OptionalTemplate=@('IIS StateServer','office365business','Anomaly.OpenCode','Anomaly.OpenCode.Desktop','Grok CLI','Desktop','Azure Arc tray off','IISCleanup','LoginUpdates')}
    return
}
if ($Mode -eq 'HostPlan') {
    # Report only. Never reuse another VM's device paths or sector offsets.
    @(
      'Proxmox: verify node, VM name and ID, storage, active tasks, qm config and qm listsnapshot.',
      'Verify the signed vioserial driver. Check virtio-win-0.1.302.iso SHA256 303f7ae40dad495d6ae474fdc571df58958a4dbc5c37a522d80f9a203867949d.',
      'Install GuestAgent, then shut down normally. Save configuration, EFI, TPM and an independent disk copy.',
      'For an offline move, inspect GPT, encryption, NTFS, WinRE and both ReAgent.xml files read-only.',
      'Model a new GPT preserving identifiers and attributes. Place EFI, MSR, Recovery, Windows in physical order.',
      'Compare each copied region before adjusting NTFS boot offsets, WinRE references and recovery capacity.',
      'Verify GPT, WIM hash and the original for rollback. Never attach both copies with duplicate GUIDs.',
      'Enable QEMU Guest Agent and boot only from the new disk. Validate qm agent <ID> ping, Audit and WinRE.',
      'Run Rename before Autologon. Use unique names on clones before installing SQL and certificates.'
    )
    return
}
$SystemProfile=Get-DevPlatform
Assert-Target
if ($Mode -eq 'Rename') {
    if ($NewName -notmatch '^(?![0-9]+$)[A-Za-z0-9][A-Za-z0-9-]{0,13}[A-Za-z0-9]$') {throw 'Supply -NewName with 2 to 15 valid characters.'}
    if ((Get-CimInstance Win32_ComputerSystem).PartOfDomain -or (Get-Service -Name 'MSSQLSERVER','MSSQL$*' -ErrorAction SilentlyContinue)) {throw 'Use Rename before SQL installation on standalone systems only.'}
    if ($Machine -ne $NewName) {Rename-Computer -NewName $NewName -Confirm;Write-Host 'Check the result and restart Windows manually.'}
    return
}
if ($Mode -eq 'Autologon') {
    $binary=Join-Path $env:ProgramFiles 'Autologon64.exe'
    if (!(Test-Path -LiteralPath $binary)) {
        Invoke-WebRequest -UseBasicParsing 'https://live.sysinternals.com/Autologon64.exe' -OutFile $binary
    }
    $sig=Get-AuthenticodeSignature -LiteralPath $binary
    if ($sig.Status -ne 'Valid' -or $sig.SignerCertificate.Subject -notmatch '^CN=Microsoft Corporation,' -or (Get-Item $binary).VersionInfo.ProductName -ne 'Sysinternals Autologon') {throw 'Invalid Sysinternals Autologon binary.'}
    Write-Warning 'An administrator can retrieve the saved secret. Use Disable to remove autologon.'
    Start-Process -FilePath $binary
    return
}
if ($Mode -eq 'Audit') {Show-Base;return}
if ($Mode -eq 'Clock') {
    Set-ServerClock
    if (!(Confirm-ServerClock -Resync)) {Confirm-WebClock -Adjust}
    w32tm /query /status
    return
}
if ($Mode -eq 'GuestAgent') {Install-Guest;return}
if ($Mode -eq 'ExtendC') {
    $c=Get-Partition -DriveLetter C
    if (!$ConfirmExtend -or $env:SystemDrive -ne 'C:' -or !$c.IsBoot -or (Get-Volume -DriveLetter C).HealthStatus -ne 'Healthy') {throw 'Review Audit first. Healthy boot C: and -ConfirmExtend required.'}
    if (@(Get-Partition -DiskNumber $c.DiskNumber | Where-Object Offset -gt $c.Offset).Count) {throw 'Another partition follows C:. No change.'}
    $max=(Get-PartitionSupportedSize -DriveLetter C).SizeMax
    if ($max -gt $c.Size + 1MB) {Resize-Partition -DriveLetter C -Size $max -Confirm}
    Get-Partition -DriveLetter C
    return
}
$lock=[Threading.Mutex]::new($false,'Global\DevServer2025Setup')
try {$acquired=$lock.WaitOne(0)} catch [Threading.AbandonedMutexException] {$acquired=$true}
if (!$acquired) {throw 'Setup is already running.'}
try {
    [Net.ServicePointManager]::SecurityProtocol=[Net.SecurityProtocolType]::Tls12
    if ($Mode -in 'Template','SessionState','LoginUpdates','IISCleanup') {
        if (Get-ScheduledTask -TaskName $Task -ErrorAction SilentlyContinue) {throw 'Complete setup before changing the template.'}
        if ($Mode -in 'Template','SessionState') {Invoke-Step 'ASP.NET StateServer' {Set-LocalSessionState}}
        if ($Mode -in 'Template','IISCleanup') {Invoke-Step 'Weekly development IIS logs' {Set-WeeklyIISCleanup}}
        if ($Mode -eq 'Template') {
            Invoke-Step 'Disable Azure Arc tray startup' {Disable-ArcTrayStartup}
            Invoke-Step 'Microsoft 365 Apps for business' {Install-DevOffice}
            Invoke-Step 'OpenCode and Grok CLI' {Install-ProfileTools}
            Invoke-Step 'Desktop and Windows Terminal' {Set-DevDesktop}
        }
        if ($Mode -in 'Template','LoginUpdates' -and !$ErrorsFound.Count) {Invoke-Step 'Updates at login' {Set-LoginUpdates}}
    }
    if ($Mode -in 'Install','Base','Clone','Update') {
        Initialize-LocalCopy
        if (!$Resume) {
            0 | Set-Content (Join-Path $Root 'restart-count.txt') -Encoding Ascii
            if ($AutoRestart) {Set-ResumeTask}
        } else {Start-Sleep -Seconds 20}
        Save-Status 'Running'
        Write-Status "BEGIN $Mode on $Machine"
        if ($Mode -eq 'Update') {Install-Updates} else {Start-Install}
    }
    if ($Mode -eq 'Clean') {Initialize-LocalCopy;Save-Status 'Running';Write-Status 'BEGIN Clean';Clear-DevCache}
    Invoke-SetupChecks
    if ($Staged) {Clear-ResumeTask}
    if ($ErrorsFound.Count) {
        Write-Status "INCOMPLETE - $($ErrorsFound.Count) issues"
        foreach ($item in $ErrorsFound) {Write-Host $item -ForegroundColor Yellow}
        Save-Status 'Incomplete'
        $rcFinal=1
    } else {
        Write-Status 'COMPLETE - verification passed'
        Save-Status 'Complete'
        $rcFinal=0
    }
} catch {
    $ErrorsFound.Add($_.Exception.Message)
    Write-Status "STOPPED $($_.Exception.Message) at line $($_.InvocationInfo.ScriptLineNumber)"
    Save-Status 'Stopped'
    if ($Staged) {Clear-ResumeTask}
    $rcFinal=1
} finally {
    $lock.ReleaseMutex()
    $lock.Dispose()
}
exit $rcFinal
