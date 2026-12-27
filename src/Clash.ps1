$ErrorActionPreference='Stop'
if (-not ('LocalClashPipe' -as [type])) {
    Add-Type -TypeDefinition @'
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;
public class LocalClashPipe {
    [DllImport("kernel32.dll", SetLastError=true)]
    public static extern bool GetNamedPipeServerProcessId(SafePipeHandle pipe, out uint serverId);
}
'@
}
function Invoke-LocalCore {
    param([ValidateSet('GET','PATCH')][string]$Method='GET',[ValidateSet('/configs')][string]$Path='/configs',[string]$Body='', [int]$Timeout=8000,[ref]$ServerProcessId)
    $names = @([IO.Directory]::GetFiles('\\.\pipe\') | Where-Object {$_ -match '\\verge-mihomo-(production|sidecar-release)-[0-9a-f]{64}$'})
    if ($names.Count -ne 1) {throw "无法唯一识别 Clash Verge Rev 的本机管道，请确认只运行了一个实例。找到 $($names.Count)"}
    $name = $names[0].Substring(9)
    $pipe = [IO.Pipes.NamedPipeClientStream]::new('.', $name, [IO.Pipes.PipeDirection]::InOut, [IO.Pipes.PipeOptions]::Asynchronous, [Security.Principal.TokenImpersonationLevel]::Identification)
    try {
        $pipe.Connect(2500)
        [uint32]$serverId = 0
        if (-not [LocalClashPipe]::GetNamedPipeServerProcessId($pipe.SafePipeHandle,[ref]$serverId)) {throw '无法验证管道对应的核心进程。'}
        if ((Get-Process -Id $serverId).ProcessName -ne 'verge-mihomo') {throw '管道不属于 verge-mihomo，已停止。'}
        if ($null -ne $ServerProcessId) {$ServerProcessId.Value=$serverId}
        $data = [Text.Encoding]::UTF8.GetBytes($Body)
        $header = "$Method $Path HTTP/1.0`r`nHost: localhost`r`nContent-Type: application/json`r`nConnection: close`r`nContent-Length: $($data.Length)`r`n`r`n"
        $hdr = [Text.Encoding]::ASCII.GetBytes($header)
        $pipe.Write($hdr,0,$hdr.Length)
        if ($data.Length) { $pipe.Write($data,0,$data.Length) }
        $pipe.Flush()
        $reader = [IO.StreamReader]::new($pipe,[Text.Encoding]::UTF8)
        $op = $reader.ReadToEndAsync()
        if (-not $op.Wait($Timeout)) {throw '本机管理接口超时。'}
        $parts = $op.Result -split "`r`n`r`n",2
        $status = $parts[0].Split("`r")[0]
        if ($status -notmatch '^HTTP/1\.[01] 2\d\d ') {throw "本机管理接口返回错误 $status"}
        if ($parts[1]) {return ($parts[1] | ConvertFrom-Json)}
    } finally { $pipe.Dispose() }
}

function Get-NnuRoutes {
    '0.0.0.0/0'
    '198.18.0.2/32'
    for ($bits=31; $bits -ge 18; $bits--) {
        $block=1 -shl (32-$bits)
        foreach ($n in (2*$block),(3*$block)) {
            '198.18.{0}.{1}/{2}' -f ($n -shr 8), ($n % 256), $bits
        }
    }
}
function Test-SameList($A, $B) {
    return ((@($A | Sort-Object) -join ',') -ceq (@($B | Sort-Object) -join ','))
}
function Set-CoreTunRoutes([string[]]$Routes) {
    $body=@{tun=@{enable=$true; 'route-address'=[string[]]@($Routes)}} | ConvertTo-Json -Depth 5 -Compress
    $null=Invoke-LocalCore -Method PATCH -Body $body -Timeout 15000
}
function Get-TunStatus {
    $cfg=Invoke-LocalCore
    $tun=$cfg.tun
    $adapters=@(Get-NetAdapter | Where-Object { $_.Status -eq 'Up' })
    $ec=@($adapters | Where-Object { $_.InterfaceDescription -like 'Sangfor SSL VPN*VNIC*' })
    $meta=@($adapters | Where-Object { $_.InterfaceDescription -eq 'Meta Tunnel' -and $_.Name -eq $tun.device })
    $table=@()
    if ($meta.Count -eq 1) {
        $table=@(Get-NetRoute -PolicyStore ActiveStore -AddressFamily IPv4 -InterfaceIndex $meta[0].ifIndex |
            Where-Object { $_.NextHop -eq '198.18.0.2' -and $_.RouteMetric -eq 0 } |
            ForEach-Object { $_.DestinationPrefix })
    }
    [pscustomobject]@{
        Index=$(if ($meta.Count -eq 1) { [int]$meta[0].ifIndex } else { -1 }); Tun=$tun; Port=[int]$cfg.'mixed-port'; EcUp=($ec.Count -gt 0)
        Table=$table; Active=($tun.enable -and $meta.Count -eq 1)
        Ready=($tun.enable -and $tun.'auto-route' -and $meta.Count -eq 1 -and
            $tun.'inet4-address' -contains '198.18.0.1/30' -and $table -contains '0.0.0.0/0')
    }
}
function Test-ApiPath([string]$Url, [int]$Port=0) {
    $curl=Join-Path $env:windir 'System32\curl.exe'
    $opts=@('--noproxy','*')
    if ($Port -gt 0 -and $Port -le 65535) { $opts=@('--proxy',"http://127.0.0.1:$Port",'--noproxy','no-match.invalid') }
    $answer=& $curl -q @opts --connect-timeout 6 --max-time 12 --silent --output NUL --write-out '%{http_code}' $Url
    if ($LASTEXITCODE -ne 0) { return "curl-$LASTEXITCODE" }
    return [string]$answer
}
function Test-EasyConnect {
    return [bool]@(Get-NetAdapter | Where-Object {
        $_.Status -eq 'Up' -and $_.InterfaceDescription -like 'Sangfor SSL VPN*VNIC*'
    }).Count
}
function Assert-OfflineVpn {
    if (Test-EasyConnect) { throw '请先断开 EasyConnect，再继续操作。' }
}
function Assert-LocalSession {
    $session=[Diagnostics.Process]::GetCurrentProcess().SessionId
    $clients=@(Get-Process -Name 'clash-verge' -ErrorAction SilentlyContinue)
    $others=@(Get-Process -Name 'explorer' -ErrorAction SilentlyContinue | Where-Object {$_.SessionId -ne $session})
    if ($clients.Count -ne 1 -or $clients[0].SessionId -ne $session -or $others.Count) {
        throw '请在单用户会话中运行一个 Clash Verge Rev 客户端。DNS 规则会影响这台电脑的所有用户。'
    }
}
function Get-MetaV6Defaults([int]$Index) {
    # The core plans IPv6 independently. Make sure its actual default routes survive a TUN rebuild.
    Get-NetRoute -AddressFamily IPv6 -PolicyStore ActiveStore |
        Where-Object { $_.InterfaceIndex -eq $Index -and $_.DestinationPrefix -in '::/0','::/1','8000::/1' } |
        ForEach-Object { $_.DestinationPrefix }
}
function Test-RoutingMode($Status,[bool]$Patched) {
    if (-not $Status.Ready) {return $false}
    foreach ($key in 'route-address-set','route-exclude-address','route-exclude-address-set',
                      'inet4-route-address','inet6-route-address','inet4-route-exclude-address','inet6-route-exclude-address') {
        if ($Status.Tun.$key) {return $false}
    }
    if ($Patched) {
        $expected=@(Get-NnuRoutes)
        return ((Test-SameList $Status.Tun.'route-address' $expected) -and (Test-SameList $Status.Table $expected))
    }
    return (-not $Status.Tun.'route-address' -and (Test-SameList $Status.Table @('0.0.0.0/0')))
}
function Wait-RoutingMode([bool]$Patched) {
    for ($attempt=0; $attempt -lt 6; $attempt++) {
        Start-Sleep -Milliseconds 1000
        try {
            $live=Get-TunStatus
            if (Test-RoutingMode $live $Patched) {return $live}
        } catch {if ($attempt -eq 5) {throw}}
    }
    throw 'Windows 路由表与 Clash 配置不一致，请检查虚拟网卡。'
}
function Get-RouteIndex([string]$Address) {
    $r=@(Find-NetRoute -RemoteIPAddress $Address -ErrorAction Stop | Where-Object { $_.DestinationPrefix })
    if ($r.Count -ne 1) {throw '无法确定系统选路。'}
    return [int]$r[0].InterfaceIndex
}
function Assert-FakeIp([int]$Index) {
    if ((Get-RouteIndex '198.18.0.2') -ne $Index) {throw 'Clash 的 DNS 地址没有走 Meta。'}
    foreach ($hostName in 'chatgpt.com','api.openai.com') {
        $answers=@(Resolve-DnsName -Name $hostName -Type A -Server '198.18.0.2' -QuickTimeout -DnsOnly |
            Where-Object {$_.IPAddress} | ForEach-Object {$_.IPAddress})
        if (-not $answers.Count -or @($answers | Where-Object {$_ -notlike '198.18.*'}).Count) {
            throw 'Clash 未对 OpenAI 返回 198.18.x.x 虚拟地址。请核对 Fake-IP 模式和过滤列表。'
        }
        foreach ($addr in $answers) {
            if ((Get-RouteIndex $addr) -ne $Index) {throw 'Clash 虚拟地址当前未走 Meta。'}
        }
    }
}
function Assert-RenderedPool {
    param([switch]$BeforeTun)
    $file=Join-Path $appDir 'clash-verge.yaml'
    if (-not [IO.File]::Exists($file)) {throw '没有找到运行配置。请先启动 Clash Verge Rev。'}
    # Read only the three settings needed for the extension. Never log the file.
    $inDns=$false
    $values=@{}
    foreach ($line in [IO.File]::ReadAllLines($file)) {
        if ($line -match '^dns:\s*(#.*)?$') { $inDns=$true; continue }
        if (-not $inDns) {continue}
        if ($line -match '^[a-zA-Z]') {break}
        if ($line -match '^  (enhanced-mode|fake-ip-range|enable):\s*[''"]?([a-z0-9./-]+)[''"]?\s*(#.*)?$') {
            $values[$Matches[1]]=$Matches[2]
        }
    }
    # With TUN off, Verge may not have rendered DNS defaults yet. Still reject explicit conflicts.
    if ($BeforeTun -and (-not $values.ContainsKey('enhanced-mode') -or $values.'enhanced-mode' -ceq 'fake-ip') -and
        (-not $values.ContainsKey('fake-ip-range') -or $values.'fake-ip-range' -ceq '198.18.0.1/16')) {return}
    if ($values.enable -ne 'true' -or $values.'enhanced-mode' -ne 'fake-ip' -or $values.'fake-ip-range' -ne '198.18.0.1/16') {
        throw '本版适用于启用 DNS、fake-ip 模式且地址池为 198.18.0.1/16 的订阅。'
    }
}
function Test-RenderedRoutes {
    # Runtime PATCH updates the kernel before the next regeneration of this file.
    $lines=[IO.File]::ReadAllLines((Join-Path $appDir 'clash-verge.yaml'))
    $inTun=$false
    $inRoutes=$false
    $found=@()
    foreach ($line in $lines) {
        if ($line -match '^tun:\s*$') {$inTun=$true; continue}
        if (-not $inTun) {continue}
        if ($line -match '^\S') {break}
        if ($line -match '^  route-address:\s*$') {$inRoutes=$true; continue}
        if (-not $inRoutes) {continue}
        if ($line -match '^\s+-\s+[''"]?([0-9./]+)[''"]?\s*$') {$found+=$Matches[1]; continue}
        if ($line -match '\S') {break}
    }
    return (Test-SameList $found @(Get-NnuRoutes))
}
function Get-EndpointHealth {
    $direct=Test-ApiPath 'https://chatgpt.com/backend-api/codex/models'
    $api=Test-ApiPath 'https://api.openai.com/v1/models'
    return [pscustomobject]@{Codex=$direct; Api=$api; Ok=($direct -in '200','401' -and $api -in '200','401')}
}
function Assert-EndpointHealth {
    foreach ($attempt in 1,2) {
        $report=Get-EndpointHealth
        if ($report.Ok) {return}
        if ($attempt -eq 1) {Start-Sleep -Seconds 1}
    }
    throw "匿名连接未通过（Codex $($report.Codex)，API $($report.Api)）。请确认单开 Clash 时两个接口已可用。"
}
