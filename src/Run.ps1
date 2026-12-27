#Requires -Version 5.1
param([ValidateSet('Check','Install','InstallMulti','Restore','WebOn','WebOff','AutoOn','AutoOff','Lookup','SwitchOn','SwitchOff','OneClick')][string]$Mode='Check')
$ErrorActionPreference='Stop'
$appDir=Join-Path $env:APPDATA 'io.github.clash-verge-rev.clash-verge-rev'
$stateDir=Join-Path $env:LOCALAPPDATA 'NNU-Clash-Verge-Fix'
$statePath=Join-Path $stateDir 'state.json'
$pacState=Join-Path $stateDir 'pac-v1.json'
$switchSource=Join-Path $PSScriptRoot 'CampusSwitch.cs'
$campusList=Join-Path (Split-Path -Parent $PSScriptRoot) 'Campus.txt'
$dnsFile=Join-Path $PSScriptRoot 'Dns.ps1'
$jsFile=Join-Path $PSScriptRoot 'NNU.js'
$dnsDigest='26705E3679314B7076D96C7F2E9465C1C14A84841E4606C123847E34A40F4D09'
$jsDigest='DB0E70A057AC238222A6C526C1C2A29A001979565AAC02F806CEB545D206382E'
$mutex=$null
$locked=$false
try {
    if (-not [Environment]::Is64BitProcess -or $PSVersionTable.PSEdition -ne 'Desktop') {throw '请用 64 位 Windows PowerShell 5.1 运行，或使用根目录的 .cmd 文件。'}
    if ((Get-FileHash -LiteralPath $dnsFile -Algorithm SHA256).Hash -cne $dnsDigest) {throw 'DNS 脚本与本版本不匹配。请重新解压完整 ZIP。'}
    . "$PSScriptRoot\Profile.ps1"
    . "$PSScriptRoot\Clash.ps1"
    . $dnsFile
    . "$PSScriptRoot\Campus.ps1"
    . "$PSScriptRoot\PacCheck.ps1"
    . "$PSScriptRoot\Switch.ps1"
    . "$PSScriptRoot\Preferences.ps1"
    . "$PSScriptRoot\Fix.ps1"
    if ($Mode -eq 'OneClick') {
        . "$PSScriptRoot\Service.ps1"
        . "$PSScriptRoot\OneClick.ps1"
    }
    if ($Mode -notin 'Check','Lookup') {
        $mutex=[Threading.Mutex]::new($false,'Global\NNU-Clash-Verge-Fix-v1')
        try {$locked=$mutex.WaitOne(0)} catch [Threading.AbandonedMutexException] {$locked=$true}
        if (-not $locked) {throw '另一个安装或还原正在运行。'}
    }
    switch ($Mode) {
        'OneClick' { Install-NnuOneClick }
        'Install' { Install-NnuFix }
        'InstallMulti' { Install-NnuFix -GlobalScope }
        'WebOn'   { Install-NnuWeb }
        'WebOff'  { Uninstall-NnuWeb }
        'AutoOn'  { Install-NnuAuto }
        'AutoOff' { Uninstall-NnuAuto }
        'Lookup'  { Show-NnuLookup }
        'SwitchOn'  { Install-NnuSwitch }
        'SwitchOff' { Uninstall-NnuSwitch }
        'Restore' { Uninstall-NnuFix }
        'Check'   { Show-NnuStatus }
    }
} catch {
    Write-Host ('未完成。'+$_.Exception.Message) -ForegroundColor Yellow
    exit 1
} finally {
    if ($locked) {$mutex.ReleaseMutex()}
    if ($null -ne $mutex) {$mutex.Dispose()}
}
