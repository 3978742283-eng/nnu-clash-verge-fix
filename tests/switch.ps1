#Requires -Version 5.1
# No network requests. Regenerate a disposable Verge fixture, compile the C# program,
# and test its decisions as pure functions. Never start the live switch here.
param([string]$SourceDir,[string]$ListFile)
$ErrorActionPreference='Stop'
if (-not $SourceDir) {$SourceDir=Join-Path (Split-Path -Parent $PSScriptRoot) 'src'}
if (-not $ListFile) {$ListFile=Join-Path (Split-Path -Parent $PSScriptRoot) 'Campus.txt'}
. "$SourceDir\Campus.ps1"
. "$SourceDir\Switch.ps1"
$script:mockApp=$false
$script:mockVpn=$false
$script:proxy=$false
$script:count=0
function Get-Process {param($Name,$ErrorAction) if ($Name -eq 'clash-verge' -and $script:mockApp) {return $true}}
function Assert-OfflineVpn {if ($script:mockVpn) {throw 'VPN is active'}}
function Assert-CampusSystemProxy {if ($script:proxy) {throw 'Another proxy is present'}}
$script:policy='RemoteSigned'
function Get-ExecutionPolicy {param($Scope) if ($Scope -eq 'CurrentUser') {return $script:policy};return 'Undefined'}
function Expect([bool]$Condition,[string]$Label) {
    if (-not $Condition) {throw "Failed $Label"}
    $script:count++
}
function Reject([scriptblock]$Command,[string]$Label) {
    $blocked=$false
    try {& $Command} catch {$blocked=$true}
    Expect $blocked $Label
}
$parent=[IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\')
$id='nnu-switch-qa-'+[guid]::NewGuid().ToString('N')
$fixture=Join-Path $parent $id
$yaml=Join-Path $fixture 'verge.yaml'
$record=Join-Path $fixture 'state\pac-v1.json'
$source=Join-Path $SourceDir 'CampusSwitch.cs'
$files=Get-SwitchFiles $record
$example=@'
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
function Change([switch]$Undo) {Set-CampusSwitch $fixture $ListFile $record $source -Restore:$Undo}
function Config([string]$body) {[IO.File]::WriteAllText($yaml,$body,[Text.UTF8Encoding]::new($true))}
try {
    [void][IO.Directory]::CreateDirectory($fixture)
    Config $example
    Reject {Change} 'requires managed PAC'
    Set-CampusProxy $fixture $ListFile $record
    $installed=[IO.File]::ReadAllText($yaml)
    $original=(Get-FileHash -LiteralPath $yaml).Hash
    $script:mockApp=$true
    Reject {Change} 'running Clash'
    $script:mockApp=$false
    $script:mockVpn=$true
    Reject {Change} 'active VPN'
    $script:mockVpn=$false
    $script:proxy=$true
    Reject {Change} 'foreign proxy'
    $script:proxy=$false
    foreach ($invalid in $installed.Replace('startup_script: null','startup_script: custom.ps1'),
        $installed.Replace('enable_proxy_guard: false','enable_proxy_guard: true'),
        ($installed+[char]10+'enable_proxy_guard: true'),$installed.Replace('enable_tun_mode: true','enable_tun_mode: false'),
        $installed.Replace('var nnuCampus','var edited'),($installed+[char]10+'startup_script: null')) {
        Config $invalid
        Reject {Change} 'do not overwrite unsupported settings'
        Expect ([IO.File]::ReadAllText($yaml) -ceq $invalid -and -not (Test-CampusSwitch $record)) 'preserve foreign edits'
    }
    Config $installed
    $bad=Join-Path $fixture 'untrusted.cs'
    [IO.File]::WriteAllText($bad,'not the released source')
    Reject {Set-CampusSwitch $fixture $ListFile $record $bad} 'reject source mismatch'
    foreach ($script:policy in 'Restricted','AllSigned','Unexpected') {
        Reject {Change} 'do not depend on the installer process policy'
    }
    $script:policy='RemoteSigned'
    Change
    $switched=[IO.File]::ReadAllText($yaml)
    $c=Get-CampusSettings $switched
    Expect ((Get-SwitchFields $switched).Path -ceq (Get-SwitchHook $files.Start) -and $c.enable_system_proxy -ceq 'false' -and $c.proxy_auto_config -ceq 'true') 'set exactly startup and master switch'
    Expect ($c.body -ceq (New-CampusPac $ListFile)) 'same PAC'
    Change
    Expect ([IO.File]::ReadAllText($yaml) -ceq $switched) 'repeat'
    $meta=Get-SwitchMeta $files
    Reject {Set-CampusProxy $fixture $ListFile $record -Restore} 'require switch removal before PAC removal'
    $archived=$files.Meta+'.bak'
    [IO.File]::Move($files.Meta,$archived)
    Reject {Test-CampusSwitch $record} 'do not silently ignore missing switch record'
    [IO.File]::Move($archived,$files.Meta)
    [void][Reflection.Assembly]::Load([IO.File]::ReadAllBytes($files.Exe))
    Expect ([NnuClash.SwitchRules]::IsCampusAdapter('Sangfor SSL VPN CS Support System VNIC #2')) 'Sangfor VNIC'
    Expect (-not [NnuClash.SwitchRules]::IsCampusAdapter('VirtualBox Host-Only Ethernet Adapter')) 'unrelated VPN'
    foreach ($ip in '0.0.0.0','127.0.0.1','169.254.7.6','::1','ff02::1') {Expect (-not [NnuClash.SwitchRules]::ValidV4([ipaddress]$ip)) 'invalid IPv4'}
    Expect ([NnuClash.SwitchRules]::ValidV4([ipaddress]'10.23.45.6')) 'dynamic VPN address'
    Expect (-not [NnuClash.SwitchRules]::Connected($false,$true,7,7,7)) 'disconnected'
    Expect (-not [NnuClash.SwitchRules]::Connected($true,$false,7,7,7)) 'login in progress'
    Expect (-not [NnuClash.SwitchRules]::Connected($true,$true,7,2,2)) 'routes not ready'
    Expect ([NnuClash.SwitchRules]::Connected($true,$true,7,2,7)) 'active campus interface'
    $url=[NnuClash.SwitchRules]::PacUrl(17777)
    foreach ($flags in 1,9) {
        $off=[NnuClash.ProxyState]::new($flags,'')
        $idle=[NnuClash.ProxyState]::new($flags,$url)
        $on=[NnuClash.ProxyState]::new(($flags -bor 4),$url)
        Expect ([NnuClash.SwitchRules]::Plan($off,0,0) -eq 'Original') 'VPN down'
        Expect ([NnuClash.SwitchRules]::Plan($off,0,17777) -eq 'Attach') 'VPN up'
        Expect ([NnuClash.SwitchRules]::Plan($idle,0,17777) -eq 'Attach') 'dormant Clash address'
        Expect ([NnuClash.SwitchRules]::Plan($on,17777,17777) -eq 'Campus') 'steady state'
        Expect ([NnuClash.SwitchRules]::Plan($on,17777,0) -eq 'Detach') 'VPN disconnect'
        Expect ([NnuClash.SwitchRules]::Plan($on,17777,18888) -eq 'Detach') 'port changed'
        Expect ([NnuClash.SwitchRules]::Plan($on,0,0) -eq 'Conflict') 'unowned URL'
    }
    foreach ($foreign in @([NnuClash.ProxyState]::new(3,''),[NnuClash.ProxyState]::new(5,'http://example.test/pac'),
        [NnuClash.ProxyState]::new(9,'http://example.test/pac'),[NnuClash.ProxyState]::new(7,$url))) {
        Expect ([NnuClash.SwitchRules]::Plan($foreign,17777,17777) -eq 'Conflict') 'never overwrite manual or foreign proxy'
        Expect ([NnuClash.SwitchRules]::Plan($foreign,17777,0) -eq 'Conflict') 'never clear manual or foreign proxy'
    }
    $served=$c.body.Replace('%mixed-port%','7897')
    Expect ([NnuClash.SwitchRules]::VerifiedPort($served,$meta.Digest) -eq 7897) 'checked PAC'
    Expect ([NnuClash.SwitchRules]::VerifiedPort($served.Replace('7897','9090'),$meta.Digest) -eq 9090) 'port follows Clash'
    Expect ([NnuClash.SwitchRules]::VerifiedPort($served.Replace('DIRECT','PROXY'),$meta.Digest) -eq 0) 'tampered PAC'
    $script:mockVpn=$true
    Reject {Change -Undo} 'no restore while VPN in use'
    $script:mockVpn=$false
    Config ($switched.Replace((Get-SwitchHook $files.Start),'custom.ps1'))
    Reject {Change -Undo} 'preserve changed startup'
    Config $switched
    $launch=[IO.File]::ReadAllText($files.Start)
    [IO.File]::AppendAllText($files.Start,'# edit')
    Reject {Change -Undo} 'preserve edited launcher'
    [IO.File]::WriteAllText($files.Start,$launch)
    Change -Undo
    Expect ((Get-FileHash -LiteralPath $yaml).Hash -ceq $original -and -not (Test-CampusSwitch $record)) 'restore byte-exact with BOM'
    Change -Undo
    $script:policy='Undefined'
    Change
    $batchFiles=Get-SwitchFiles $record
    $batch=Get-SwitchMeta $batchFiles
    Expect ($batchFiles.Start.EndsWith('Start.bat') -and (Get-SwitchFields ([IO.File]::ReadAllText($yaml))).Path -ceq (Get-SwitchHook $batchFiles.Start)) 'stock Windows native batch launcher'
    Expect ([IO.File]::ReadAllText($batchFiles.Start).Contains($batch.ExeHash)) 'batch launcher verifies local binary'
    Reject {Set-CampusProxy $fixture $ListFile $record -Restore} 'preserve native batch hook'
    Change -Undo
    Expect ((Get-FileHash -LiteralPath $yaml).Hash -ceq $original -and -not [IO.File]::Exists($batchFiles.Start)) 'batch hook removed cleanly'
    $script:policy='RemoteSigned'
    Change
    Config ([IO.File]::ReadAllText($yaml).Replace('extra: keep','extra: changed'))
    Change -Undo
    Set-CampusProxy $fixture $ListFile $record -Restore
    Expect ([IO.File]::ReadAllText($yaml) -ceq $example.Replace('extra: keep','extra: changed')) 'full restore preserving user changes'
    Write-Host "All $script:count switch checks passed."
} finally {
    $root=[IO.Path]::GetFullPath($fixture)
    if ([IO.Path]::GetFileName($root) -ceq $id -and $id -cmatch '^nnu-switch-qa-[a-f0-9]{32}$' -and
        [IO.Path]::GetDirectoryName($root) -eq $parent -and [IO.Directory]::Exists($root) -and
        -not ((Get-Item -LiteralPath $root -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        [IO.Directory]::Delete($root,$true)
    }
}
