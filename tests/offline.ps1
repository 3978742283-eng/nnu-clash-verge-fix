#Requires -Version 5.1
# Isolated fixture. No Clash access, HTTP, real DNS changes, UAC or third-party test framework.
$ErrorActionPreference='Stop'
$src=Join-Path (Split-Path -Parent $PSScriptRoot) 'src'
. "$src\Profile.ps1"
. "$src\Clash.ps1"
. "$src\Dns.ps1"
. "$src\Campus.ps1"
. "$src\PacCheck.ps1"
. "$src\Switch.ps1"
. "$src\Preferences.ps1"
. "$src\Fix.ps1"

$script:testCount=0
function Assert-Case([bool]$OK,[string]$Message) {
    if (-not $OK) {throw "FAILED: $Message"}
    $script:testCount++
    Write-Host "PASS $Message"
}
function Expect-Failure([scriptblock]$Act,[string]$Message,[string]$Pattern='.') {
    $rejected=$false
    try {& $Act} catch {
        if ($_.Exception.Message -notmatch $Pattern) {throw}
        $rejected=$true
    }
    Assert-Case $rejected $Message
}
$fixture=@'
current: "campus"
items:
- uid: Script
  type: script
  file: Script.js
- uid: Alpha
  type: script
  file: Alpha.js
- uid: Beta
  type: script
  file: Beta.js
- uid: campus
  type: remote
  file: campus.yaml
  selected:
  - name: Example
    now: DIRECT
  option:
    script: Alpha
- uid: other
  type: local
  file: other.yaml
  option:
    script: Beta
'@
$binding=Get-ProfileBinding $fixture
Assert-Case ($binding.Script -ceq 'Alpha' -and $binding.Profile -ceq 'campus') 'resolve selected subscription'
Assert-Case ((Get-ProfileBinding ($fixture.Replace('"campus"',"'other'"))).Script -ceq 'Beta') 'local profile and quoted id'
$all=Get-ProfileBinding $fixture -GlobalScope
Assert-Case ((Test-GlobalTarget $all) -and $all.Profile -ceq 'campus') 'explicit opt-in resolves global target'
Expect-Failure {Get-ProfileBinding ($fixture.Replace('file: Script.js','file: Alpha.js')) -GlobalScope} 'wrong global target'
Expect-Failure {Get-ProfileBinding ($fixture.Replace('file: Beta.js','file: Script.js')) -GlobalScope} 'ambiguous global target'
Expect-Failure {Get-ProfileBinding ($fixture.Replace('script: Alpha','script: Script')) -GlobalScope} 'global target used as profile script'
Expect-Failure {Get-ProfileBinding ($fixture.Replace('file: Script.js',"file: Script.js"+[Environment]::NewLine+'  enabled: false')) -GlobalScope} 'disabled global entry'
Expect-Failure {Get-ProfileBinding ($fixture.Replace('file: Script.js','file: ../Script.js')) -GlobalScope} 'global path traversal'
Expect-Failure {Get-ProfileBinding ($fixture.Replace('uid: Script','uid: script')) -GlobalScope} 'case mismatch in global uid'
Expect-Failure {Get-ScriptPath 'Script'} 'single mode cannot use global file' '名不安全'
Expect-Failure {Get-ScriptPath 'Alpha' -GlobalScope} 'global mode cannot use profile file' '只允许'
Expect-Failure {Get-ProfileBinding ($fixture.Replace('script: Beta','script: Alpha'))} 'shared script'
Expect-Failure {Get-ProfileBinding ($fixture -replace 'option:\s+script: Beta','option: {script: Alpha}')} 'unsupported inline references'
Expect-Failure {Get-ProfileBinding ($fixture.Replace('script: Alpha','script: Script'))} 'global script'
Expect-Failure {Get-ProfileBinding ($fixture.Replace('Alpha.js','../Alpha.js'))} 'directory traversal'
Expect-Failure {Get-ProfileBinding ($fixture.Replace('uid: Beta','uid: Alpha'))} 'duplicate uid'
Expect-Failure {Get-ProfileBinding ($fixture.Replace('script: Alpha','script: missing'))} 'missing script'
Expect-Failure {Get-ProfileBinding ($fixture.Replace('file: Beta.js','file: Alpha.js'))} 'same filename'
Assert-Case (Test-DefaultScript ([byte[]]@())) 'empty script'
Assert-Case (-not (Test-DefaultScript ([Text.Encoding]::UTF8.GetBytes('function main(c){ c.log=true; return c; }')))) 'custom script'
Assert-Case (Test-DnsOverlap @([pscustomobject]@{Namespace='.'})) 'catch-all policy conflicts'
Assert-Case (Test-DnsOverlap @([pscustomobject]@{Namespace='a.chatgpt.com'})) 'specific hostname conflicts'
Assert-Case (-not (Test-DnsOverlap @([pscustomobject]@{Namespace='.nnu.edu.cn'}))) 'unrelated policy is compatible'
Assert-Case ($webDomains.Count -eq 33 -and @($webTargets | Sort-Object -Unique).Count -eq 66) '33 web domains with 66 distinct namespaces'
Assert-Case ((Test-DnsOverlap @([pscustomobject]@{Namespace='accounts.google.com'}) 'Web') -and
    (Test-DnsOverlap @([pscustomobject]@{Namespace='.co.uk'}) 'Web')) 'web conflict includes parent and child'
