#Requires -Version 5.1
# Integration tests against temporary files. Fake only the desktop, VPN, DNS and network.
# Never launch a real client, call Restart Manager, register policies or request elevation.
$ErrorActionPreference='Stop'
$src=Join-Path (Split-Path -Parent $PSScriptRoot) 'src'
foreach ($piece in 'Profile','Clash','Dns','Campus','PacCheck','Switch','Preferences','Service','Fix','OneClick') {
    . (Join-Path $src ($piece+'.ps1'))
}
$script:checks=0
function Assert-Mock([bool]$Condition,[string]$Label) {
    if (-not $Condition) {throw "FAILED $Label"}
    $script:checks++
}
function Expect-MockFailure([string]$Pattern) {
    $failed=$false
    try {Install-NnuOneClick} catch {
        if ($_.Exception.Message -notmatch $Pattern) {throw}
        $failed=$true
    }
    Assert-Mock $failed ('expected failure '+$Pattern)
}
$parent=[IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\')
$id='nnu-quick-test-'+[guid]::NewGuid().ToString('N')
$root=Join-Path $parent $id
$appDir=Join-Path $root '模拟配置 (A&B)'
$stateDir=Join-Path $root 'state'
$statePath=Join-Path $stateDir 'state.json'
$pacState=Join-Path $stateDir 'pac-v1.json'
$jsFile=Join-Path $src 'NNU.js'
$switchSource=Join-Path $src 'CampusSwitch.cs'
$campusList=Join-Path (Split-Path -Parent $src) 'Campus.txt'
$jsDigest=(Get-FileHash -LiteralPath $jsFile -Algorithm SHA256).Hash
$profiles=Join-Path $appDir 'profiles'
$selected=Join-Path $appDir 'profiles.yaml'
$yaml=Join-Path $appDir 'verge.yaml'
$rendered=Join-Path $appDir 'clash-verge.yaml'
$config=Join-Path $appDir 'config.yaml'
$preferenceFile=Join-Path $stateDir 'preferences-v1.json'
$coreStock=@'
mode: rule
mixed-port: 7897
tun:
  enable: false
  stack: gvisor
  auto-route: true
  strict-route: false
log-level: info
'@
$scriptPath=Join-Path $profiles 'Script.js'
$original='function main(config) {return config;}'
$index=@'
current: campus
items:
- uid: Script
  type: script
  file: Script.js
- uid: campus
  type: remote
  file: campus.yaml
- uid: second
  type: local
  file: secondary.yaml
'@
$stock=@'
test: do-not-change
enable_tun_mode: true
enable_system_proxy: false
proxy_auto_config: false
enable_proxy_guard: false
startup_script: null
pac_file_content: |
  function FindProxyForURL(url, host) {
    return "PROXY 127.0.0.1:%mixed-port%; SOCKS5 127.0.0.1:%mixed-port%; DIRECT;";
  }
proxy_host: 127.0.0.1
extra: keep
'@
$cfg=@'
mode: rule
dns:
  enable: true
  enhanced-mode: fake-ip
  fake-ip-range: 198.18.0.1/16
tun:
  enable: true
  auto-route: true
'@
function Set-MockRendered([bool]$Patched) {
    $source=[IO.File]::ReadAllText($config)
    $client=Get-CampusSettings ([IO.File]::ReadAllText($yaml))
    $chosen=(Get-PreferenceSlot $source 'mode').Value.Trim([char]39,[char]34).ToLowerInvariant()
    $autoRoute=(Get-PreferenceSlot $source 'auto-route').Value
    $text=$cfg.Replace('mode: rule',('mode: '+$chosen)).Replace('auto-route: true',('auto-route: '+$autoRoute))
    if ($client.enable_tun_mode -ne 'true') {
        $text=[regex]::Replace($text,'(?ms)^dns:.*?^tun:','tun:').Replace('enable: true','enable: false')
    }
    if ($Patched) {
        $text+=[char]10+'  route-address:'
        foreach ($ip in Get-NnuRoutes) {$text+=[char]10+'  - '+$ip}
    }
    [IO.File]::WriteAllText($rendered,$text)
}
function Get-ExecutionPolicy {param($Scope) if ($Scope -eq 'CurrentUser') {return $script:policy};return 'Undefined'}
function Assert-QuickDesktop {}
$script:service='Running'
function Get-QuickServiceState {return $script:service}
function Open-QuickServiceBundle {
    if ($script:service -ne 'Missing') {throw 'unexpected service install'}
    return @{Streams=@();Installer='inert';Directory='fake';Arguments='test'}
}
function Assert-LocalSession {}
function Get-QuickClient {if ($script:open) {return [pscustomobject]@{Id=9999;Path='mock'}}}
function Get-QuickProgram {return [pscustomobject]@{Running=$script:open;Path='mock'}}
function Assert-QuickProgram {param($App) if ($App.Path -ne 'mock') {throw 'wrong app'}}
function Get-Process {
    param($Name,$ErrorAction)
    if ($Name -eq 'clash-verge') {return Get-QuickClient}
    if ($Name -eq 'NnuCampusSwitch' -and $script:open -and (Test-CampusSwitch $pacState)) {
        [pscustomobject]@{SessionId=[Diagnostics.Process]::GetCurrentProcess().SessionId;Path=(Get-SwitchFiles $pacState).Exe}
    }
}
function Start-Process {
    param($FilePath,$ArgumentList,$WorkingDirectory,$WindowStyle,[switch]$Wait,[switch]$PassThru,$ErrorAction)
    if ($FilePath -ne 'inert' -or $script:open -or $script:service -ne 'Missing' -or (Get-Backup)) {throw 'unexpected process launch'}
    $script:servicePrompts++
    if ($script:failure -eq 'service-cancel') {return [pscustomobject]@{ExitCode=1}}
    $script:service='Running'
    return [pscustomobject]@{ExitCode=0}
}
function Get-NetAdapter {return}
function Test-EasyConnect {return $script:vpn}
function Get-ItemProperty {
    param($LiteralPath)
    if ($LiteralPath -notlike '*Internet Settings') {throw 'unexpected registry read'}
    [pscustomobject]@{AutoConfigURL=$script:url;ProxyEnable=[int]$script:proxy;ProxyServer=$script:server}
}
function Get-NetTCPConnection {
    param($State,$LocalPort,$LocalAddress,$ErrorAction)
    if ($State -ne 'Listen' -or $LocalPort -notin 7897,33331) {throw 'unexpected port'}
    $pidMock=if ($script:wrongOwner) {555} elseif ($LocalAddress) {9999} else {777}
    [pscustomobject]@{OwningProcess=$pidMock;LocalAddress='127.0.0.1'}
}
function Get-ToolRule {
    param($Id,$Group='OpenAI')
    if ($Group -eq 'Web') {return $script:web}
    if ($script:dns -and $script:dns -cne $Id) {throw 'foreign DNS owner'}
    if ($script:dns) {return $true}
}
function Test-PolicyEffective {return [bool]$script:dns}
function Test-SystemAnswers {return ($script:failure -ne 'dns')}
function Assert-PolicyFree {if ($script:dns) {throw 'conflicting DNS'}}
function Set-ToolDns {
    param($Id,$Enable,$Group='OpenAI')
    if ($Group -ne 'OpenAI' -or (Get-Backup).Id -cne $Id) {throw 'unexpected DNS request'}
    if ($Enable) {
        $script:grants++
        if (-not $script:open -or -not (Test-RenderedRoutes) -or -not (Test-CampusSwitch $pacState)) {throw 'early DNS grant'}
        if ($script:failure -eq 'cancel') {throw 'cancelled at UAC'}
        $script:dns=$Id
    } else {$script:dns=''}
}
function Get-TunStatus {
    $routes=@()
    $table=@('0.0.0.0/0')
    if (Test-RenderedRoutes) {$routes=@(Get-NnuRoutes);$table=$routes}
    [pscustomobject]@{Index=7;Port=7897;Ready=$script:open;EcUp=$script:vpn;Table=$table;Tun=@{enable=$true;'route-address'=$routes}}
}
function Invoke-LocalCore {
    param([ref]$ServerProcessId)
    if ($null -ne $ServerProcessId) {$ServerProcessId.Value=777}
    $actual=(Get-PreferenceSlot ([IO.File]::ReadAllText($rendered)) 'mode').Value
    return [pscustomobject]@{mode=$actual;'mixed-port'=7897}
}
function Assert-FakeIp {param($Index) if ($Index -ne 7) {throw 'unexpected adapter'}}
function Assert-EndpointHealth {
    if ($script:failure -eq 'before') {throw 'network unavailable'}
    if ($script:failure -eq 'after' -and $script:dns) {throw 'network after DNS'}
}
function Suspend-QuickClient {
    param($Desktop)
    if (-not $script:open) {throw 'already closed'}
    if ($script:failure -eq 'refuse') {throw 'exit refused'}
    $script:stops++
    $script:open=$false
    $script:proxy=$false
    $script:url=''
    if ($script:failure -eq 'change') {[IO.File]::WriteAllText($selected,$index.Replace('current: campus','current: second'))}
}
function Resume-QuickClient {
    param($Desktop)
    if ($script:open) {throw 'duplicate startup'}
    if ($script:failure -eq 'start') {$script:failure='';throw 'failed to start'}
    $script:starts++
    $script:open=$true
    $now=Get-CampusSettings ([IO.File]::ReadAllText($yaml))
    $script:proxy=($now.enable_system_proxy -ceq 'true' -and $now.proxy_auto_config -ceq 'false')
    $script:url=if ($now.enable_system_proxy -ceq 'true' -and $now.proxy_auto_config -ceq 'true') {'http://127.0.0.1:33331/commands/pac'} else {''}
    Set-MockRendered ((Get-FileHash -LiteralPath $scriptPath).Hash -ceq $jsDigest)
    if (Test-CampusSwitch $pacState) {
        $files=Get-SwitchFiles $pacState
        [IO.File]::WriteAllText($files.State,'9999 Original 20260101T000000Z')
    }
}
function Assert-MockClean {
    Assert-Mock (-not (Get-Backup) -and -not (Test-NnuAutoRecord) -and -not (Test-CampusSwitch $pacState)) 'no leftover records'
    Assert-Mock (-not $script:dns -and [IO.File]::ReadAllText($scriptPath) -ceq $original) 'DNS and extension restored'
    Assert-Mock ((Get-FileHash -LiteralPath $yaml).Hash -ceq $stockHash) 'settings byte exact'
}
try {
    [void][IO.Directory]::CreateDirectory($profiles)
    [IO.File]::WriteAllText($selected,$index)
    [IO.File]::WriteAllText($scriptPath,$original)
    [IO.File]::WriteAllText($yaml,$stock,[Text.UTF8Encoding]::new($true))
    $stockHash=(Get-FileHash -LiteralPath $yaml).Hash
    [IO.File]::WriteAllText($config,$coreStock,[Text.UTF8Encoding]::new($true))
    $script:url=''
    $script:server='127.0.0.1:7897'
    $script:wrongOwner=$false
    Set-MockRendered $false
    $script:open=$true
    $script:policy='RemoteSigned'
    $script:starts=$script:stops=$script:grants=0
    $script:web=$script:vpn=$script:proxy=$false
    $script:failure=$script:dns=''
    $script:vpn=$true
    Expect-MockFailure 'EasyConnect'
    $script:vpn=$false
    $script:proxy=$true
    Expect-MockFailure 'Windows'
    $script:proxy=$false
    $script:policy='Restricted'
    Expect-MockFailure '策略'
    $script:policy='RemoteSigned'
    [IO.File]::WriteAllText($yaml,$stock.Replace('startup_script: null','startup_script: mine.ps1'))
    Expect-MockFailure '启动脚本'
    [IO.File]::WriteAllText($yaml,$stock.Replace('SOCKS5','CUSTOM'))
    Expect-MockFailure '自定义 PAC'
    [IO.File]::WriteAllText($yaml,$stock,[Text.UTF8Encoding]::new($true))
    [IO.File]::WriteAllText($scriptPath,'// private')
    Expect-MockFailure '已有内容'
    [IO.File]::Copy($jsFile,$scriptPath,$true)
    Expect-MockFailure '未重复安装'
    [IO.File]::WriteAllText($scriptPath,$original)
    [IO.File]::WriteAllText($rendered,$cfg.Replace('mode: rule','mode: unknown'))
    Expect-MockFailure '规则'
    [IO.File]::WriteAllText($rendered,($cfg+[char]10+'  route-exclude-address: [10.0.0.0/8]'))
    Expect-MockFailure '自定义虚拟路由'
    Set-MockRendered $false
    $script:dns='foreign'
    Expect-MockFailure 'conflicting DNS'
    $script:dns=''
    $script:failure='before'
    Expect-MockFailure 'network unavailable'
    $script:failure='refuse'
    Expect-MockFailure 'exit refused'
    Assert-Mock ($script:open -and $script:grants -eq 0 -and $script:stops -eq 0) 'preflight does not stop app or request admin access'
    Assert-MockClean
    $script:failure='change'
    Expect-MockFailure '配置或订阅已变'
    [IO.File]::WriteAllText($selected,$index)
    Assert-Mock ($script:open -and $script:starts -eq 1) 'restart original on race'
    Assert-MockClean
    foreach ($case in 'start','cancel','dns','after') {
        $script:failure=$case
        Expect-MockFailure '已撤回本次新增'
        Assert-MockClean
        Assert-Mock ($script:open -and -not (Test-RenderedRoutes)) ('recover original session '+$case)
    }
    $script:failure=''
    foreach ($running in $false,$true) {
        $script:open=$running
        $script:starts=$script:stops=$script:grants=0
        $script:policy=if ($running) {'RemoteSigned'} else {'Undefined'}
        Install-NnuOneClick
        $backup=Get-Backup
        $files=Get-SwitchFiles $pacState
        $static=Get-CampusBackup $pacState
        $mode=Get-SwitchMeta $files
        Assert-Mock ($script:open -and $script:starts -eq 1 -and $script:stops -eq [int]$running) 'exactly one start'
        Assert-Mock ($script:dns -ceq $backup.Id -and $script:grants -eq 1 -and (Test-GlobalTarget $backup)) 'one DNS prompt, multi-profile'
        Assert-Mock ($mode.Digest -ceq $static.Digest -and (Test-RenderedRoutes)) 'switch, PAC and routes installed'
        Assert-Mock ($files.Start.EndsWith('.bat') -eq (-not $running)) 'correct startup type'
        $installed=(Get-FileHash -LiteralPath $yaml).Hash
        Install-NnuOneClick
        Assert-Mock ($script:starts -eq 1 -and $script:grants -eq 1 -and (Get-FileHash -LiteralPath $yaml).Hash -ceq $installed) 'repeated installation is read-only'
        $script:open=$false
        Uninstall-NnuSwitch
        $existing=(Get-FileHash -LiteralPath $yaml).Hash
        $script:failure='start'
        Expect-MockFailure '已撤回本次新增'
        Assert-Mock ((Get-FileHash -LiteralPath $yaml).Hash -ceq $existing -and (Test-NnuAutoRecord) -and -not (Test-CampusSwitch $pacState)) 'failed upgrade preserves PAC'
        Assert-Mock ($script:dns -ceq $backup.Id -and (Get-Backup).Id -ceq $backup.Id -and -not $script:open) 'older base retained'
        $script:failure=''
        Install-NnuOneClick
        Assert-Mock ($script:grants -eq 1 -and (Test-CampusSwitch $pacState)) 'upgrade static PAC without another grant'
        $script:open=$false
        Uninstall-NnuAuto
        $script:web=$true
        Expect-MockFailure '运行 5'
        $script:web=$false
        Install-NnuOneClick
        Assert-Mock ($script:grants -eq 1 -and (Test-CampusSwitch $pacState)) 'upgrade existing multi-profile install'
        $script:open=$false
        Uninstall-NnuFix
        Set-MockRendered $false
        Assert-MockClean
    }
    # Simulate the vendor UAC independently of the later DNS prompt.
    $script:starts=$script:stops=$script:grants=$script:servicePrompts=0
    $script:service='Missing'
    $script:failure='service-cancel'
    $script:open=$false
    Expect-MockFailure '服务安装未完成'
    Assert-Mock ($script:servicePrompts -eq 1 -and $script:grants -eq 0 -and -not $script:open -and $script:starts -eq 0) 'service UAC declined with client already closed'
    Assert-MockClean
    $script:servicePrompts=0
    $script:open=$true
    Expect-MockFailure '服务安装未完成'
    Assert-Mock ($script:servicePrompts -eq 1 -and $script:grants -eq 0 -and $script:open -and $script:starts -eq 1) 'service UAC declined, original desktop reopened'
    Assert-MockClean
    $script:failure='cancel'
    Expect-MockFailure '已撤回本次新增'
    Assert-Mock ($script:servicePrompts -eq 2 -and $script:grants -eq 1 -and $script:service -ceq 'Running') 'DNS failure preserves installed vendor service'
    Assert-MockClean
    $script:failure=''
    Install-NnuOneClick
    Assert-Mock ($script:servicePrompts -eq 2 -and $script:grants -eq 2 -and $script:dns) 'second attempt does not prompt for the existing service'
    $script:open=$false
    Uninstall-NnuFix
    Assert-Mock ($script:service -ceq 'Running' -and $script:servicePrompts -eq 2) 'full restore leaves shared service untouched'
    Set-MockRendered $false
    Assert-MockClean
    # Start from disabled TUN, disabled auto-route, existing proxy and a non-rule mode.
    $crlf=[string][char]13+[char]10
    foreach ($kind in 'manual','PAC') {
        $script:open=$true
        $script:starts=$script:stops=$script:grants=0
        $script:proxy=($kind -eq 'manual')
        $script:url=if ($script:proxy) {''} else {'http://127.0.0.1:33331/commands/pac'}
        $oldMode=if ($script:proxy) {'global'} else {"'direct'"}
        $oldTun=if ($script:proxy) {'false'} else {'null'}
        $oldClient=$stock.Replace('enable_tun_mode: true',('enable_tun_mode: '+$oldTun)).Replace(
            'enable_system_proxy: false','enable_system_proxy: true').Replace('enable_proxy_guard: false','enable_proxy_guard: true')
        if (-not $script:proxy) {$oldClient=$oldClient.Replace('proxy_auto_config: false','proxy_auto_config: true')}
        $oldClient=$oldClient -replace '\r?\n',$crlf
        $oldConfig=$coreStock.Replace('mode: rule',('mode: '+$oldMode+' # saved')).Replace('auto-route: true','auto-route: false  # saved')
        $oldConfig=($oldConfig -replace '\r?\n',$crlf)+$crlf+'secret: never-copy-this'
        [IO.File]::WriteAllText($config,$oldConfig,[Text.UTF8Encoding]::new($true))
        [IO.File]::WriteAllText($yaml,$oldClient,[Text.UTF8Encoding]::new($true))
        $originalCore=(Get-FileHash -LiteralPath $config).Hash
        $originalClient=(Get-FileHash -LiteralPath $yaml).Hash
        Set-MockRendered $false
        $script:wrongOwner=$true
        Expect-MockFailure 'Windows 当前代理'
        $script:wrongOwner=$false
        if ($script:proxy) {
            $script:server='127.0.0.1:8080'
            Expect-MockFailure 'Windows 当前代理'
            $script:server='127.0.0.1:7897'
        } else {
            $script:url='http://127.0.0.1:33331/custom'
            Expect-MockFailure 'Windows 当前代理'
            $script:url='http://127.0.0.1:33331/commands/pac'
        }
        [IO.File]::WriteAllText($config,($oldConfig+$crlf+'mode: rule'))
        Expect-MockFailure '唯一识别 Clash 设置 mode'
        [IO.File]::WriteAllText($config,$oldConfig.Replace('  auto-route: false',('  auto-route: true'+$crlf+'  auto-route: false')))
        Expect-MockFailure '唯一识别 Clash 设置 auto-route'
        [IO.File]::WriteAllText($config,$oldConfig,[Text.UTF8Encoding]::new($true))
        [IO.File]::WriteAllText($rendered,$cfg.Replace('enable: true','enable: false').Replace('fake-ip-range: 198.18.0.1/16','fake-ip-range: 10.1.0.1/16'))
        Expect-MockFailure '地址池'
        Set-MockRendered $false
        Assert-Mock ($script:stops -eq 0 -and $script:grants -eq 0) ('unsupported states preserve '+$kind)
        $script:failure='cancel'
        Expect-MockFailure '已撤回本次新增'
        Assert-Mock ((Get-FileHash -LiteralPath $config).Hash -ceq $originalCore -and (Get-FileHash -LiteralPath $yaml).Hash -ceq $originalClient) ('UAC rollback exact '+$kind)
        Assert-Mock ($script:open -and ($script:proxy -or $script:url) -and -not [IO.File]::Exists($preferenceFile) -and -not (Get-Backup)) ('original proxy restored '+$kind)
        $script:failure=''
        Install-NnuOneClick
        $saved=[IO.File]::ReadAllText($preferenceFile)
        $user=Get-CampusSettings ([IO.File]::ReadAllText($yaml))
        $v=[IO.File]::ReadAllText($config)
        Assert-Mock ($v.Contains('mode: rule # saved') -and $v.Contains('  auto-route: true  # saved') -and $v.Contains('  enable: false')) ('mode and auto-route set, independent tun.enable '+$kind)
        Assert-Mock ($user.enable_tun_mode -ceq 'true' -and $user.enable_system_proxy -ceq 'false' -and (Get-SwitchFields ([IO.File]::ReadAllText($yaml))).GuardOff) ('TUN on and proxy off '+$kind)
        Assert-Mock (-not $script:proxy -and -not $script:url -and (Test-CampusSwitch $pacState) -and $script:dns) ('installed and live '+$kind)
        Assert-Mock ($saved -notmatch 'secret|never-copy-this|mixed-port|127\.0\.0\.1|startup_script|pac_file_content') ('minimal record '+$kind)
        $count=$script:starts
        Install-NnuOneClick
        Assert-Mock ($script:starts -eq $count -and $saved -ceq [IO.File]::ReadAllText($preferenceFile)) ('idempotent backup '+$kind)
        $script:open=$false
        [IO.File]::WriteAllText($preferenceFile,$saved.Replace((Get-Backup).Id,('9'*32)))
        $damaged=$false
        try {Uninstall-NnuFix} catch {$damaged=$_.Exception.Message -like '*参数备份*'}
        Assert-Mock ($damaged -and (Test-CampusSwitch $pacState) -and $script:dns) ('reject foreign owner before rollback '+$kind)
        [IO.File]::WriteAllText($preferenceFile,$saved)
        if ($kind -eq 'PAC') {
            # Re-running after a manual edit and failed restart must restore that attempt only.
            $edited=$v.Replace('mode: rule','mode: global').Replace('log-level: info','log-level: warning')
            [IO.File]::WriteAllText($config,$edited,[Text.UTF8Encoding]::new($true))
            $script:failure='start'
            Expect-MockFailure '已撤回本次新增'
            Assert-Mock ([IO.File]::ReadAllText($config) -ceq $edited -and [IO.File]::ReadAllText($preferenceFile) -ceq $saved) 'failed repair preserves prior installation'
            $script:failure=''
            Install-NnuOneClick
            $script:open=$false
            Uninstall-NnuAuto
            Assert-Mock ([IO.File]::Exists($preferenceFile) -and (Get-Backup) -and -not (Test-CampusSwitch $pacState)) 'option 7 keeps settings until 3'
        }
        Uninstall-NnuFix
        Assert-Mock ((Get-FileHash -LiteralPath $yaml).Hash -ceq $originalClient -and -not [IO.File]::Exists($preferenceFile)) ('verge.yaml restored byte for byte '+$kind)
        if ($kind -eq 'PAC') {
            Assert-Mock ([IO.File]::ReadAllText($config) -ceq $oldConfig.Replace('log-level: info','log-level: warning')) 'keep unrelated changes'
        } else {
            Assert-Mock ((Get-FileHash -LiteralPath $config).Hash -ceq $originalCore) 'config.yaml exact BOM CRLF restoration'
        }
        Assert-Mock (-not (Get-Backup) -and -not $script:dns) ('no orphan state '+$kind)
    }
    Write-Host "All $script:checks one-click checks passed."
} finally {
    if ([IO.Directory]::Exists($root) -and [IO.Path]::GetDirectoryName([IO.Path]::GetFullPath($root)) -eq $parent -and
        [IO.Path]::GetFileName($root) -ceq $id -and $id -cmatch '^nnu-quick-test-[a-f0-9]{32}$' -and
        -not ((Get-Item -LiteralPath $root -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        [IO.Directory]::Delete($root,$true)
    }
}
