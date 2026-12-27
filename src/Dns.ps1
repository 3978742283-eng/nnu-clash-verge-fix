# The only file started with UAC. No paths, domains or executables from the caller.
param(
    [ValidateSet('Status','Install','Remove')][string]$DnsAction='Status',
    [ValidatePattern('^[a-f0-9]{32}$')][string]$OwnerId,
    [ValidateSet('OpenAI','Web')][string]$DnsGroup='OpenAI'
)
$ErrorActionPreference='Stop'
$dnsLabel='NNU-Clash-Verge-OpenAI-v1'
$dnsTargets=@('chatgpt.com','.chatgpt.com','openai.com','.openai.com')
$dnsServer='198.18.0.2'

$webLabel='NNU-Clash-Verge-Web-v1'
# Fixed opt-in list. No domain, IP address or path is accepted from the caller.
$webDomains=@(
    'google.com','google.com.hk','google.com.tw','google.com.sg','google.co.jp','google.co.uk','google.ca',
    'gstatic.com','googleapis.com','googleusercontent.com','ggpht.com',
    'youtube.com','youtube-nocookie.com','youtu.be','ytimg.com','googlevideo.com',
    'wikipedia.org','wikimedia.org','huggingface.co','hf.co',
    'x.com','twitter.com','twimg.com','t.co','facebook.com','fbcdn.net','instagram.com','cdninstagram.com',
    'reddit.com','redd.it','redditstatic.com','redditmedia.com','perplexity.ai'
)
$webTargets=@(foreach ($domain in $webDomains) { $domain; '.'+$domain })
function Get-RuleLabel([ValidateSet('OpenAI','Web')][string]$Group) {
    if ($Group -eq 'Web') {return $webLabel}
    return $dnsLabel
}
function Get-RuleTargets([ValidateSet('OpenAI','Web')][string]$Group) {
    if ($Group -eq 'Web') {return $webTargets}
    return $dnsTargets
}
function Get-RuleProbes([ValidateSet('OpenAI','Web')][string]$Group) {
    if ($Group -eq 'Web') {return @('www.google.com','accounts.google.com','www.youtube.com')}
    return @('chatgpt.com','api.openai.com')
}