Assert-Case (-not (Test-DnsOverlap @([pscustomobject]@{Namespace=@('.nnu.edu.cn','notgoogle.com','www.baidu.com')}) 'Web')) 'school, domestic and similar names excluded'
Assert-Case (-not (Test-DnsOverlap @([pscustomobject]@{Namespace=$dnsTargets}) 'Web') -and
    -not (Test-DnsOverlap @([pscustomobject]@{Namespace=$webTargets}))) 'independent scopes'
Expect-Failure {Get-RuleTargets 'custom'} 'fixed rule scopes only'
$dnsFile=Join-Path $src 'Dns.ps1'
$dnsDigest=(Get-FileHash -LiteralPath $dnsFile).Hash
$jsFile=Join-Path $src 'NNU.js'
$jsDigest=(Get-FileHash -LiteralPath $jsFile).Hash
$main=[IO.File]::ReadAllText((Join-Path $src 'Run.ps1'))
Assert-Case ($main.Contains($jsDigest) -and $main.Contains((Get-FileHash -LiteralPath (Join-Path $src 'Dns.ps1')).Hash)) 'package integrity pins'
foreach ($launch in @(@('1-安装修复.cmd','Install'),@('1B-多订阅安装.cmd','InstallMulti'),@('2-双开检测.cmd','Check'),
                      @('3-一键还原.cmd','Restore'),@('4-可选网页分流.cmd','WebOn'),@('5-撤回网页分流.cmd','WebOff'),
                      @('6-规则自动分流.cmd','AutoOn'),@('7-撤回自动分流.cmd','AutoOff'),@('8-查询网站分流.cmd','Lookup'),
                      @('9-随校园VPN切换.cmd','SwitchOn'),@('10-撤回自动切换.cmd','SwitchOff'),@('0-一键安装.cmd','OneClick'))) {
    $cmd=[IO.File]::ReadAllText((Join-Path (Split-Path -Parent $src) $launch[0]))
    $entry=$cmd.IndexOf('set "entry=%~dp0src\Run.ps1"')
    Assert-Case ($entry -ge 0 -and $entry -lt $cmd.IndexOf('pushd ') -and
        $cmd.Contains('set "PSModulePath=%SystemRoot%\System32\WindowsPowerShell\v1.0\Modules"') -and
        $cmd.Contains('-File "%entry%" -Mode '+$launch[1])) ('Windows entry point '+$launch[1])
}
if (Get-Command node.exe -ErrorAction SilentlyContinue) {
    $jsPlan=(& node.exe "$PSScriptRoot\routes.test.js" --json | ConvertFrom-Json)
    Assert-Case ($LASTEXITCODE -eq 0 -and (Test-SameList $jsPlan @(Get-NnuRoutes))) 'JS and PowerShell plans agree'
}

