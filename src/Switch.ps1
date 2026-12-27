# This module is shared between the single and multi-profile installers.
# The helper is compiled locally and launched exclusively by Clash's startup-script setting.
function Get-SwitchFiles([string]$Record) {
    $root=Join-Path ([IO.Path]::GetDirectoryName($Record)) 'Switch'
    $ps=Join-Path $root 'Start.ps1'
    $bat=Join-Path $root 'Start.bat'
    if ([IO.File]::Exists($ps) -and [IO.File]::Exists($bat)) {throw '检测到多个启动脚本，未覆盖现有文件。'}
    $start=if ([IO.File]::Exists($bat)) {$bat} else {$ps}
    [pscustomobject]@{
        Root=$root; Meta=(Join-Path $root 'switch-v1.json'); Start=$start
        Exe=(Join-Path $root 'NnuCampusSwitch.exe'); State=(Join-Path $root 'state.txt')
        Owner=(Join-Path $root 'active-port.txt')
    }
}
function Initialize-SwitchPaths {
    if ('NnuInstall.LocalPath' -as [type]) {return}
    Add-Type -TypeDefinition @'
using System;
using System.IO;
using System.Text;
using System.Runtime.InteropServices;
namespace NnuInstall {
    public static class LocalPath {
        [DllImport("kernel32.dll", CharSet=CharSet.Unicode, ExactSpelling=true)]
        static extern uint GetShortPathNameW(string value, StringBuilder output, uint capacity);
        [DllImport("kernel32.dll", CharSet=CharSet.Unicode, ExactSpelling=true)]
        static extern uint GetLongPathNameW(string value, StringBuilder output, uint capacity);
        public static string Expand(string path) {
            var buffer=new StringBuilder(32768);
            uint length=GetLongPathNameW(path,buffer,(uint)buffer.Capacity);
            if (length==0 || length>=buffer.Capacity) throw new IOException("Cannot expand local path.");
            return buffer.ToString();
        }
        public static string VerifiedShortFolder(string folder) {
            var buffer=new StringBuilder(32768);
            uint length=GetShortPathNameW(folder,buffer,(uint)buffer.Capacity);
            if (length==0 || length>=buffer.Capacity || !Directory.Exists(folder) ||
                !Expand(buffer.ToString()).Equals(Expand(folder),StringComparison.OrdinalIgnoreCase))
                throw new IOException("No verified short name.");
            return buffer.ToString();
        }
    }
}
'@
}
function Get-SwitchHook([string]$Start) {
    # Verge 2.6 launches the path as a PowerShell command. Only use a single path token.
    $allowed='^[a-zA-Z]:\\(?:[\p{L}\p{N}_.~-]+\\)+Start\.(?:ps1|bat)$'
    if ($Start -cmatch $allowed) {return $Start}
    if ($Start -cmatch '^[a-zA-Z]:\\' -and $Start -cmatch '\\Switch\\Start\.(?:ps1|bat)$') {
        try {
            # The existing LocalAppData directory is stable before and after installation.
            $state=[IO.Path]::GetDirectoryName([IO.Path]::GetDirectoryName($Start))
            $parent=[IO.Path]::GetDirectoryName($state)
            Assert-CampusPath $parent
            Initialize-SwitchPaths
            $short=[NnuInstall.LocalPath]::VerifiedShortFolder($parent)
            $candidate=$short+$Start.Substring($parent.Length)
            if ($candidate -cmatch $allowed) {return $candidate}
        } catch {}
    }
    throw '本机启动路径含特殊字符，且无法验证可用的 Windows 短路径。请保留原设置。'
}
function Test-SwitchProgramPath([string]$Actual,[string]$Expected) {
    if (-not $Actual -or -not $Expected) {return $false}
    if ($Actual -ieq $Expected) {return $true}
    Initialize-SwitchPaths
    return ([NnuInstall.LocalPath]::Expand($Actual) -ieq [NnuInstall.LocalPath]::Expand($Expected))
}
function Test-CampusSwitch([string]$Record) {
    if (-not $Record) {return $false}
    $files=Get-SwitchFiles $Record
    if ([IO.File]::Exists($files.Meta)) {return $true}
    if ([IO.File]::Exists($files.Start) -or [IO.File]::Exists($files.Exe) -or [IO.File]::Exists($files.Owner)) {
        throw '自动切换记录缺失。请核对本机 Switch 目录中的备份，未覆盖原设置。'
    }
    return $false
}
function Get-SwitchFields([string]$Text) {
    $m=[regex]::Matches($Text,'(?m)^startup_script:[ \t]*([^\r\n]*?)[ \t]*(?=\r?$)')
    if ($m.Count -ne 1) {throw '没有唯一的 Clash 启动脚本字段，保留原状。'}
    $entry=$m[0].Groups[1].Value
    if ($entry.Length -ge 2 -and $entry.StartsWith("'") -and $entry.EndsWith("'")) {$entry=$entry.Substring(1,$entry.Length-2)}
    $guard=[regex]::Matches($Text,'(?m)^enable_proxy_guard:[ \t]*([^\r\n]*)')
    return [pscustomobject]@{Line=$m[0].Value;Path=$entry;GuardOff=($guard.Count -eq 1 -and $guard[0].Groups[1].Value.Trim() -ceq 'false')}
}
function New-SwitchStart([string]$ExeHash,[string]$Digest,[switch]$Batch) {
    if ($ExeHash -cnotmatch '^[A-F0-9]{64}$' -or $Digest -cnotmatch '^[A-F0-9]{64}$') {throw '无效的程序校验值。'}
    if ($Batch) {
        $body=@'
@echo off
setlocal DisableDelayedExpansion
set "helper=%~dp0NnuCampusSwitch.exe"
if not exist "%helper%" exit /b 1
"%SystemRoot%\System32\certutil.exe" -hashfile "%helper%" SHA256 | "%SystemRoot%\System32\findstr.exe" /i /x /c:"__EXE__" >nul
if errorlevel 1 exit /b 2
start "" /b "%helper%" --follow-clash __PAC__ <nul >nul 2>&1
exit /b %errorlevel%
'@
        return ($body.Replace('__EXE__',$ExeHash).Replace('__PAC__',$Digest).Replace([string][char]13,'')+[char]10).Replace([string][char]10,([string][char]13+[char]10))
    }
    $body=@'
# NNU-Clash-Switch-v1. Invoked by Clash Verge, never registered with Windows startup.
$ErrorActionPreference='Stop'
$exe=[IO.Path]::Combine($PSScriptRoot,'NnuCampusSwitch.exe')
if (-not [IO.File]::Exists($exe) -or ([IO.File]::GetAttributes($exe) -band [IO.FileAttributes]::ReparsePoint)) {exit 1}
$sha=[Security.Cryptography.SHA256]::Create()
try {$actual=[BitConverter]::ToString($sha.ComputeHash([IO.File]::ReadAllBytes($exe))).Replace('-','')}
finally {$sha.Dispose()}
if ($actual -cne '__EXE__') {exit 2}
Start-Process -FilePath $exe -WorkingDirectory $PSScriptRoot -WindowStyle Hidden -ArgumentList '--follow-clash','__PAC__'
'@
    return ($body.Replace('__EXE__',$ExeHash).Replace('__PAC__',$Digest).Replace([string][char]13,'')+[char]10)
}
function Get-SwitchMeta($Files) {
    if (-not [IO.File]::Exists($Files.Meta)) {return}
    Assert-CampusPath $Files.Root
    Assert-CampusPath $Files.Meta
    if ((Get-Item -LiteralPath $Files.Meta -Force).Length -gt 2048) {throw '切换记录过大。'}
    $data=[IO.File]::ReadAllText($Files.Meta) | ConvertFrom-Json
    if ($data.Version -ne 1 -or $data.Original -cne 'startup_script: null' -or
        $data.ExeHash -cnotmatch '^[A-F0-9]{64}$' -or $data.Digest -cnotmatch '^[A-F0-9]{64}$') {throw '切换备份内容异常，未改动设置。'}
    foreach($file in $Files.Start,$Files.Exe) {Assert-CampusPath $file}
    if ((Get-FileHash -LiteralPath $Files.Exe -Algorithm SHA256).Hash -cne $data.ExeHash -or
        [IO.File]::ReadAllText($Files.Start) -cne (New-SwitchStart $data.ExeHash $data.Digest -Batch:($Files.Start.EndsWith('.bat')))) {
        throw '切换组件已被编辑，保留现状，请检查备份。'
    }
    return $data
}
function Get-SwitchInputs($Files,[string]$Source) {
    Assert-CampusPath $Source
    $pin='8E875E5D2297DE11FE2BCC5078AA8424F601308FE1E402FF4382B58F03BF009D'
    $code=[IO.File]::ReadAllText($Source).Replace([string][char]13,'')
    if ((Get-CampusDigest $code) -cne $pin) {throw '程序源码与版本不匹配，请重新解压完整包。'}
    $null=Get-SwitchHook $Files.Start
    $csc=Join-Path $env:SystemRoot 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
    if (-not [Environment]::Is64BitProcess -or -not [IO.File]::Exists($csc)) {throw '需要 Windows 自带的 64 位 .NET Framework C# 编译器。'}
    # The installer's process policy is temporary. Honor explicit restrictions.
    $policy='Undefined'
    foreach ($scope in 'MachinePolicy','UserPolicy','CurrentUser','LocalMachine') {
        $policy=[string](Get-ExecutionPolicy -Scope $scope)
        if ($policy -ne 'Undefined') {break}
    }
    if ($policy -eq 'Undefined') {
        # Stock Windows client. Use Verge's supported .bat entry, with no PowerShell policy change.
        foreach ($tool in 'certutil.exe','findstr.exe') {
            if (-not [IO.File]::Exists((Join-Path "$env:SystemRoot\System32" $tool))) {throw '找不到 Windows 文件校验工具，未修改启动设置。'}
        }
    } elseif ($policy -notin 'RemoteSigned','Unrestricted','Bypass') {
        throw '启动 Clash 时的 PowerShell 策略不支持本地脚本，或无法确认策略。保留原设置，未修改执行策略。'
    }
    return [pscustomobject]@{Code=$code;Compiler=$csc;Batch=($policy -eq 'Undefined')}
}
function New-SwitchFiles($Files,[string]$Digest,[string]$Source) {
    $parent=[IO.Path]::GetDirectoryName($Files.Root)
    Assert-CampusPath $parent
    if ([IO.Directory]::Exists($Files.Root)) {Assert-CampusPath $Files.Root}
    $prior=Get-SwitchMeta $Files
    if ($prior) {
        if ($prior.Digest -cne $Digest) {throw '校园清单与原切换设置不一致。请先撤回自动切换。'}
        return
    }
    foreach ($path in $Files.Start,$Files.Exe,$Files.State,$Files.Owner) {
        if (Test-Path -LiteralPath $path) {throw '发现未识别的同名文件，未覆盖。'}
    }
    $inputs=Get-SwitchInputs $Files $Source
    $csc=$inputs.Compiler
    $code=$inputs.Code
    if ($inputs.Batch) {$Files.Start=Join-Path $Files.Root 'Start.bat'}
    foreach ($name in 'Start.bat','Start.ps1') {
        if (Test-Path -LiteralPath (Join-Path $Files.Root $name)) {throw '存在其他启动入口，未覆盖。'}
    }
    [void][IO.Directory]::CreateDirectory($Files.Root)
    Assert-CampusPath $Files.Root
    $temp=Join-Path $Files.Root ([guid]::NewGuid().ToString('N'))
    $ok=$false
    $created=@()
    try {
        [IO.File]::WriteAllText(($temp+'.cs'),$code,[Text.UTF8Encoding]::new($false))
        $compiled=$temp+'.exe'
        & $csc /nologo /noconfig /optimize+ /platform:x64 /target:winexe /r:System.dll /r:System.Core.dll /warnaserror+ ('/out:'+$compiled) ($temp+'.cs')
        if ($LASTEXITCODE -ne 0 -or -not [IO.File]::Exists($compiled)) {throw '编译失败，未修改 Clash。'}
        $exeHash=(Get-FileHash -LiteralPath $compiled -Algorithm SHA256).Hash
        $content=New-SwitchStart $exeHash $Digest -Batch:$inputs.Batch
        [IO.File]::Move($compiled,$Files.Exe)
        $created+=$Files.Exe
        Set-CampusFile $Files.Start '' $content
        $created+=$Files.Start
        $data=[ordered]@{Version=1;Original='startup_script: null';ExeHash=$exeHash;Digest=$Digest}
        Set-CampusFile $Files.Meta '' ($data | ConvertTo-Json -Compress)
        $created+=$Files.Meta
        $check=Get-SwitchMeta $Files
        if ($check.Digest -cne $Digest) {throw '切换组件写入后复核失败。'}
        $ok=$true
    } finally {
        foreach($file in ($temp+'.cs'),($temp+'.exe')) {if ([IO.File]::Exists($file)) {[IO.File]::Delete($file)}}
        if (-not $ok) {foreach($file in $created) {if ([IO.File]::Exists($file)) {[IO.File]::Delete($file)}}}
    }
}
function Assert-SwitchStopped($Files) {
    if (Get-Process -Name 'clash-verge' -ErrorAction SilentlyContinue) {throw '请先从托盘退出 Clash Verge。'}
    foreach ($attempt in 1..12) {
        if (-not (Get-Process -Name 'NnuCampusSwitch' -ErrorAction SilentlyContinue)) {break}
        Start-Sleep -Milliseconds 500
    }
    if ((Get-Process -Name 'NnuCampusSwitch' -ErrorAction SilentlyContinue) -or [IO.File]::Exists($Files.Owner)) {
        throw '切换程序仍在退出或代理清理尚未完成。请保留备份，检查系统代理。'
    }
}
function Set-CampusSwitch {
    param([string]$AppDir,[string]$ListPath,[string]$Record,[string]$Source,[switch]$Restore)
    $files=Get-SwitchFiles $Record
    $file=Join-Path $AppDir 'verge.yaml'
    Assert-CampusPath $AppDir
    Assert-CampusPath $file
    $text=[IO.File]::ReadAllText($file,[Text.UTF8Encoding]::new($false,$true))
    $c=Get-CampusSettings $text
    $s=Get-SwitchFields $text
    $meta=Get-SwitchMeta $files
    $saved=Get-CampusBackup $Record
    $digest=Get-CampusDigest $c.body
    $hook=Get-SwitchHook $files.Start
    $bound=$s.Path -ceq $hook
    if (-not $meta -and $Restore -and -not $bound) {return}
    if ($meta -and -not $bound -and $s.Line -cne 'startup_script: null') {throw '启动脚本已被另行修改，保留现有设置。'}
    if (-not $saved -or -not $c.marker -or $saved.Digest -cne $digest -or ($meta -and $meta.Digest -cne $digest)) {
        throw '需先安装并核对校园 PAC。现有 PAC 或备份不匹配。'
    }
    if ($bound) {
        if (-not $meta -or $c.enable_system_proxy -cne 'false' -or $c.proxy_auto_config -cne 'true') {
            throw '已安装的启动脚本或代理开关发生变化，已保留修改。'
        }
    } elseif ($s.Line -cne 'startup_script: null' -or $c.enable_system_proxy -cne 'true' -or $c.proxy_auto_config -cne 'true') {
        throw '已有其他启动脚本或系统代理设置，未覆盖。'
    }
    if (-not $Restore) {
        if (-not $s.GuardOff) {throw '请先核对 Clash 的系统代理守卫。需保持关闭。'}
        if ($c.enable_tun_mode -cne 'true' -or $c.body -cne (New-CampusPac $ListPath)) {throw '请先检查虚拟网卡和已载入的校园清单。'}
        if ($bound) {Write-Host '随校园 VPN 切换已安装。';return}
    }
    Assert-OfflineVpn
    Assert-SwitchStopped $files
    if ($Restore) {
        if ($bound) {
            $updated=Edit-CampusSettings $text $c.block 'true' 'true'
            $updated=[regex]::Replace($updated,'(?m)^startup_script:[^\r\n]*',$meta.Original)
            if ((Get-SwitchFields $updated).Line -cne $meta.Original) {throw '还原内容异常。'}
            Set-CampusFile $file $text $updated
        }
        if ([IO.File]::Exists($files.State)) {
            Assert-CampusPath $files.State
            if ([IO.File]::ReadAllText($files.State) -cmatch '^\d+ [A-Za-z]+ \d{8}T\d{6}Z$') {[IO.File]::Delete($files.State)}
        }
        $null=Get-SwitchMeta $files
        foreach($f in $files.Start,$files.Exe,$files.Meta) {[IO.File]::Delete($f)}
        Write-Host '已撤回随校园 VPN 切换，恢复原校园 PAC 模式。'
        return
    }
    Assert-CampusSystemProxy
    New-SwitchFiles $files $digest $Source
    $hook=Get-SwitchHook $files.Start
    $updated=Edit-CampusSettings $text $c.block 'false' 'true'
    $updated=[regex]::Replace($updated,'(?m)^startup_script: null(?=\r?$)',('startup_script: '+$hook))
    $check=Get-SwitchFields $updated
    if ($check.Path -cne $hook -or (Get-CampusSettings $updated).body -cne $c.body) {throw '切换配置校验失败。'}
    Assert-OfflineVpn
    Assert-SwitchStopped $files
    Set-CampusFile $file $text $updated
    Write-Host '已安装随校园 VPN 切换。重新打开 Clash，保持规则模式、虚拟网卡开启，系统代理总开关保持关闭。'
}
function Get-EffectiveCampusPac {
    param([string]$AppDir,[string]$ListPath,[string]$Record)
    if (-not (Test-CampusSwitch $Record)) {return Get-CampusLive $AppDir $ListPath $Record}
    $f=Get-SwitchFiles $Record
    $m=Get-SwitchMeta $f
    $text=[IO.File]::ReadAllText((Join-Path $AppDir 'verge.yaml'))
    $s=Get-SwitchFields $text
    $c=Get-CampusSettings $text
    $b=Get-CampusBackup $Record
    if ($s.Path -cne (Get-SwitchHook $f.Start) -or -not $s.GuardOff -or $c.enable_system_proxy -cne 'false' -or $c.proxy_auto_config -cne 'true' -or
        -not $b -or $b.Digest -cne $m.Digest -or $c.body -cne (New-CampusPac $ListPath) -or (Get-CampusDigest $c.body) -cne $m.Digest) {
        throw '启动脚本、校园清单或代理设置已变化，未能验证随 VPN 切换。'
    }
    $cv=@(Get-Process -Name 'clash-verge' -ErrorAction SilentlyContinue)
    $agents=@(Get-Process -Name 'NnuCampusSwitch' -ErrorAction SilentlyContinue | Where-Object {$_.SessionId -eq [Diagnostics.Process]::GetCurrentProcess().SessionId})
    if ($cv.Count -ne 1 -or $agents.Count -ne 1 -or -not [IO.File]::Exists($f.State)) {throw '未发现随 Clash 启动的切换程序。请从托盘退出并重开 Clash，再检查启动脚本和本机策略。'}
    Assert-CampusPath $f.State
    if ((Get-Item -LiteralPath $f.State).Length -gt 128 -or [IO.File]::ReadAllText($f.State) -cnotmatch ('^'+$cv[0].Id+' ([A-Za-z]+) \d{8}T\d{6}Z$')) {
        throw '切换状态与当前 Clash 不一致，请稍后重试。'
    }
    $kind=$Matches[1]
    if ($kind -eq 'Conflict') {throw '检测到其他系统代理，未覆盖。请核对系统代理设置。'}
    if ($kind -notin 'Original','Campus') {throw "切换尚未完成（$kind）。请核对核心和网络状态后再试。"}
    $live=Get-TunStatus
    if (-not (Test-RoutingMode $live $true)) {throw '缺少兼容的 Clash 虚拟网卡或路由配置。'}
    $ec=@(Get-NetAdapter | Where-Object {$_.Status -eq 'Up' -and $_.InterfaceDescription -match '^Sangfor SSL VPN.*VNIC( #\d+)?$'} | ForEach-Object {$_.ifIndex})
    $hasRoutes=$false
    foreach ($index in $ec) {
        $v4=@(Get-NetIPAddress -AddressFamily IPv4 -InterfaceIndex $index -ErrorAction SilentlyContinue | Where-Object {
            $_.AddressState -eq 'Preferred' -and $_.IPAddress -notmatch '^(0\.|127\.|169\.254\.)'
        })
        if ($v4.Count -gt 0 -and ((Get-RouteIndex '202.119.108.140') -eq $index -or (Get-RouteIndex '202.119.108.15') -eq $index)) {$hasRoutes=$true}
    }
    if ($hasRoutes -ne ($kind -eq 'Campus')) {throw '实际校园选路和代理状态不同步。请等几秒重试。'}
    if ($kind -eq 'Campus') {
        $pac=Get-CampusLive $AppDir $ListPath $Record -Switched
        if (-not [IO.File]::Exists($f.Owner) -or [IO.File]::ReadAllText($f.Owner) -cne [string]([uri]$pac.Url).Port) {throw '无法确认本工具拥有当前 PAC 设置。'}
        Write-Host '校园 VPN 已连通，正在使用校园例外和 Clash 规则。'
        return $pac
    }
    Assert-CampusSystemProxy
    if ([IO.File]::Exists($f.Owner)) {throw '上次会话的代理还未清理完成，请稍后重试。'}
    Write-Host '校园 VPN 未连通。已关闭校园例外，保留原有 Clash 规则和虚拟网卡。'
    return [pscustomobject]@{Original=$true;Port=$live.Port;Count=0;Url=''}
}
