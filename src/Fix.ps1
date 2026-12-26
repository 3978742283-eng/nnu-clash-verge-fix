# All file and TUN operations run as the desktop user. Only the fixed DNS helper elevates.
function Set-ToolDns([string]$Id,[bool]$Enable) {
    if ($Id -cnotmatch '^[a-f0-9]{32}$') {throw '安装编号校验失败。'}
    if ([bool](Get-ToolRule $Id) -eq $Enable) {return}
    if ((Get-FileHash -LiteralPath $dnsFile -Algorithm SHA256).Hash -cne $dnsDigest) {throw 'DNS 脚本校验失败，请重新解压原版文件。'}
    $action=if ($Enable) {'Install'} else {'Remove'}
    $exe=Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $arguments='-NoLogo -NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -File "'+$dnsFile+'" -DnsAction '+$action+' -OwnerId '+$Id
    Write-Host '请在 Windows 提示中确认 OpenAI 专用 DNS 规则的变更。'
    $proc=Start-Process -FilePath $exe -WorkingDirectory "$env:SystemRoot\System32" -ArgumentList $arguments -Verb RunAs -WindowStyle Hidden -PassThru -Wait
    if ($proc.ExitCode -ne 0 -or [bool](Get-ToolRule $Id) -ne $Enable) {
        throw "DNS 策略操作未完成，返回码 $($proc.ExitCode)。"
    }
}
function Assert-SameProfile($Binding) {
    $now=Get-SelectedBinding
    if ($now.Profile -cne $Binding.Profile -or $now.Script -cne $Binding.Script) {
        throw '当前订阅已变化。请切回安装时的订阅，或先执行一键还原。'
    }
}
function Restore-File($Backup) {
    $path=Get-ScriptPath $Backup.Script
    $hash=(Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash
    if ($hash -ceq $Backup.OriginalHash) {return}
    if ($hash -cne $Backup.PatchHash) {throw '扩展已被用户编辑，保留当前版本和备份。请手动核对。'}
    Set-ProfileBytes $path $Backup.PatchHash ([Convert]::FromBase64String($Backup.Original))
}
function Reset-ManagedTun($Backup) {
    # A stopped core will pick up the restored file on its next start.
    if (-not (Get-Process -Name 'verge-mihomo' -ErrorAction SilentlyContinue)) {return}
    $selected=Get-SelectedBinding
    if ($selected.Profile -cne $Backup.Profile -or $selected.Script -cne $Backup.Script) {return}
    Assert-LocalSession
    $live=Get-TunStatus
    if (-not $live.Tun.enable -or -not $live.Tun.'route-address') {return}
    if (-not (Test-SameList $live.Tun.'route-address' @(Get-NnuRoutes))) {
        Write-Host '运行中的路由已另行修改，保留现状。' -ForegroundColor Yellow
        return
    }
    Set-CoreTunRoutes -Routes @()
    $null=Wait-RoutingMode $false
}
function Remove-OrphanDns {
    $rules=@(Get-DnsClientNrptRule | Where-Object {$_.DisplayName -ceq $dnsLabel})
    if (-not $rules.Count) {return $false}
    if ($rules.Count -ne 1 -or $rules[0].Comment -cnotmatch '^nnu-clash-verge-fix/([a-f0-9]{32})$') {
        throw '发现同名策略，无法核实来源，未删除。'
    }
    $owner=$Matches[1]
    if (-not (Get-ToolRule $owner)) {throw '无法核实 DNS 策略。'}
    Write-Host '找不到本账号的有效备份，但检测到本工具的全机 DNS 规则。只删除该规则会影响其他登录用户。' -ForegroundColor Yellow
    if ((Read-Host '要单独撤回这条 DNS 规则，请输入 DNS。其他输入取消') -cne 'DNS') {throw '已取消。'}
    Set-ToolDns $owner $false
    Write-Host '仅撤回了匹配的 DNS 规则。请到原账号核对订阅脚本。' -ForegroundColor Yellow
    return $true
}
function Uninstall-NnuFix {
    $invalid=$false
    try {$b=Get-Backup} catch {$invalid=$true; $b=$null}
    if (-not $b) {
        if (Remove-OrphanDns) {return}
        if ($invalid) {throw '备份异常。已保留文件，请到原账号核对订阅扩展。'}
        Write-Host '没有本工具的安装记录，未更改任何设置。'
        return
    }
    Assert-OfflineVpn
    Set-ToolDns $b.Id $false
    Write-Host '已确认本工具的 OpenAI DNS 规则不再存在。'
    Restore-File $b
    try {Reset-ManagedTun $b} catch {
        throw '订阅文件已还原。请退出 Clash Verge 再运行一次还原，以清理安装记录。'
    }
    Remove-Backup $b
    Write-Host '还原完成。可按原来的方式启动 Clash Verge。' -ForegroundColor Green
}
function Install-NnuFix {
    Assert-OfflineVpn
    Assert-LocalSession
    Write-Host '正在检查当前订阅、Meta 网卡、Fake-IP 和已有策略。'
    $b=Get-Backup
    $binding=Get-SelectedBinding
    if ($b) {Assert-SameProfile $b}
    $path=Get-ScriptPath $binding.Script
    $live=Get-TunStatus
    Assert-RenderedPool
    $patched=Test-RoutingMode $live $true
    if (-not $patched -and -not (Test-RoutingMode $live $false)) {
        throw '请开启 Clash 虚拟网卡和自动路由。本版不覆盖自定义路由或排除网段。'
    }
    $ipv6Before=@(Get-MetaV6Defaults $live.Index)
    $patch=[IO.File]::ReadAllBytes($jsFile)
    $digest=Get-Sha256 $patch
    if ($digest -cne $jsDigest) {throw '扩展脚本校验失败。请重新解压原版文件。'}
    $before=[IO.File]::ReadAllBytes($path)
    $beforeHash=Get-Sha256 $before
    if (-not $b -and $patched -and $beforeHash -ceq $digest -and (Test-PolicyEffective)) {
        Write-Host '已存在等效修复，本版本没有接管它。请用原来的工具还原。'
        return
    }
    if (-not $b -and ($patched -or -not (Test-DefaultScript $before))) {
        throw '已有自定义扩展或路由，未覆盖。请参阅 README。'
    }
    if ($b -and ($b.PatchHash -cne $digest -or $beforeHash -cnotin $b.OriginalHash,$b.PatchHash)) {
        throw '扩展内容或工具版本已变，请先使用原版本核对还原。'
    }
    $hadPolicy=($null -ne $b -and [bool](Get-ToolRule $b.Id))
    if (-not $hadPolicy) {Assert-PolicyFree}
    Assert-FakeIp $live.Index
    Write-Host '测试不带凭据的 Codex 和 OpenAI API 连接。'
    Assert-EndpointHealth
    Assert-OfflineVpn
    Assert-SameProfile $binding
    if (-not (Test-RoutingMode (Get-TunStatus) $patched)) {throw '预检期间路由已变化，请重新检测。'}
    $first=($null -eq $b)
    if ($first) { $b=Save-Backup $binding $before $digest }
    $changedTun=$false
    $changedFile=$false
    $requestedDns=$false
    try {
        if ($beforeHash -cne $digest) {
            $changedFile=$true
            Set-ProfileBytes $path $beforeHash $patch
        }
        if (-not $patched) {
            Write-Host '正在更新 Clash 虚拟路由，TUN 可能短暂重连。'
            $changedTun=$true
            Set-CoreTunRoutes -Routes @(Get-NnuRoutes)
        }
        $live=Wait-RoutingMode $true
        if (-not (Test-SameList $ipv6Before @(Get-MetaV6Defaults $live.Index))) {throw 'Meta 的 IPv6 默认路由发生了变化。'}
        Assert-FakeIp $live.Index
        Assert-OfflineVpn
        Assert-SameProfile $binding
        if (-not $hadPolicy) {
            $requestedDns=$true
            Set-ToolDns $b.Id $true
        }
        if (-not (Test-PolicyEffective) -or -not (Test-SystemAnswers)) {throw '系统 DNS 未返回预期的虚拟地址。'}
        Assert-EndpointHealth
        Assert-SameProfile $binding
        if (-not (Test-RoutingMode (Get-TunStatus) $true)) {throw '安装期间路由已变化。'}
        if ((Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash -cne $digest) {throw '脚本在安装时被更改。'}
        Write-Host '安装及基础连接验证通过。现在登录 EasyConnect，再运行「双开检测」。' -ForegroundColor Green
    } catch {
        $reason=$_.Exception.Message
        Write-Host '安装未完成，尝试撤回本次变更。' -ForegroundColor Yellow
        $left=@()
        try {
            if ($requestedDns -and (Get-ToolRule $b.Id)) {Set-ToolDns $b.Id $false}
        } catch {$left+='DNS'}
        try { if ($changedFile) {Restore-File $b} } catch {$left+='订阅脚本'}
        try {
            if ($changedTun) {
                Assert-SameProfile $binding
                $current=Get-TunStatus
                if (-not $current.Tun.'route-address' -or (Test-SameList $current.Tun.'route-address' @(Get-NnuRoutes))) {
                    Set-CoreTunRoutes -Routes @()
                    $reset=Wait-RoutingMode $false
                    if (-not (Test-SameList $ipv6Before @(Get-MetaV6Defaults $reset.Index))) {throw 'IPv6 默认路由未恢复。'}
                } else {throw '检测到另一套运行配置。'}
            }
        } catch {$left+='虚拟路由'}
        if ($left.Count) {
            throw "安装失败（$reason）。请核对未能撤回的项目（$($left -join '、')）。已保留备份，请执行一键还原。"
        }
        if ($first) {Remove-Backup $b}
        throw "已撤回本次变更。$reason"
    }
}
function Show-NnuStatus {
    Write-Host '南师大 EasyConnect 与 Clash Verge Rev | 只读检测' -ForegroundColor Cyan
    $s=Get-TunStatus
    $routesOk=Test-RoutingMode $s $true
    $policyOk=Test-PolicyEffective
    $onDisk=$false
    $ecIndices=@(Get-NetAdapter | Where-Object { $_.Status -eq 'Up' -and $_.InterfaceDescription -like 'Sangfor SSL VPN*VNIC*' } | ForEach-Object {$_.ifIndex})
    try {
        $binding=Get-SelectedBinding
        $onDisk=((Get-FileHash -LiteralPath (Get-ScriptPath $binding.Script) -Algorithm SHA256).Hash -ceq $jsDigest)
    } catch {Write-Host '未能识别当前订阅的扩展脚本。' -ForegroundColor Yellow}
    Write-Host "校园 VPN  $($s.EcUp)    虚拟网卡  $($s.Ready)    扩展脚本  $onDisk"
    Write-Host "29 条专用路由及原默认路由  $routesOk    OpenAI DNS 策略  $policyOk"
    $viaMeta=$true
    $viaCampus=$true
    foreach ($name in '198.18.0.2','chatgpt.com','api.openai.com','www.nnu.edu.cn','lib.nnu.edu.cn') {
        $campus=$name -like '*.nnu.edu.cn'
        try {
            $ips=@([Net.Dns]::GetHostAddresses($name) | Where-Object AddressFamily -eq InterNetwork)
            if (-not $ips.Count) {throw 'No IPv4'}
            $labels=foreach ($ip in $ips) {
                $index=Get-RouteIndex $ip.IPAddressToString
                if ($campus -and $index -notin $ecIndices) { $viaCampus=$false }
                if (-not $campus -and ($index -ne $s.Index -or $ip.IPAddressToString -notlike '198.18.*')) { $viaMeta=$false }
                if ($index -eq $s.Index) {'Meta'} elseif ($index -in $ecIndices) {'EasyConnect'} else {'其他接口'}
            }
            Write-Host ("{0,-23}  {1}" -f $name,(($labels | Sort-Object -Unique) -join ', '))
        } catch {
            Write-Host "$name  未取得 IPv4 地址或路由。" -ForegroundColor Yellow
            if ($campus) {$viaCampus=$false} else {$viaMeta=$false}
        }
    }
    Write-Host '正在发送不带登录凭据的 HTTPS 请求。'
    $report=Get-EndpointHealth
    $proxy='未开启'
    if ($s.Port -gt 0) {$proxy=Test-ApiPath 'https://chatgpt.com/backend-api/codex/models' $s.Port}
    $uni=Test-ApiPath 'https://www.nnu.edu.cn/'
    Write-Host "Codex $($report.Codex)    OpenAI API $($report.Api)    本机代理 $proxy    南师大官网 $uni"
    Write-Host 'OpenAI 返回 401 表示未登录的请求已到达。此测试不检查账号和图书馆数据库权限。'
    $end=Get-TunStatus
    $ok=($routesOk -and $policyOk -and $onDisk -and $viaMeta -and $report.Ok -and (Test-RoutingMode $end $true))
    if (-not $ok) {
        if ($proxy -in '200','401') {Write-Host '本机代理可用，请核对当前订阅、虚拟网卡和 DNS 策略。' -ForegroundColor Yellow}
        throw 'OpenAI 连接或配置检查未全部通过。请先断开 EasyConnect，再按 README 排查。'
    }
    if (-not ($s.EcUp -and $end.EcUp)) { Write-Host '基础连接通过。未全程检测到 EasyConnect，登录后再测双开。' -ForegroundColor Yellow; return }
    if (-not $viaCampus -or $uni -notmatch '^[23]\d\d$') {
        throw 'OpenAI 连接通过，但学校域名选路或官网响应需要单独核对。'
    }
    Write-Host '双开检测通过。OpenAI 走 Clash，学校域名走 EasyConnect。' -ForegroundColor Green
}
