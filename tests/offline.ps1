#Requires -Version 5.1
# Isolated fixture. No Clash access, HTTP, real DNS changes, UAC or third-party test framework.
$ErrorActionPreference='Stop'
$src=Join-Path (Split-Path -Parent $PSScriptRoot) 'src'
. "$src\Profile.ps1"
. "$src\Clash.ps1"
. "$src\Dns.ps1"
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
$jsFile=Join-Path $src 'NNU.js'
$jsDigest=(Get-FileHash -LiteralPath $jsFile).Hash
$main=[IO.File]::ReadAllText((Join-Path $src 'Run.ps1'))
Assert-Case ($main.Contains($jsDigest) -and $main.Contains((Get-FileHash -LiteralPath (Join-Path $src 'Dns.ps1')).Hash)) 'package integrity pins'
foreach ($launch in @(@('1-安装修复.cmd','Install'),@('2-双开检测.cmd','Check'),@('3-一键还原.cmd','Restore'))) {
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
$script:failure=''
$script:confirm=''
$script:unrelated=$false
$script:refresh=0
$script:events=@()
function Test-EasyConnect {return $script:ecUp}
function Assert-LocalSession {}
function Get-Process {param($Name,$ErrorAction) return $true}
function Get-MetaV6Defaults {param($Index) if ($script:failure -eq 'ipv6' -and $script:routePlan.Count) {'::/0'}}
function Assert-FakeIp {param($Index)}
function Assert-LocalResolver {}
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
function Test-SystemAnswers {return ($script:failure -ne 'dns-check')}
function Get-DnsClientNrptPolicy {param([switch]$Effective)
    if ($script:rule) { foreach ($ns in $script:rule.Namespace) {[pscustomobject]@{NameServers=@($dnsServer);Namespace=$ns}} }
}
function Get-DnsClientNrptRule {
    if ($script:unrelated) {[pscustomobject]@{Name='keep';DisplayName='elsewhere';Namespace='vpn.nnu.edu.cn'}}
    if ($script:rule) { $script:rule }
}
function Add-DnsClientNrptRule {param($DisplayName,$Comment,$Namespace,$NameServers,[switch]$PassThru)
    if ($script:rule) {throw 'duplicate DNS'}
    $script:events+='ADD'
    $script:rule=[pscustomobject]@{Name='fixture';DisplayName=$DisplayName;Comment=$Comment;Namespace=$Namespace;NameServers=$NameServers}
    if ($PassThru) {return $script:rule}
}
function Remove-DnsClientNrptRule {param($Name,[switch]$Force)
    if ($Name -ne 'fixture') {throw 'attempted to delete unrelated DNS'}
    $script:events+='REMOVE'
    $script:rule=$null
}
function Clear-DnsClientCache {$script:refresh++}
function Start-Process {throw 'unexpected launch'}
function Set-ToolDns([string]$Id,[bool]$Enable) {
    if ($Enable -and $script:failure -eq 'cancel') {throw 'mock UAC cancelled'}
    $command=if ($Enable) {'Install'} else {'Remove'}
    Update-ToolRule $Id $command
}
function Read-Host {param($Prompt) return $script:confirm}
$base=[IO.Path]::GetTempPath()
$leaf='nnu-fixture-'+[guid]::NewGuid().ToString('N')
$fixtureRoot=Join-Path $base $leaf
$appDir=Join-Path $fixtureRoot '模拟配置 with spaces'
$stateDir=Join-Path $fixtureRoot 'state'
$statePath=Join-Path $stateDir 'state.json'
$profiles=Join-Path $appDir 'profiles'
$active=Join-Path $profiles 'Alpha.js'
$index=Join-Path $appDir 'profiles.yaml'
$normal=[Text.Encoding]::UTF8.GetBytes("// Define main function (script entry)"+[Environment]::NewLine+'function main(config, profileName) { return config; }')
$originalHash=Get-Sha256 $normal
function Test-Clean {
    return ((Get-FileHash -LiteralPath $active).Hash -ceq $originalHash -and -not [IO.File]::Exists($statePath) -and
        $script:routePlan.Count -eq 0 -and -not $script:rule)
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
    $script:ecUp=$true
    Expect-Failure {Install-NnuFix} 'refuse changes on connected VPN' 'EasyConnect'
    $script:ecUp=$false
    $script:unrelated=$true
    Install-NnuFix
    $saved=Get-Backup
    Assert-Case ($script:routePlan.Count -eq 30 -and (Test-PolicyEffective) -and (Get-FileHash -LiteralPath $active).Hash -ceq $jsDigest) 'first install'
    Assert-Case ($saved.OriginalHash -ceq $originalHash -and $saved.Script -ceq 'Alpha') 'stored original bytes'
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
