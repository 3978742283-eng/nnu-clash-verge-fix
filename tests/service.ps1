#Requires -Version 5.1
# Use inert text files, a fake service inventory and a mock launcher. No UAC or real installs.
$ErrorActionPreference='Stop'
$src=Join-Path (Split-Path -Parent $PSScriptRoot) 'src'
. "$src\Profile.ps1"
. "$src\Service.ps1"
$script:checks=0
function Assert-ServiceCase([bool]$OK,[string]$Label) {
    if (-not $OK) {throw "FAILED $Label"}
    $script:checks++
}
function Expect-ServiceStop([scriptblock]$Action,[string]$Message) {
    $stopped=$false
    try {& $Action} catch {
        if ($_.Exception.Message -notlike ('*'+$Message+'*')) {throw}
        $stopped=$true
    }
    Assert-ServiceCase $stopped ('expected refusal '+$Message)
}
$parent=[IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\')
$name='nnu-svc-'+[guid]::NewGuid().ToString('N')
$dir=Join-Path $parent $name
$script:tree=Join-Path $dir 'Clash Verge'
$cpu=$env:PROCESSOR_ARCHITECTURE
$official=Get-QuickServiceHashes
Assert-ServiceCase ($official.Count -eq 6 -and $official['clash-verge.exe'] -ceq '51BE08ED605E6AA6844F514342D094FFEF0753B9E3E8A26DC5428758B7033B8B') 'upstream application'
Assert-ServiceCase ($official['resources\clash-verge-service-install.exe'] -ceq '913F889640A12FC4C2E7649C8861A394BA7148BCA73FDE8CF51262B10CC2F62B') 'upstream installer'
$script:fixture=@{}
function Get-QuickServiceRoot {return $script:tree}
function Get-QuickServiceHashes {return $script:fixture}
function Assert-OfflineVpn {if ($script:connected) {throw 'vpn active'}}
function Get-QuickClient {if ($script:opened) {return $true}}
function Assert-QuickProgram {param($App) if ($App.Path -ine (Join-Path $script:tree 'clash-verge.exe')) {throw 'wrong exe'}}
function Get-CimInstance {
    param($ClassName,$Filter,$ErrorAction)
    if ($ClassName -ne 'Win32_Service' -or $Filter -cne "Name='clash_verge_service'") {throw 'wrong query'}
    if ($script:state -eq 'Error') {throw 'cim unavailable'}
    if ($script:state -in 'Missing','Stale','Registry') {return}
    $kind=if ($script:state -eq 'Disabled') {'Disabled'} else {'Auto'}
    [pscustomobject]@{Name='clash_verge_service';State=$script:state;StartMode=$kind}
}
function Get-Service {
    param($ErrorAction)
    if ($script:state -eq 'Stale') {[pscustomobject]@{Name='clash_verge_service'}}
}
function Test-QuickServiceKey {return ($script:state -eq 'Registry')}
function Start-Process {
    param($FilePath,$ArgumentList,$WorkingDirectory,$WindowStyle,[switch]$Wait,[switch]$PassThru,$ErrorAction,$Verb)
    $script:calls++
    $resources=Join-Path $script:tree 'resources'
    $argsExpected='--prepare-install --prompt "Clash Verge Service" --core verge-mihomo.exe "'+$script:tree+'\verge-mihomo.exe" --core verge-mihomo-alpha.exe "'+$script:tree+'\verge-mihomo-alpha.exe"'
    Assert-ServiceCase ($WorkingDirectory -ceq $resources -and $FilePath -ceq (Join-Path $resources 'clash-verge-service-install.exe')) 'only local installer'
    Assert-ServiceCase ($Wait -and $PassThru -and -not $Verb -and $WindowStyle -eq 'Hidden' -and $ArgumentList -ceq $argsExpected) 'vendor arguments and no elevated script'
    $busy=$false
    try {$test=[IO.File]::OpenWrite($FilePath);$test.Dispose()} catch {$busy=$true}
    Assert-ServiceCase $busy 'verified file remains locked during installation'
    if ($script:result -eq 'success') {$script:state='Running'}
    [pscustomobject]@{ExitCode=([int]($script:result -eq 'cancel'))}
}
try {
    $env:PROCESSOR_ARCHITECTURE='AMD64'
    $script:connected=$script:opened=$false
    $script:calls=0
    $script:state='Running'
    $unknown=[pscustomobject]@{Path='unused';Version='0.0.0';Hash=''}
    Assert-ServiceCase (-not (Test-QuickServiceRequired $unknown)) 'existing running service never needs installation'
    Install-QuickService $unknown
    Assert-ServiceCase ($script:calls -eq 0) 'skip installation for running service'
    foreach ($s in 'Stopped','Disabled','Stale','Registry') {
        $script:state=$s
        Expect-ServiceStop {Test-QuickServiceRequired $unknown} '已注册'
    }
    $script:state='Error'
    Expect-ServiceStop {Test-QuickServiceRequired $unknown} '未能确认'
    $script:state='Missing'
    Expect-ServiceStop {Test-QuickServiceRequired $unknown} '请用 Clash Verge'
    [void][IO.Directory]::CreateDirectory((Join-Path $script:tree 'resources'))
    foreach ($relative in $official.Keys) {
        $file=Join-Path $script:tree $relative
        [IO.File]::WriteAllText($file,('sample '+$relative))
        $script:fixture[$relative]=(Get-FileHash -LiteralPath $file).Hash
    }
    $app=[pscustomobject]@{Path=(Join-Path $script:tree 'clash-verge.exe');Version='2.6.0';Hash=$script:fixture['clash-verge.exe']}
    $app.Version='2.6.1'
    Expect-ServiceStop {Test-QuickServiceRequired $app} '2.6.0 x64'
    $app.Version='2.6.0'
    $env:PROCESSOR_ARCHITECTURE='ARM64'
    Expect-ServiceStop {Test-QuickServiceRequired $app} '2.6.0 x64'
    $env:PROCESSOR_ARCHITECTURE='AMD64'
    $app.Path=Join-Path $dir 'clash-verge.exe'
    Expect-ServiceStop {Test-QuickServiceRequired $app} '2.6.0 x64'
    $app.Path=Join-Path $script:tree 'clash-verge.exe'
    Assert-ServiceCase (Test-QuickServiceRequired $app) 'missing with intact fixture'
    foreach ($relative in $official.Keys) {
        $file=Join-Path $script:tree $relative
        [IO.File]::AppendAllText($file,'edited')
        Expect-ServiceStop {Install-QuickService $app} '请用 Clash Verge'
        [IO.File]::WriteAllText($file,('sample '+$relative))
    }
    $script:opened=$true
    Expect-ServiceStop {Install-QuickService $app} '退出 Clash'
    $script:opened=$false
    $script:connected=$true
    Expect-ServiceStop {Install-QuickService $app} 'vpn active'
    $script:connected=$false
    Assert-ServiceCase ($script:calls -eq 0) 'all failures before authorization'
    $script:result='cancel'
    Expect-ServiceStop {Install-QuickService $app} '授权被取消'
    $script:result='no-start'
    Expect-ServiceStop {Install-QuickService $app} '尚未确认'
    $script:result='success'
    Install-QuickService $app
    Install-QuickService $app
    Assert-ServiceCase ($script:state -ceq 'Running' -and $script:calls -eq 3) 'success confirmed without a second launch'
    Write-Host "All $script:checks service checks passed."
} finally {
    $env:PROCESSOR_ARCHITECTURE=$cpu
    if ([IO.Directory]::Exists($dir) -and [IO.Path]::GetDirectoryName([IO.Path]::GetFullPath($dir)) -eq $parent -and
        [IO.Path]::GetFileName($dir) -ceq $name -and $name -cmatch '^nnu-svc-[a-f0-9]{32}$' -and
        -not ((Get-Item -LiteralPath $dir -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        [IO.Directory]::Delete($dir,$true)
    }
}
