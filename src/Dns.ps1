# The only file started with UAC. No paths, domains or executables from the caller.
param(
    [ValidateSet('Status','Install','Remove')][string]$DnsAction='Status',
    [ValidatePattern('^[a-f0-9]{32}$')][string]$OwnerId
)
$ErrorActionPreference='Stop'
$dnsLabel='NNU-Clash-Verge-OpenAI-v1'
$dnsTargets=@('chatgpt.com','.chatgpt.com','openai.com','.openai.com')
$dnsServer='198.18.0.2'

function Test-DnsOverlap($Rules) {
    foreach ($rule in $Rules) {
        foreach ($ns in @($rule.Namespace)) {
            $s=([string]$ns).Trim().Trim('.').ToLowerInvariant()
            if (-not $s) {return $true}
            foreach ($domain in 'chatgpt.com','openai.com') {
                if ($s -eq $domain -or $s.EndsWith('.'+$domain) -or $domain.EndsWith('.'+$s)) {return $true}
            }
        }
    }
    return $false
}
function Get-ToolRule([string]$Id) {
    $found=@(Get-DnsClientNrptRule | Where-Object {$_.DisplayName -ceq $dnsLabel})
    if (-not $found.Count) { return $null }
    if ($found.Count -ne 1 -or $Id -cnotmatch '^[a-f0-9]{32}$' -or
        $found[0].Comment -cne ('nnu-clash-verge-fix/'+$Id) -or
        ($found[0].NameServers -join ',') -cne $dnsServer -or
        (($found[0].Namespace | Sort-Object) -join ',') -cne (($dnsTargets | Sort-Object) -join ',')) {
        throw '发现不同安装实例或已编辑的 DNS 策略，停止操作。'
    }
    return $found[0]
}
function Test-PolicyEffective {
    $active=@(Get-DnsClientNrptPolicy -Effective | Where-Object {
        ($_.NameServers -join ',') -ceq $dnsServer
    } | ForEach-Object {$_.Namespace})
    foreach ($ns in $dnsTargets) {if ($ns -notin $active) {return $false}}
    return $true
}
function Assert-PolicyFree {
    if ((Test-DnsOverlap @(Get-DnsClientNrptRule)) -or (Test-DnsOverlap @(Get-DnsClientNrptPolicy -Effective))) {
        throw '已有适用于 OpenAI 的本机或组织 DNS 策略，已保留。'
    }
}
function Test-SystemAnswers {
    foreach ($name in 'chatgpt.com','api.openai.com') {
        $v4=@([Net.Dns]::GetHostAddresses($name) | Where-Object AddressFamily -eq InterNetwork)
        if (-not $v4.Count -or @($v4 | Where-Object {$_.IPAddressToString -notlike '198.18.*'}).Count) {return $false}
    }
    return $true
}
function Assert-LocalResolver {
    $route=@(Find-NetRoute -RemoteIPAddress $dnsServer | Where-Object {$_.DestinationPrefix})
    if ($route.Count -ne 1 -or $route[0].DestinationPrefix -ne '198.18.0.2/32' -or
        $route[0].NextHop -ne $dnsServer -or (Get-NetAdapter -InterfaceIndex $route[0].InterfaceIndex).InterfaceDescription -ne 'Meta Tunnel') {
        throw '未发现预期的 Meta DNS 主机路由。'
    }
    foreach ($name in 'chatgpt.com','api.openai.com') {
        $a=@(Resolve-DnsName -Name $name -Type A -DnsOnly -Server $dnsServer -QuickTimeout | Where-Object {$_.IPAddress})
        if (-not $a.Count -or @($a | Where-Object {$_.IPAddress -notlike '198.18.*'}).Count) {throw '本机 DNS 验证失败。'}
    }
}
function Update-ToolRule([string]$Id,[string]$Operation) {
    if ($Id -cnotmatch '^[a-f0-9]{32}$') {throw '安装标识无效。'}
    $existing=Get-ToolRule $Id
    if ($Operation -eq 'Remove') {
        if ($existing) {
            Remove-DnsClientNrptRule -Name $existing.Name -Force
            Clear-DnsClientCache
            if (Get-ToolRule $Id) {throw '未能移除本工具的策略。'}
        }
        return
    }
    if ($Operation -ne 'Install' -or $existing) {return}
    Assert-PolicyFree
    Assert-LocalResolver
    $passed=$false
    $created=$null
    try {
        $created=Add-DnsClientNrptRule -DisplayName $dnsLabel -Comment ('nnu-clash-verge-fix/'+$Id) -Namespace $dnsTargets -NameServers $dnsServer -PassThru
        Start-Sleep -Milliseconds 800
        Clear-DnsClientCache
        $saved=Get-ToolRule $Id
        if (-not $saved -or $saved.Name -ne $created.Name -or -not (Test-PolicyEffective) -or -not (Test-SystemAnswers)) {
            throw '专用 DNS 策略未生效。'
        }
        $passed=$true
    } finally {
        if (-not $passed -and $created -and $created.Name) {
            $mine=Get-ToolRule $Id
            if ($mine -and $mine.Name -eq $created.Name) {
                Remove-DnsClientNrptRule -Name $mine.Name -Force
                Clear-DnsClientCache
            }
        }
    }
}

if ($MyInvocation.InvocationName -ne '.') {
    if ($DnsAction -eq 'Status') { Test-PolicyEffective; return }
    try {
        $me=[Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
        if (-not $me.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {exit 2}
        Update-ToolRule $OwnerId $DnsAction
        exit 0
    } catch { exit (100+$_.InvocationInfo.ScriptLineNumber) }
}