# Stub every external operation used by the install / rollback sequence.
$script:ecUp=$false
$script:routePlan=@()
$script:rule=$null
$script:webRule=$null
$script:webConflict=$false
$script:failure=''
$script:confirm=''
$script:unrelated=$false
$script:refresh=0
$script:events=@()
function Test-EasyConnect {return $script:ecUp}
function Assert-LocalSession {}
function Get-Process {
    param($Name,$ErrorAction)
    if ($Name -eq 'NnuCampusSwitch') {return}
    return ($Name -ne 'clash-verge' -or $script:appOpen)
}
function Get-ExecutionPolicy {return 'RemoteSigned'}
function Get-MetaV6Defaults {param($Index) if ($script:failure -eq 'ipv6' -and $script:routePlan.Count) {'::/0'}}
function Assert-FakeIp {param($Index)}
function Resolve-DnsName {
    param($Name,$Type,[switch]$DnsOnly,$Server,[switch]$QuickTimeout)
    if ($Server -ne '198.18.0.2' -or $Type -ne 'A' -or -not $DnsOnly) {throw 'unexpected DNS request'}
    [pscustomobject]@{Name=$Name;Type='CNAME'}
    [pscustomobject]@{Name=$Name;Type='A';IPAddress='198.18.0.51'}
    if ($script:failure -eq 'mixed-answer') {[pscustomobject]@{Name=$Name;Type='A';IPAddress='192.0.2.2'}}
}
function Get-NetAdapter {param($InterfaceIndex) [pscustomobject]@{InterfaceDescription='Meta Tunnel';ifIndex=7}}
function Find-NetRoute {
    param($RemoteIPAddress)
    if ($RemoteIPAddress -isnot [string] -or $RemoteIPAddress -notin '198.18.0.2','198.18.0.51') {throw 'route lookup requires a string IPv4 address'}
    $index=if ($script:failure -eq 'bad-route' -and $RemoteIPAddress -eq '198.18.0.51') {8} else {7}
    [pscustomobject]@{DestinationPrefix=$RemoteIPAddress+'/32';InterfaceIndex=$index;NextHop='198.18.0.2'}
}
function Get-TunStatus {
    $table=@('0.0.0.0/0')
    if ($script:routePlan.Count) {$table=$script:routePlan}
    return [pscustomobject]@{Ready=$true; Index=7; EcUp=$script:ecUp; Table=$table
        Tun=@{enable=$true;'route-address'=$script:routePlan}}
}
function Invoke-LocalCore {param($Method,$Body,$Timeout)
    if ($Method -ne 'PATCH') {throw 'unexpected request'}
    $patch=$Body | ConvertFrom-Json
    if (-not $patch.tun.enable -or $null -eq $patch.tun.'route-address') {throw 'bad patch'}
    $script:routePlan=@($patch.tun.'route-address')
    $script:events+='PATCH'
    if ($script:failure -eq 'after-patch' -and $script:routePlan.Count) {throw 'mock connection lost'}
}
function Start-Sleep {param($Milliseconds,$Seconds)}
function Assert-EndpointHealth { if ($script:failure -eq 'https' -and $script:rule) {throw 'mock HTTPS failure'} }
function Test-SystemAnswers {param($Group) return ($script:failure -ne 'dns-check' -and -not ($Group -eq 'Web' -and $script:failure -eq 'web-check'))}
function Get-DnsClientNrptPolicy {param([switch]$Effective)
    if ($script:rule) { foreach ($ns in $script:rule.Namespace) {[pscustomobject]@{NameServers=@($dnsServer);Namespace=$ns}} }
    if ($script:webRule) { foreach ($ns in $script:webRule.Namespace) {[pscustomobject]@{NameServers=@($dnsServer);Namespace=$ns}} }
}
function Get-DnsClientNrptRule {
    if ($script:unrelated) {[pscustomobject]@{Name='keep';DisplayName='elsewhere';Namespace='vpn.nnu.edu.cn'}}
    if ($script:rule) { $script:rule }
    if ($script:webRule) { $script:webRule }
    if ($script:webConflict) {[pscustomobject]@{Name='keep-google';DisplayName='site';Namespace='.google.com'}}
}
function Add-DnsClientNrptRule {param($DisplayName,$Comment,$Namespace,$NameServers,[switch]$PassThru)
    if ($DisplayName -ceq $webLabel) {
        if ($script:webRule) {throw 'duplicate Web DNS'}
        $script:events+='WEB-ADD'
        $script:webRule=[pscustomobject]@{Name='web-fixture';DisplayName=$DisplayName;Comment=$Comment;Namespace=$Namespace;NameServers=$NameServers}
        if ($PassThru) {return $script:webRule}
        return
    }
    if ($DisplayName -cne $dnsLabel) {throw 'unexpected label'}
    if ($script:rule) {throw 'duplicate DNS'}
    $script:events+='ADD'
    $script:rule=[pscustomobject]@{Name='fixture';DisplayName=$DisplayName;Comment=$Comment;Namespace=$Namespace;NameServers=$NameServers}
    if ($PassThru) {return $script:rule}
}
function Remove-DnsClientNrptRule {param($Name,[switch]$Force)
    if ($Name -eq 'web-fixture') {
        $script:events+='WEB-REMOVE'
        $script:webRule=$null
        return
    }
    if ($Name -ne 'fixture') {throw 'attempted to delete unrelated DNS'}
    $script:events+='REMOVE'
    $script:rule=$null
}
function Clear-DnsClientCache {$script:refresh++}
function Start-Process {
    param($FilePath,$WorkingDirectory,$ArgumentList,$Verb,$WindowStyle,[switch]$PassThru,[switch]$Wait)
    if ($FilePath -ne (Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe') -or
        $WorkingDirectory -ne "$env:SystemRoot\System32" -or $Verb -ne 'RunAs' -or $WindowStyle -ne 'Hidden' -or
        -not $PassThru -or -not $Wait) {throw 'unexpected process parameters'}
    $prefix='-NoLogo -NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -File "'+$dnsFile+'" '
    if (-not $ArgumentList.StartsWith($prefix) -or
        $ArgumentList.Substring($prefix.Length) -cnotmatch '^-DnsAction (Install|Remove) -OwnerId ([a-f0-9]{32}) -DnsGroup (OpenAI|Web)$') {
        throw 'unexpected DNS helper arguments'
    }
    $command=$Matches[1]
    $owner=$Matches[2]
    $group=$Matches[3]
    if ($command -eq 'Install' -and $script:failure -eq 'cancel') {throw 'mock UAC cancelled'}
    Update-ToolRule $owner $command $group
    return [pscustomobject]@{ExitCode=0}
}
function Read-Host {param($Prompt) return $script:confirm}
$base=[IO.Path]::GetTempPath()
$leaf='nnu-fixture-'+[guid]::NewGuid().ToString('N')
$fixtureRoot=Join-Path $base $leaf
$appDir=Join-Path $fixtureRoot '模拟配置 with spaces'
$stateDir=Join-Path $fixtureRoot 'state'
$statePath=Join-Path $stateDir 'state.json'
$pacState=Join-Path $stateDir 'pac-v1.json'
$campusList=Join-Path $appDir 'Campus.txt'
$settings=Join-Path $appDir 'verge.yaml'
$switchSource=Join-Path $src 'CampusSwitch.cs'
$stock=@'
# fixture unrelated settings are retained
test: true
enable_tun_mode: true
enable_system_proxy: false
enable_proxy_guard: false
startup_script: null
proxy_auto_config: false
pac_file_content: |
  function FindProxyForURL(url, host) {
    return "PROXY 127.0.0.1:%mixed-port%; SOCKS5 127.0.0.1:%mixed-port%; DIRECT;";
  }
proxy_host: 127.0.0.1
after: [one, two]
'@
$stock=$stock.Replace([string][char]13,'')
$script:appOpen=$true
$script:otherProxy=$false
function Get-ItemProperty {
    param($LiteralPath)
    if ($LiteralPath -cne 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings') {throw 'Unexpected registry access'}
    return [pscustomobject]@{ProxyEnable=0;AutoConfigURL=if ($script:otherProxy) {'http://proxy.invalid/pac'} else {''}}
}
$profiles=Join-Path $appDir 'profiles'
$active=Join-Path $profiles 'Alpha.js'
$globalFile=Join-Path $profiles 'Script.js'
$other=Join-Path $profiles 'Beta.js'
$index=Join-Path $appDir 'profiles.yaml'
$normal=[Text.Encoding]::UTF8.GetBytes("// Define main function (script entry)"+[Environment]::NewLine+'function main(config, profileName) { return config; }')
$originalHash=Get-Sha256 $normal
function Test-Clean {
    return ((Get-FileHash -LiteralPath $active).Hash -ceq $originalHash -and -not [IO.File]::Exists($statePath) -and
        $script:routePlan.Count -eq 0 -and -not $script:rule -and -not $script:webRule)
}
try {
    [void][IO.Directory]::CreateDirectory($profiles)
    [IO.File]::WriteAllText($index,$fixture)
    [IO.File]::WriteAllText((Join-Path $appDir 'clash-verge.yaml'),@'
dns:
  enable: true
  enhanced-mode: fake-ip
  fake-ip-range: 198.18.0.1/16
'@)
    [IO.File]::WriteAllBytes($active,$normal)
    [IO.File]::WriteAllBytes($globalFile,$normal)
    [IO.File]::WriteAllBytes($other,$normal)
    Expect-Failure {Install-NnuWeb} 'web requires an existing installation' '请先'
    Expect-Failure {Set-ToolDns ('a'*32) $true 'invalid'} 'reject unknown DNS group before elevation'
    Expect-Failure {Set-ToolDns 'unexpected data' $true 'Web'} 'reject invalid installation id before elevation' '编号'
    $pin=$dnsDigest
    $dnsDigest='0'*64
    Expect-Failure {Set-ToolDns ('a'*32) $true 'Web'} 'reject changed helper before elevation' '脚本校验'
    $dnsDigest=$pin
    Assert-LocalResolver 'Web'
    Assert-Case $true 'DNS objects converted into IP strings for route lookup'
    $script:failure='mixed-answer'
    Expect-Failure {Assert-LocalResolver 'Web'} 'mixed real/virtual DNS result' 'DNS 验证'
    $script:failure='bad-route'
    Expect-Failure {Assert-LocalResolver 'OpenAI'} 'virtual DNS result on another adapter' '未走 Meta'
    $script:failure=''
    Expect-Failure {Update-ToolRule ('a'*32) 'Install' 'Web'} 'web helper rejects missing base DNS' '基础规则'
    Assert-Case (-not (Test-RenderedRoutes)) 'no generated route list before reload'
    $render=Join-Path $appDir 'clash-verge.yaml'
    $plainConfig=[IO.File]::ReadAllText($render)
    $withRoutes=$plainConfig+[Environment]::NewLine+'tun:'+[Environment]::NewLine+'  route-address:'+[Environment]::NewLine+
        ((@(Get-NnuRoutes) | ForEach-Object {'  - '+$_}) -join [Environment]::NewLine)
    [IO.File]::WriteAllText($render,$withRoutes)
    Assert-Case (Test-RenderedRoutes) 'all 30 routes in generated tun block'
    [IO.File]::WriteAllText($render,$withRoutes.Replace('198.18.0.2/32','198.18.0.2/31'))
    Assert-Case (-not (Test-RenderedRoutes)) 'incorrect DNS prefix detected'
    [IO.File]::WriteAllText($render,$plainConfig)
    $script:ecUp=$true
    Expect-Failure {Install-NnuFix} 'refuse changes on connected VPN' 'EasyConnect'
    $script:ecUp=$false
    $script:unrelated=$true
    Install-NnuFix
    $saved=Get-Backup
    Assert-Case ($script:routePlan.Count -eq 30 -and (Test-PolicyEffective) -and (Get-FileHash -LiteralPath $active).Hash -ceq $jsDigest) 'first install'
    Assert-Case ($saved.OriginalHash -ceq $originalHash -and $saved.Script -ceq 'Alpha') 'stored original bytes'
    Assert-Case ($saved.Version -eq 1 -and -not $script:webRule -and (Get-FileHash -LiteralPath $globalFile).Hash -ceq $originalHash) 'v1 single mode does not change global or web DNS'
    Expect-Failure {Install-NnuFix -GlobalScope} 'single cannot silently promote to multi' '另一种模式'
    $switched=$fixture.Replace('"campus"','"other"')
    [IO.File]::WriteAllText($index,$switched)
    Expect-Failure {Get-ActiveBinding $saved} 'diagnose changed profile for older users' '1B'
    Expect-Failure {Install-NnuWeb} 'no web activation on a switched single profile' '1B'
    [IO.File]::WriteAllText($index,$fixture)
    $legacyBytes=[IO.File]::ReadAllBytes($statePath)
    $record=Get-Backup
    $record.Script='Script'
    [IO.File]::WriteAllText($statePath,($record|ConvertTo-Json))
    Expect-Failure {Get-Backup} 'v1 record may never restore global' '备份校验'
    [IO.File]::WriteAllBytes($statePath,$legacyBytes)
    Install-NnuWeb
    Assert-Case ($script:webRule -and (Test-PolicyEffective 'Web') -and (Test-PolicyEffective)) 'single plus optional web DNS'
    Uninstall-NnuWeb
    Assert-Case (-not $script:webRule -and $script:rule -and $script:routePlan.Count -eq 30) 'web removal keeps single mode'
    $eventsBefore=$script:events.Count
    Install-NnuFix
    Assert-Case ($script:events.Count -eq $eventsBefore) 'repeat install is idempotent'
    $script:ecUp=$true
    Expect-Failure {Uninstall-NnuFix} 'restore refused while VPN is connected' 'EasyConnect'
    $script:ecUp=$false
    $comment=$script:rule.Comment
    $script:rule.Comment='different'
    Expect-Failure {Uninstall-NnuFix} 'refuse modified DNS policy'
    $script:rule.Comment=$comment
    Uninstall-NnuFix
    Assert-Case ((Test-Clean) -and @(Get-DnsClientNrptRule).Count -eq 1) 'byte-exact restore, preserving unrelated policy'
    Uninstall-NnuFix
    Assert-Case (Test-Clean) 'repeat restore'
    foreach ($fault in 'cancel','after-patch','dns-check','https','ipv6') {
        $script:failure=$fault
        Expect-Failure {Install-NnuFix} ('induced '+$fault) '已撤回'
        Assert-Case (Test-Clean) ('rollback '+$fault)
    }
    $script:failure=''
    Install-NnuFix
    [IO.File]::AppendAllText($active,'// custom')
    Expect-Failure {Uninstall-NnuFix} 'do not overwrite subsequent changes' '用户编辑'
    Assert-Case ([IO.File]::ReadAllText($active).EndsWith('// custom') -and (Get-Backup) -and -not $script:rule) 'custom edits and backup retained'
    [IO.File]::Copy($jsFile,$active,$true)
    Uninstall-NnuFix
    Assert-Case (Test-Clean) 'restore after resolving conflict'
    Install-NnuFix
    $copy=[IO.File]::ReadAllBytes($statePath)
    [IO.File]::Delete($statePath)
    Expect-Failure {Uninstall-NnuFix} 'orphan policy requires confirmation' '取消'
    $script:confirm='DNS'
    Uninstall-NnuFix
    Assert-Case (-not $script:rule -and (Get-FileHash -LiteralPath $active).Hash -ceq $jsDigest) 'orphan cleanup touches DNS only'
    [IO.File]::WriteAllBytes($statePath,$copy)
    Uninstall-NnuFix
    Assert-Case (Test-Clean) 'restore after orphan recovery'
    [IO.File]::WriteAllBytes($active,[byte[]]@())
    Install-NnuFix
    Uninstall-NnuFix
    Assert-Case ((Get-Item -LiteralPath $active).Length -eq 0 -and -not $script:rule) 'zero byte template restored'
    [IO.File]::WriteAllBytes($active,$normal)
    # A global installation must follow the current subscription and leave both scoped files untouched.
    [IO.File]::WriteAllText($globalFile,'// user JS')
    Expect-Failure {Install-NnuFix -GlobalScope} 'preserve existing global JS' '未覆盖'
    Assert-Case ((Test-Clean) -and [IO.File]::ReadAllText($globalFile) -ceq '// user JS') 'custom JS and system state unchanged'
    [IO.File]::WriteAllBytes($globalFile,$normal)
    [IO.File]::WriteAllText($render,$plainConfig.Replace('/16','/15'))
    Expect-Failure {Install-NnuFix -GlobalScope} 'wrong virtual pool' '地址池'
    [IO.File]::WriteAllText($render,$plainConfig)
    foreach ($fault in 'cancel','after-patch','dns-check','https','ipv6') {
        $script:failure=$fault
        Expect-Failure {Install-NnuFix -GlobalScope} ('global induced '+$fault) '已撤回'
        Assert-Case ((Test-Clean) -and (Get-FileHash -LiteralPath $globalFile).Hash -ceq $originalHash) ('global rollback '+$fault)
    }
    $script:failure=''
    Install-NnuFix -GlobalScope
    $globalState=Get-Backup
    Assert-Case ((Test-GlobalTarget $globalState) -and $globalState.Version -eq 2 -and -not $script:webRule) 'v2 global backup and web off by default'
    Assert-Case ((Get-FileHash -LiteralPath $globalFile).Hash -ceq $jsDigest -and
        (Get-FileHash -LiteralPath $active).Hash -ceq $originalHash -and
        (Get-FileHash -LiteralPath $other).Hash -ceq $originalHash) 'only global file edited'
    Expect-Failure {Install-NnuFix} 'global cannot silently become single' '另一种模式'
    [IO.File]::WriteAllText($index,$switched)
    Assert-Case ((Get-ActiveBinding $globalState).Profile -ceq 'other') 'global remains active after switching'
    $eventsBefore=$script:events.Count
    Install-NnuFix -GlobalScope
    Assert-Case ($script:events.Count -eq $eventsBefore -and (Get-Backup).Id -ceq $globalState.Id) 'reinstall after switch is idempotent'
    $script:webConflict=$true
    Expect-Failure {Install-NnuWeb} 'protect other web DNS policies' '重叠'
    $script:webConflict=$false
    foreach ($fault in 'cancel','web-check') {
        $script:failure=$fault
        Expect-Failure {Install-NnuWeb} ('web induced '+$fault) '基础修复未改动'
        Assert-Case (-not $script:webRule -and $script:rule -and $script:routePlan.Count -eq 30) ('rollback only web '+$fault)
    }
    $script:failure=''
    Install-NnuWeb
    $eventsBefore=$script:events.Count
    Install-NnuWeb
    Assert-Case ($script:events.Count -eq $eventsBefore -and $script:webRule.Namespace.Count -eq 66) 'web repeat installation'
    $originalComment=$script:webRule.Comment
    $script:webRule.Comment='unrelated'
    Expect-Failure {Uninstall-NnuWeb} 'cannot remove a modified web policy' '已编辑'
    Expect-Failure {Uninstall-NnuFix} 'full restore protects modified web policy' '已编辑'
    Assert-Case ($script:webRule -and $script:rule) 'both rules preserved after conflict'
    $script:webRule.Comment=$originalComment
    Uninstall-NnuWeb
    Uninstall-NnuWeb
    Assert-Case (-not $script:webRule -and $script:rule -and (Test-GlobalTarget (Get-Backup))) 'web removal keeps multi mode'
    Install-NnuWeb
    Uninstall-NnuFix
    Assert-Case ((Test-Clean) -and (Get-FileHash -LiteralPath $globalFile).Hash -ceq $originalHash) 'full restore after profile switch'
    Assert-Case (($script:events[-3..-1] -join ',') -eq 'WEB-REMOVE,REMOVE,PATCH') 'web then base then routing cleanup'
    [IO.File]::WriteAllText($index,$fixture)
    Install-NnuFix -GlobalScope
    [IO.File]::AppendAllText($globalFile,'// custom')
    Expect-Failure {Uninstall-NnuFix} 'do not overwrite edited global script' '用户编辑'
    Assert-Case ([IO.File]::ReadAllText($globalFile).EndsWith('// custom') -and (Get-Backup)) 'global edits and backup retained'
    [IO.File]::Copy($jsFile,$globalFile,$true)
    Uninstall-NnuFix
    Assert-Case (Test-Clean) 'global restore after conflict resolved'
    # Run real PAC generation / backup logic on disposable files, with DNS and Clash mocked.
    [IO.File]::Copy((Join-Path (Split-Path -Parent $src) 'Campus.txt'),$campusList)
    [IO.File]::WriteAllText($settings,$stock)
    Expect-Failure {Install-NnuSwitch} 'automatic switching requires a managed PAC' '运行 6'
    Uninstall-NnuSwitch
    Assert-Case (-not (Test-CampusSwitch $pacState)) 'no switch or Windows changes by default'
    Expect-Failure {Install-NnuAuto} 'auto requires an existing install' '基础修复'
    Expect-Failure {Show-NnuLookup} 'lookup only after opt-in' '未使用'
    Install-NnuFix
    Assert-Case (-not (Test-NnuAutoRecord) -and [IO.File]::ReadAllText($settings) -ceq $stock) 'no auto proxy by default'
    Expect-Failure {Install-NnuAuto} 'protect running app' '系统托盘'
    $script:appOpen=$false
    $script:ecUp=$true
    Expect-Failure {Install-NnuAuto} 'reject auto install during VPN' 'EasyConnect'
    $script:ecUp=$false
    $script:otherProxy=$true
    Expect-Failure {Install-NnuAuto} 'preserve existing Windows PAC' 'Windows'
    $script:otherProxy=$false
    $script:appOpen=$true
    Install-NnuWeb
    $script:appOpen=$false
    Expect-Failure {Install-NnuAuto} 'legacy DNS must be removed first' '运行 5'
    Uninstall-NnuWeb
    $initial=[IO.File]::ReadAllText($campusList)
    foreach ($bad in 'edu.cn','org','*.net','https://host.test','a.b/23','a.b"foo','111.111.111.999','192.168.1.001','com.cn','github.io') {
        [IO.File]::WriteAllText($campusList,($initial+[char]10+$bad))
        Expect-Failure {Install-NnuAuto} ('reject invalid campus suffix '+$bad) 'Campus.txt'
    }
    [IO.File]::WriteAllText($campusList,$initial)
    foreach ($bad in @($stock.Replace('enable_tun_mode: true','enable_tun_mode: false'),$stock.Replace('enable_system_proxy: false','enable_system_proxy: true'),$stock.Replace('SOCKS5','CUSTOM'),$stock.Replace('proxy_host: 127.0.0.1','proxy_host: 192.0.2.1'),($stock+[char]10+'proxy_auto_config: false'))) {
        [IO.File]::WriteAllText($settings,$bad)
        Expect-Failure {Install-NnuAuto} 'decline unknown or incompatible settings'
        Assert-Case (-not (Test-NnuAutoRecord) -and [IO.File]::ReadAllText($settings) -ceq $bad) 'foreign settings and state untouched'
    }
    foreach ($crlf in $false,$true) {
        $fresh=if ($crlf) {$stock.Replace([string][char]10,([string][char]13+[char]10))} else {$stock}
        [IO.File]::WriteAllText($settings,$fresh,[Text.UTF8Encoding]::new($crlf))
        $original=(Get-FileHash -LiteralPath $settings).Hash
        Install-NnuAuto
        $changed=[IO.File]::ReadAllText($settings)
        $entry=Get-CampusSettings $changed
        Assert-Case ($entry.marker -and $entry.body -ceq (New-CampusPac $campusList) -and $entry.enable_system_proxy -eq 'true' -and $entry.proxy_auto_config -eq 'true') 'correct PAC and enabled switches'
        Install-NnuAuto
        Assert-Case ([IO.File]::ReadAllText($settings) -ceq $changed) 'repeat auto install'
        Expect-Failure {Install-NnuWeb} 'cannot install old DNS over PAC' '自动分流'
        $script:appOpen=$true
        Expect-Failure {Install-NnuSwitch} 'defer switch installation when app is open' '退出'
        $script:appOpen=$false
        Install-NnuSwitch
        $files=Get-SwitchFiles $pacState
        $dynamic=[IO.File]::ReadAllText($settings)
        Assert-Case ((Test-CampusSwitch $pacState) -and (Get-SwitchFields $dynamic).Path -ceq (Get-SwitchHook $files.Start) -and $script:rule) '6 to 9 retains base DNS and starts from Clash'
        Expect-Failure {Install-NnuAuto} 'do not overwrite dynamic mode' '运行 10'
        Install-NnuSwitch
        Assert-Case ([IO.File]::ReadAllText($settings) -ceq $dynamic) 'repeat switch install preserves user settings'
        $savedRecord=$pacState+'.bak'
        [IO.File]::Move($pacState,$savedRecord)
        try {
            Expect-Failure {Uninstall-NnuFix} 'do not partially uninstall orphaned switch' 'PAC 备份缺失'
            Assert-Case ($script:rule -and [IO.File]::ReadAllText($settings) -ceq $dynamic) 'orphaned switch keeps DNS and settings'
        } finally {[IO.File]::Move($savedRecord,$pacState)}
        Uninstall-NnuSwitch
        Assert-Case (-not (Test-CampusSwitch $pacState) -and (Test-NnuAutoRecord) -and [IO.File]::ReadAllText($settings) -ceq $changed) '10 restores static PAC only'
        Install-NnuSwitch
        $script:appOpen=$true
        Expect-Failure {Uninstall-NnuFix} 'full restore must not drop DNS if Clash still open' '退出'
        Assert-Case ($script:rule -and (Test-NnuAutoRecord)) 'backup and DNS retained'
        $script:appOpen=$false
        Uninstall-NnuAuto
        Assert-Case (-not (Test-CampusSwitch $pacState) -and -not [IO.File]::Exists($files.Start) -and -not [IO.File]::Exists($files.Exe)) '7 also removes helper'
        Uninstall-NnuAuto
        Assert-Case ((Get-FileHash -LiteralPath $settings).Hash -ceq $original -and -not (Test-NnuAutoRecord) -and $script:rule) 'byte-exact restore with original encoding and DNS preserved'
    }
    Install-NnuAuto
    [IO.File]::AppendAllText($campusList,[string][char]10+'extra.test')
    Install-NnuAuto
    $installed=[IO.File]::ReadAllText($settings)
    Assert-Case ($installed.Contains('".extra.test": 1')) 'install user additions'
    $protected=$installed.Replace('var nnuCampus','var alternatePac')
    [IO.File]::WriteAllText($settings,$protected)
    Expect-Failure {Uninstall-NnuAuto} 'do not erase edited PAC'
    Expect-Failure {Install-NnuAuto} 'do not overwrite edited PAC'
    Assert-Case ([IO.File]::ReadAllText($settings) -ceq $protected) 'custom PAC preserved'
    [IO.File]::WriteAllText($settings,$installed.Replace('proxy_auto_config: true','proxy_auto_config: false'))
    Expect-Failure {Uninstall-NnuAuto} 'protect global proxy switch' '其他模式'
    [IO.File]::WriteAllText($settings,$installed.Replace('after: [one, two]','after: [three]'))
    $savedPac=[IO.File]::ReadAllText($pacState)
    [IO.File]::WriteAllText($pacState,$savedPac.Replace('SOCKS5','INVALID'))
    Expect-Failure {Uninstall-NnuAuto} 'protect invalid origin backup' '备份'
    [IO.File]::WriteAllText($pacState,$savedPac)
    $script:ecUp=$true
    Expect-Failure {Uninstall-NnuAuto} 'do not restore on active VPN' 'EasyConnect'
    $script:ecUp=$false
    Install-NnuSwitch
    Uninstall-NnuFix
    Assert-Case (-not (Test-CampusSwitch $pacState) -and -not [IO.File]::Exists($files.Exe)) 'full restore also removes switch'
    Assert-Case ((Test-Clean) -and -not (Test-NnuAutoRecord) -and [IO.File]::ReadAllText($settings) -ceq $fresh.Replace('after: [one, two]','after: [three]')) 'full restore keeps later edits and removes all managed state'
    $script:appOpen=$true
    # Simulate an error after the atomic replace, before returning to the caller.
    $script:replaceBody=${function:Set-ProfileBytes}
    function Set-ProfileBytes([string]$Path,[string]$Before,[byte[]]$After) {
        & $script:replaceBody $Path $Before $After
        if ((Get-Sha256 $After) -ceq $jsDigest) {throw 'mock post-replace failure'}
    }
    Expect-Failure {Install-NnuFix} 'post-replace failure' '已撤回'
    Assert-Case (Test-Clean) 'rollback after post-replace failure'
    Write-Host "All $script:testCount checks passed."
} finally {
    $root=[IO.Path]::GetFullPath($fixtureRoot)
    if ([IO.Path]::GetFileName($root) -ceq $leaf -and $leaf -match '^nnu-fixture-[a-f0-9]{32}$' -and
        [IO.Path]::GetDirectoryName($root) -eq [IO.Path]::GetFullPath($base).TrimEnd('\') -and [IO.Directory]::Exists($root)) {
        [IO.Directory]::Delete($root,$true)
    }
}
