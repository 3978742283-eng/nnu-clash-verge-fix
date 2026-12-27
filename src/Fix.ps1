# All file and TUN operations run as the desktop user. Only the fixed DNS helper elevates.
function Set-ToolDns([string]$Id,[bool]$Enable,[ValidateSet('OpenAI','Web')][string]$Group='OpenAI') {
    if ($Id -cnotmatch '^[a-f0-9]{32}$') {throw '安装编号校验失败。'}
    if ([bool](Get-ToolRule $Id $Group) -eq $Enable) {return}
    if ((Get-FileHash -LiteralPath $dnsFile -Algorithm SHA256).Hash -cne $dnsDigest) {throw 'DNS 脚本校验失败，请重新解压原版文件。'}
    $action=if ($Enable) {'Install'} else {'Remove'}
    $exe=Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $arguments='-NoLogo -NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -File "'+$dnsFile+'" -DnsAction '+$action+' -OwnerId '+$Id
    $arguments+=' -DnsGroup '+$Group
    $label=if ($Group -eq 'Web') {'Google 等网站'} else {'OpenAI'}
    Write-Host "请在 Windows 提示中确认 $label 专用 DNS 规则的变更。"
    $proc=Start-Process -FilePath $exe -WorkingDirectory "$env:SystemRoot\System32" -ArgumentList $arguments -Verb RunAs -WindowStyle Hidden -PassThru -Wait
    if ($proc.ExitCode -ne 0 -or [bool](Get-ToolRule $Id $Group) -ne $Enable) {
        throw "DNS 策略操作未完成，返回码 $($proc.ExitCode)。"
    }
}
function Assert-SameProfile($Binding) {
    $now=Get-SelectedBinding -GlobalScope:(Test-GlobalTarget $Binding)
    if ($now.Profile -cne $Binding.Profile -or $now.Script -cne $Binding.Script) {
        throw '订阅或扩展已变化。请保持当前订阅稳定。单订阅用户请切回原订阅，或先还原再安装多订阅版。'
    }
}
function Restore-File($Backup) {
    $path=Get-TargetPath $Backup
    $hash=(Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash
    if ($hash -ceq $Backup.OriginalHash) {return}
    if ($hash -cne $Backup.PatchHash -or $hash -cne $jsDigest) {throw '扩展已被用户编辑或与工具不匹配，保留当前版本和备份。请手动核对。'}
    Set-ProfileBytes $path $Backup.PatchHash ([Convert]::FromBase64String($Backup.Original))
}
function Reset-ManagedTun($Backup) {
    # A stopped core will pick up the restored file on its next start.
    if (-not (Get-Process -Name 'verge-mihomo' -ErrorAction SilentlyContinue)) {return}
    if (-not (Test-GlobalTarget $Backup)) {
        $selected=Get-SelectedBinding
        if ($selected.Profile -cne $Backup.Profile -or $selected.Script -cne $Backup.Script) {return}
    }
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
function Remove-OrphanDns([string]$Group='OpenAI') {
    $label=Get-RuleLabel $Group
    $rules=@(Get-DnsClientNrptRule | Where-Object {$_.DisplayName -ceq $label})
    if (-not $rules.Count) {return $false}
    if ($rules.Count -ne 1 -or $rules[0].Comment -cnotmatch '^nnu-clash-verge-fix/([a-f0-9]{32})$') {
        throw '发现同名策略，无法核实来源，未删除。'
    }
    $owner=$Matches[1]
    if (-not (Get-ToolRule $owner $Group)) {throw '无法核实 DNS 策略。'}
    Assert-OfflineVpn
    Write-Host "找不到本账号的有效备份，但检测到全机规则 $label。只删除该规则会影响其他登录用户。" -ForegroundColor Yellow
    if ((Read-Host '要单独撤回这条 DNS 规则，请输入 DNS。其他输入取消') -cne 'DNS') {throw '已取消。'}
    Set-ToolDns $owner $false $Group
    Write-Host '仅撤回了匹配的 DNS 规则。请到原账号核对订阅脚本。' -ForegroundColor Yellow
    return $true
}
function Uninstall-NnuFix {
    $invalid=$false
    try {$b=Get-Backup} catch {$invalid=$true; $b=$null}
    if (-not $b) {
        $null=Get-PreferenceRecord $null
        if (Test-NnuAutoRecord) {throw '基础安装记录缺失或不完整。请先断开校园 VPN、退出 Clash，运行 7 单独恢复 PAC。'}
        $removedWeb=Remove-OrphanDns 'Web'
        if ((Remove-OrphanDns) -or $removedWeb) {return}
        if ($invalid) {throw '备份异常。已保留文件，请到原账号核对订阅扩展。'}
        Write-Host '没有本工具的安装记录，未更改任何设置。'
        return
    }
    Assert-OfflineVpn
    $preferences=Get-PreferenceRecord $b
    if ($preferences.Text) {Assert-PreferenceStopped}
    # Verify both DNS owners before changing PAC, then remove web DNS before the base rule.
    $null=Get-ToolRule $b.Id
    $hasWeb=[bool](Get-ToolRule $b.Id 'Web')
    if (Test-NnuAutoRecord) {Uninstall-NnuAuto}
    if ($hasWeb) {Set-ToolDns $b.Id $false 'Web'}
    Set-ToolDns $b.Id $false
    Write-Host '已确认本工具的 OpenAI DNS 规则不再存在。'
    Restore-File $b
    try {Reset-ManagedTun $b} catch {
        throw '订阅文件已还原。请退出 Clash Verge 再运行一次还原，以清理安装记录。'
    }
    Restore-QuickPreferences $b
    Remove-Backup $b
    Write-Host '还原完成。可按原来的方式启动 Clash Verge。' -ForegroundColor Green
}
function Install-NnuFix([switch]$GlobalScope) {
    Assert-OfflineVpn
    Assert-LocalSession
    Write-Host '正在检查当前订阅、Meta 网卡、Fake-IP 和已有策略。'
    $b=Get-Backup
    if ($b -and (Test-GlobalTarget $b) -ne [bool]$GlobalScope) {
        throw '已安装另一种模式，未叠加安装。请先运行「3-一键还原」，再选单订阅或多订阅。'
    }
    if ($GlobalScope) {Write-Host '多订阅模式会写入全局扩展 Script.js，只在符合条件的配置上添加路由。'}
    $binding=Get-SelectedBinding -GlobalScope:$GlobalScope
    if ($b -and -not $GlobalScope) {Assert-SameProfile $b}
    $path=Get-TargetPath $binding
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
        Write-Host '安装及基础连接验证通过。请在 Clash 的订阅页点击火焰图标「重新激活订阅」，再登录 EasyConnect 并运行「双开检测」。' -ForegroundColor Green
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
function Get-ActiveBinding($Backup) {
    $binding=Get-SelectedBinding -GlobalScope:(Test-GlobalTarget $Backup)
    if (-not (Test-GlobalTarget $Backup) -and
        ($binding.Profile -cne $Backup.Profile -or $binding.Script -cne $Backup.Script)) {
        throw '当前订阅与单订阅安装记录不符。请切回原订阅，或断开校园 VPN，先运行 3 还原再运行 1B。'
    }
    if ($Backup.PatchHash -cne $jsDigest -or
        (Get-FileHash -LiteralPath (Get-TargetPath $binding) -Algorithm SHA256).Hash -cne $jsDigest) {
        throw '扩展脚本已变化，请保留备份并核对原安装文件。'
    }
    return $binding
}
function Test-NnuAutoRecord {
    $saved=$pacState -and [IO.File]::Exists($pacState)
    if (-not $saved -and (Test-CampusSwitch $pacState)) {throw '自动切换仍有记录但校园 PAC 备份缺失。请先核对本机备份。'}
    return $saved
}
function Install-NnuSwitch {
    Assert-OfflineVpn
    if (-not (Test-NnuAutoRecord)) {throw '请先运行 6 安装校园网页分流，再运行 9。'}
    $b=Get-Backup
    if (-not $b) {throw '请先检查基础修复。'}
    Assert-PlainPath $stateDir
    if (Get-Process -Name 'clash-verge' -ErrorAction SilentlyContinue) {throw '请从系统托盘退出 Clash Verge 后再运行 9。'}
    $binding=Get-ActiveBinding $b
    if (Get-ToolRule $b.Id 'Web') {throw '请先检查旧版网页 DNS 策略。'}
    if (-not (Get-ToolRule $b.Id)) {throw '基础 DNS 策略缺失，请核对安装状态。'}
    Assert-RenderedPool
    Assert-SameProfile $binding
    Set-CampusSwitch $appDir $campusList $pacState $switchSource
}
function Uninstall-NnuSwitch {
    Assert-OfflineVpn
    if (-not (Test-CampusSwitch $pacState)) {Write-Host '本账号没有自动切换记录。未改动任何设置。';return}
    Assert-PlainPath $stateDir
    Set-CampusSwitch $appDir $campusList $pacState $switchSource -Restore
}
function Install-NnuAuto {
    Assert-OfflineVpn
    if (Test-CampusSwitch $pacState) {throw '请先运行 10 撤回自动切换，再运行 6 更新清单，最后重新运行 9。'}
    $b=Get-Backup
    if (-not $b) {throw '请先安装基础修复，确认能正常使用后再启用规则自动分流。'}
    if (Get-Process -Name 'clash-verge' -ErrorAction SilentlyContinue) {throw '请断开校园 VPN，从系统托盘退出 Clash Verge 后再运行 6。'}
    $binding=Get-ActiveBinding $b
    if (Get-ToolRule $b.Id 'Web') {throw '请先运行 5，撤回旧版网页 DNS 策略后再运行 6。'}
    if (-not (Get-ToolRule $b.Id)) {throw '基础 DNS 策略缺失，请核对安装状态。'}
    Assert-RenderedPool
    Assert-CampusSystemProxy
    Assert-SameProfile $binding
    Set-CampusProxy $appDir $campusList $pacState
    Write-Host '请重开 Clash，保持规则模式和虚拟网卡开启。先运行 2 检查，再登录校园 VPN 复测。'
}
function Uninstall-NnuAuto {
    Assert-OfflineVpn
    if (-not (Test-NnuAutoRecord)) {Write-Host '本账号没有本工具的 PAC 备份，未改动任何设置。';return}
    Assert-PlainPath $stateDir
    $prior=Get-CampusBackup $pacState
    $bytes=(Get-FileHash -LiteralPath $pacState -Algorithm SHA256).Hash
    if (Test-CampusSwitch $pacState) {Uninstall-NnuSwitch}
    Set-CampusProxy $appDir $campusList $pacState -Restore
    $c=Get-CampusSettings ([IO.File]::ReadAllText((Join-Path $appDir 'verge.yaml')))
    if (-not $c.stock -or $c.enable_system_proxy -cne 'false' -or $c.proxy_auto_config -cne 'false' -or
        -not $prior -or (Get-FileHash -LiteralPath $pacState -Algorithm SHA256).Hash -cne $bytes) {
        throw '未确认 PAC 和开关已恢复，保留备份。'
    }
    Assert-PlainPath $pacState
    [IO.File]::Delete($pacState)
    Write-Host '本账号的自动分流已撤回。下次启动 Clash 时生效。'
}
function Show-NnuLookup {
    if (-not (Test-NnuAutoRecord)) {throw '本账号未使用本工具的自动分流。请参阅 README 的第 6 项。'}
    $pac=Get-EffectiveCampusPac $appDir $campusList $pacState
    $cfg=Invoke-LocalCore
    if ($cfg.mode -ne 'rule' -or [int]$cfg.'mixed-port' -ne $pac.Port) {throw '请确认 Clash 已启用规则模式并核对混合端口。'}
    Show-CampusLookup $pac
}
function Test-NnuAutoHealth($Live,[int[]]$Indices) {
    $pac=Get-EffectiveCampusPac $appDir $campusList $pacState
    Test-CampusExamples $pac $Live.Port (Invoke-LocalCore).mode
    $probePort=if ($pac.Original) {0} else {$pac.Port}
    $ok=$true
    foreach ($name in 'www.google.com','docs.python.org','www.baidu.com') {
        $code=Test-ApiPath ('https://'+$name+'/') $probePort
        if ($code -like 'curl-*') {$code=Test-ApiPath ('https://'+$name+'/') $probePort}
        Write-Host "经 Clash 测试 $name  $code"
        if ($code -notmatch '^[23]\d\d$') {$ok=$false}
    }
    if ($Live.EcUp) {Show-DatabaseRoutes $Indices}
    return $ok
}
function Install-NnuWeb {
    if (Test-NnuAutoRecord) {throw '已存在自动分流备份。先按 README 运行 7，再启用旧版网页 DNS 策略。'}
    $b=Get-Backup
    if (-not $b) {throw '请先运行单订阅或多订阅安装，再按需启用网页分流。'}
    Assert-LocalSession
    $binding=Get-ActiveBinding $b
    Assert-RenderedPool
    if (-not (Test-RoutingMode (Get-TunStatus) $true) -or -not (Get-ToolRule $b.Id) -or -not (Test-PolicyEffective)) {
        throw '基础修复未就绪。请先核对虚拟网卡、专用路由和 OpenAI DNS 规则。'
    }
    Write-Host '可选网页分流会为下列域名及其子域添加一条全机 DNS 规则，影响所有使用系统 DNS 的应用。'
    Write-Host ($webDomains -join ', ')
    $already=[bool](Get-ToolRule $b.Id 'Web')
    if (-not $already) {Assert-PolicyFree 'Web'}
    Assert-LocalResolver 'Web'
    Assert-SameProfile $binding
    try {
        if (-not $already) {Set-ToolDns $b.Id $true 'Web'}
        if (-not (Test-PolicyEffective 'Web') -or -not (Test-SystemAnswers 'Web')) {throw '网页规则未生效。'}
        Assert-SameProfile $binding
        if (-not (Test-RoutingMode (Get-TunStatus) $true)) {throw '启用期间路由发生变化。'}
        Write-Host '网页解析规则已生效。可刷新 Google 页面并执行双开检测。仅撤回网页规则请运行 5。' -ForegroundColor Green
    } catch {
        $reason=$_.Exception.Message
        try {
            if (-not $already -and (Get-ToolRule $b.Id 'Web')) {Set-ToolDns $b.Id $false 'Web'}
        } catch {throw '无法确认网页规则是否已撤回。请保留备份并运行 5。基础修复未改动。'}
        throw "网页分流未通过（$reason）。基础修复未改动。"
    }
}
function Uninstall-NnuWeb {
    $b=Get-Backup
    if (-not $b) {
        if (-not (Remove-OrphanDns 'Web')) {Write-Host '没有本工具的网页规则。'}
        return
    }
    Set-ToolDns $b.Id $false 'Web'
    Write-Host '已确认网页规则不存在。保留原来的 OpenAI 规则和 TUN 配置。' -ForegroundColor Green
}
function Test-WebHealth([int]$Index) {
    $ok=(Test-PolicyEffective 'Web') -and (Test-SystemAnswers 'Web')
    foreach ($hostName in 'www.google.com','www.youtube.com') {
        try {
            $ips=@([Net.Dns]::GetHostAddresses($hostName) | Where-Object AddressFamily -eq InterNetwork)
            $viaMeta=($ips.Count -gt 0)
            foreach ($ip in $ips) {
                if ($ip.IPAddressToString -notlike '198.18.*' -or (Get-RouteIndex $ip.IPAddressToString) -ne $Index) {$viaMeta=$false}
            }
            $code=Test-ApiPath ('https://'+$hostName+'/')
            if ($code -like 'curl-*') {$code=Test-ApiPath ('https://'+$hostName+'/')}
            Write-Host "$hostName  走 Meta $viaMeta    HTTPS $code"
            if (-not $viaMeta -or $code -notmatch '^[23]\d\d$') {$ok=$false}
        } catch {Write-Host "$hostName  检测未完成。" -ForegroundColor Yellow; $ok=$false}
    }
    return $ok
}
function Show-NnuStatus {
    Write-Host '南师大 EasyConnect 与 Clash Verge Rev | 只读检测' -ForegroundColor Cyan
    $s=Get-TunStatus
    $routesOk=Test-RoutingMode $s $true
    $policyOk=Test-PolicyEffective
    $onDisk=$false
    $rendered=$false
    $poolOk=$false
    $webEnabled=$false
    $scope='没有本工具的安装记录'
    $ecIndices=@(Get-NetAdapter | Where-Object { $_.Status -eq 'Up' -and $_.InterfaceDescription -like 'Sangfor SSL VPN*VNIC*' } | ForEach-Object {$_.ifIndex})
    try {
        Assert-RenderedPool
        $poolOk=$true
        $rendered=Test-RenderedRoutes
        $b=Get-Backup
        if ($b) {
            $scope=if (Test-GlobalTarget $b) {'多订阅'} else {'单订阅'}
            $policyOk=$policyOk -and [bool](Get-ToolRule $b.Id)
            $webEnabled=[bool](Get-ToolRule $b.Id 'Web')
            $binding=Get-ActiveBinding $b
            $onDisk=$true
        } else {
            # Recognize an equivalent, unmanaged fix in read-only mode. Never adopt it.
            foreach ($multi in $false,$true) {
                try {
                    $binding=Get-SelectedBinding -GlobalScope:$multi
                    if ((Get-FileHash -LiteralPath (Get-TargetPath $binding) -Algorithm SHA256).Hash -ceq $jsDigest) {
                        $onDisk=$true
                        $scope=if ($multi) {'已识别其他安装的全局扩展'} else {'已识别其他安装的订阅扩展'}
                        break
                    }
                } catch {continue}
            }
        }
    } catch {Write-Host $_.Exception.Message -ForegroundColor Yellow}
    Write-Host "安装范围  $scope    兼容地址池  $poolOk    已生成专用路由配置  $rendered"
    $autoEnabled=Test-NnuAutoRecord
    Write-Host "本工具的可选网页 DNS  $webEnabled    规则自动分流备份  $autoEnabled"
    if ($onDisk -and $routesOk -and -not $rendered) {
        Write-Host '当前路由已就绪。断开校园 VPN 后，请在订阅页点击火焰图标「重新激活订阅」，检查重新生成的路由。' -ForegroundColor Yellow
    }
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
    $webOK=$true
    if ($webEnabled) {$webOK=Test-WebHealth $s.Index}
    if ($autoEnabled) {
        if ($webEnabled) {throw '检测到两种网页方案。请先核对备份和网页策略。'}
        $webOK=Test-NnuAutoHealth $s $ecIndices
    }
    $end=Get-TunStatus
    $ok=($routesOk -and $policyOk -and $onDisk -and $poolOk -and $viaMeta -and $report.Ok -and (Test-RoutingMode $end $true))
    if (-not $ok) {
        if ($proxy -in '200','401') {Write-Host '本机代理可用，请核对当前订阅、虚拟网卡和 DNS 策略。' -ForegroundColor Yellow}
        throw 'OpenAI 连接或配置检查未全部通过。请先断开 EasyConnect，再按 README 排查。'
    }
    if (-not $webOK) {throw 'OpenAI 连接通过。请核对网页选路、响应码及节点状态。'}
    if (-not ($s.EcUp -and $end.EcUp)) { Write-Host '基础连接通过。未全程检测到 EasyConnect，登录后再测双开。' -ForegroundColor Yellow; return }
    if (-not $viaCampus -or $uni -notmatch '^[23]\d\d$') {
        throw 'OpenAI 连接通过，但学校域名选路或官网响应需要单独核对。'
    }
    Write-Host '双开检测通过。OpenAI 走 Clash，学校域名走 EasyConnect。' -ForegroundColor Green
}