function Test-DnsOverlap($Rules,[string]$Group='OpenAI') {
    $domains=@(Get-RuleTargets $Group | Where-Object { -not $_.StartsWith('.') })
    foreach ($rule in $Rules) {
        foreach ($ns in @($rule.Namespace)) {
            $s=([string]$ns).Trim().Trim('.').ToLowerInvariant()
            if (-not $s) {return $true}
            foreach ($domain in $domains) {
                if ($s -eq $domain -or $s.EndsWith('.'+$domain) -or $domain.EndsWith('.'+$s)) {return $true}
            }
        }
    }
    return $false
}
function Get-ToolRule([string]$Id,[string]$Group='OpenAI') {
    $label=Get-RuleLabel $Group
    $targets=@(Get-RuleTargets $Group)
    $found=@(Get-DnsClientNrptRule | Where-Object {$_.DisplayName -ceq $label})
    if (-not $found.Count) { return $null }
    if ($found.Count -ne 1 -or $Id -cnotmatch '^[a-f0-9]{32}$' -or
        $found[0].Comment -cne ('nnu-clash-verge-fix/'+$Id) -or
        ($found[0].NameServers -join ',') -cne $dnsServer -or
        (($found[0].Namespace | Sort-Object) -join ',') -cne (($targets | Sort-Object) -join ',')) {
        throw '发现不同安装实例或已编辑的 DNS 策略，停止操作。'
    }
    return $found[0]
}
function Test-PolicyEffective([string]$Group='OpenAI') {
    $active=@(Get-DnsClientNrptPolicy -Effective | Where-Object {
        ($_.NameServers -join ',') -ceq $dnsServer
    } | ForEach-Object {$_.Namespace})
    foreach ($ns in (Get-RuleTargets $Group)) {if ($ns -notin $active) {return $false}}
    return $true
}
function Assert-PolicyFree([string]$Group='OpenAI') {
    if ((Test-DnsOverlap @(Get-DnsClientNrptRule) $Group) -or (Test-DnsOverlap @(Get-DnsClientNrptPolicy -Effective) $Group)) {
        throw '已有重叠的本机或组织 DNS 策略，已保留。'
    }
}
function Test-SystemAnswers([string]$Group='OpenAI') {
    foreach ($name in (Get-RuleProbes $Group)) {
        $v4=@([Net.Dns]::GetHostAddresses($name) | Where-Object AddressFamily -eq InterNetwork)
        if (-not $v4.Count -or @($v4 | Where-Object {$_.IPAddressToString -notlike '198.18.*'}).Count) {return $false}
    }
    return $true
}
function Assert-LocalResolver([string]$Group='OpenAI') {
    $route=@(Find-NetRoute -RemoteIPAddress $dnsServer | Where-Object {$_.DestinationPrefix})
    if ($route.Count -ne 1 -or $route[0].DestinationPrefix -ne '198.18.0.2/32' -or
        $route[0].NextHop -ne $dnsServer -or (Get-NetAdapter -InterfaceIndex $route[0].InterfaceIndex).InterfaceDescription -ne 'Meta Tunnel') {
        throw '未发现预期的 Meta DNS 主机路由。'
    }
    foreach ($name in (Get-RuleProbes $Group)) {
        $a=@(Resolve-DnsName -Name $name -Type A -DnsOnly -Server $dnsServer -QuickTimeout | Where-Object {$_.IPAddress})
        if (-not $a.Count -or @($a | Where-Object {$_.IPAddress -notlike '198.18.*'}).Count) {throw '本机 DNS 验证失败。'}
        foreach ($ip in $a) {
            $selected=@(Find-NetRoute -RemoteIPAddress $ip.IPAddress | Where-Object { $_.DestinationPrefix })
            if ($selected.Count -ne 1 -or $selected[0].InterfaceIndex -ne $route[0].InterfaceIndex) {throw '虚拟地址未走 Meta。'}
        }
    }
}
function Update-ToolRule([string]$Id,[string]$Operation,[ValidateSet('OpenAI','Web')][string]$Group='OpenAI') {
    $label=Get-RuleLabel $Group
    $targets=@(Get-RuleTargets $Group)
    if ($Id -cnotmatch '^[a-f0-9]{32}$') {throw '安装标识无效。'}
    $existing=Get-ToolRule $Id $Group
    if ($Operation -eq 'Remove') {
        if ($existing) {
            Remove-DnsClientNrptRule -Name $existing.Name -Force
            Clear-DnsClientCache
            if (Get-ToolRule $Id $Group) {throw '未能移除本工具的策略。'}
        }
        return
    }
    if ($Operation -ne 'Install' -or $existing) {return}
    if ($Group -eq 'Web' -and (-not (Get-ToolRule $Id 'OpenAI') -or -not (Test-PolicyEffective 'OpenAI'))) {
        throw '网页分流需要同一安装的基础规则。'
    }
    Assert-PolicyFree $Group
    Assert-LocalResolver $Group
    $passed=$false
    $created=$null
    try {
        $created=Add-DnsClientNrptRule -DisplayName $label -Comment ('nnu-clash-verge-fix/'+$Id) -Namespace $targets -NameServers $dnsServer -PassThru
        Start-Sleep -Milliseconds 800
        Clear-DnsClientCache
        $saved=Get-ToolRule $Id $Group
        if (-not $saved -or $saved.Name -ne $created.Name -or -not (Test-PolicyEffective $Group) -or -not (Test-SystemAnswers $Group)) {
            throw '专用 DNS 策略未生效。'
        }
        $passed=$true
    } finally {
        if (-not $passed -and $created -and $created.Name) {
            $mine=Get-ToolRule $Id $Group
            if ($mine -and $mine.Name -eq $created.Name) {
                Remove-DnsClientNrptRule -Name $mine.Name -Force
                Clear-DnsClientCache
            }
        }
    }
}

if ($MyInvocation.InvocationName -ne '.') {
    if ($DnsAction -eq 'Status') { Test-PolicyEffective $DnsGroup; return }
    try {
        $me=[Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
        if (-not $me.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {exit 2}
        Update-ToolRule $OwnerId $DnsAction $DnsGroup
        exit 0
    } catch { exit (100+$_.InvocationInfo.ScriptLineNumber) }
}
