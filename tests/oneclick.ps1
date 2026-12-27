#Requires -Version 5.1
# Integration tests against temporary files. Fake only the desktop, VPN, DNS and network.
# Never launch a real client, call Restart Manager, register policies or request elevation.
$ErrorActionPreference='Stop'
$src=Join-Path (Split-Path -Parent $PSScriptRoot) 'src'
foreach ($piece in 'Profile','Clash','Dns','Campus','PacCheck','Switch','Fix','OneClick') {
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
    $text=$cfg
    if ($Patched) {
        $text+=[char]10+'  route-address:'
        foreach ($ip in Get-NnuRoutes) {$text+=[char]10+'  - '+$ip}
    }
    [IO.File]::WriteAllText($rendered,$text)
}
function Get-ExecutionPolicy {param($Scope) if ($Scope -eq 'CurrentUser') {return $script:policy};return 'Undefined'}
function Assert-QuickDesktop {}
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
function Start-Process {throw 'unexpected process launch'}
function Get-NetAdapter {return}
function Test-EasyConnect {return $script:vpn}
function Get-ItemProperty {
    param($LiteralPath)
    if ($LiteralPath -notlike '*Internet Settings') {throw 'unexpected registry read'}
    [pscustomobject]@{AutoConfigURL='';ProxyEnable=[int]$script:proxy}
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
function Invoke-LocalCore {return [pscustomobject]@{mode='rule'}}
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
    if ($script:failure -eq 'change') {[IO.File]::WriteAllText($selected,$index.Replace('current: campus','current: second'))}
}
function Resume-QuickClient {
    param($Desktop)
    if ($script:open) {throw 'duplicate startup'}
    if ($script:failure -eq 'start') {$script:failure='';throw 'failed to start'}
    $script:starts++
    $script:open=$true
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
    [IO.File]::WriteAllText($yaml,$stock.Replace('enable_system_proxy: false','enable_system_proxy: true'))
    Expect-MockFailure '系统代理'
    [IO.File]::WriteAllText($yaml,$stock,[Text.UTF8Encoding]::new($true))
    [IO.File]::WriteAllText($scriptPath,'// private')
    Expect-MockFailure '已有内容'
    [IO.File]::Copy($jsFile,$scriptPath,$true)
    Expect-MockFailure '未重复安装'
    [IO.File]::WriteAllText($scriptPath,$original)
    [IO.File]::WriteAllText($rendered,$cfg.Replace('mode: rule','mode: global'))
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
    Write-Host "All $script:checks one-click checks passed."
} finally {
    if ([IO.Directory]::Exists($root) -and [IO.Path]::GetDirectoryName([IO.Path]::GetFullPath($root)) -eq $parent -and
        [IO.Path]::GetFileName($root) -ceq $id -and $id -cmatch '^nnu-quick-test-[a-f0-9]{32}$' -and
        -not ((Get-Item -LiteralPath $root -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        [IO.Directory]::Delete($root,$true)
    }
}
