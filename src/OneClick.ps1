# One transaction for the multi-profile extension, campus PAC and conditional switch.
# Run as the interactive desktop user. Only the existing DNS installer requests elevation.
function Assert-QuickDesktop {
    $session=[Diagnostics.Process]::GetCurrentProcess().SessionId
    $identity=[Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
    if ($identity.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        throw '请用当前桌面账号普通双击一键安装。DNS 步骤会单独申请权限。'
    }
    if ($session -eq 0 -or (Get-Process -Name explorer -ErrorAction SilentlyContinue | Where-Object {$_.SessionId -ne $session})) {
        throw '请在只有一位用户登录的 Windows 桌面运行。'
    }
}
function Get-QuickClient {
    $apps=@(Get-Process -Name 'clash-verge' -ErrorAction SilentlyContinue)
    if (-not $apps.Count) {return}
    if ($apps.Count -ne 1 -or $apps[0].SessionId -ne [Diagnostics.Process]::GetCurrentProcess().SessionId) {
        throw '需要唯一的当前桌面 Clash Verge 实例。'
    }
    return $apps[0]
}
function Get-QuickProgram {
    $proc=Get-QuickClient
    if ($proc) {
        if (-not $proc.Path) {throw '无法核对正在运行的 Clash。请先从托盘退出，再普通双击一键安装。'}
        $choices=@($proc.Path)
    } else {
        $choices=@(@((Join-Path $env:ProgramFiles 'Clash Verge\clash-verge.exe'),
            (Join-Path $env:LOCALAPPDATA 'Programs\Clash Verge\clash-verge.exe'),
            (Join-Path $env:LOCALAPPDATA 'Clash Verge\clash-verge.exe')) | Where-Object {[IO.File]::Exists($_)})
    }
    if ($choices.Count -ne 1) {throw '找不到唯一的 Clash Verge Rev 安装程序。请在桌面打开已安装的 Clash 后再双击一键安装。'}
    $path=$choices[0]
    if ($path -notmatch '^[a-z]:\\' -or [IO.Path]::GetFileName($path) -ine 'clash-verge.exe' -or
        [IO.DriveInfo]::new([IO.Path]::GetPathRoot($path)).DriveType -ne 'Fixed') {throw '仅支持本机安装版 Clash Verge Rev。'}
    Assert-PlainPath $path
    Assert-PlainPath ([IO.Path]::GetDirectoryName($path))
    $version=[Diagnostics.FileVersionInfo]::GetVersionInfo($path)
    if ($version.ProductName -ne 'Clash Verge' -or $version.CompanyName -ne 'Clash Verge Rev') {throw '无法核对 Clash Verge Rev 程序信息，未启动其他程序。'}
    return [pscustomobject]@{Path=$path;Hash=(Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash;Running=[bool]$proc;Version=$version.ProductVersion}
}
function Assert-QuickProgram($App) {
    Assert-PlainPath $App.Path
    if ((Get-FileHash -LiteralPath $App.Path -Algorithm SHA256).Hash -cne $App.Hash) {throw 'Clash 程序文件发生变化，请从原快捷方式启动并检查。'}
    $proc=Get-QuickClient
    if ($proc -and $proc.Path -ine $App.Path) {throw '运行的 Clash 路径已改变，未操作其他进程。'}
}
function Initialize-QuickRestart {
    $source=Join-Path $PSScriptRoot 'Restart.cs'
    Assert-PlainPath $source
    $code=[IO.File]::ReadAllText($source).Replace([string][char]13,'')
    if ((Get-CampusDigest $code) -cne '731D2693752D9ECAC7E6A0E4E6711AA6B5273912E8E7B743D8F27D2181D31F4A') {
        throw '重启组件校验失败，请完整解压原版 ZIP。'
    }
    if (-not ('NnuInstall.ClashRestart' -as [type])) {Add-Type -TypeDefinition $code}
}
function Suspend-QuickClient($Desktop) {
    $proc=Get-QuickClient
    if (-not $proc) {return}
    Assert-OfflineVpn
    Assert-QuickProgram $Desktop.App
    Write-Host '正在申请正常退出 Clash。网络会短暂重连，请勿手动切换订阅或登录校园 VPN。'
    $closed=$false
    try {
        $stamp=$proc.StartTime.ToUniversalTime().ToFileTimeUtc()
        $Desktop.Manager=[NnuInstall.ClashRestart]::new($proc.Id,$stamp,$Desktop.App.Path)
        if ($Desktop.Manager.Prepare()) {$closed=$Desktop.Manager.RequestExit()}
    } catch { $closed=$false }
    if ($closed) {try {[void]$proc.WaitForExit(5000)} catch {}}
    if (Get-QuickClient) {
        Write-Host 'Clash 未自动退出。请右键托盘图标选「退出」，本窗口会自动继续。请勿结束进程。' -ForegroundColor Yellow
        $until=(Get-Date).AddMinutes(3)
        while ((Get-Date) -lt $until -and (Get-QuickClient)) {Start-Sleep -Milliseconds 500}
    }
    if (Get-QuickClient) {throw '等待托盘退出超时。'}
    Assert-OfflineVpn
}
function Resume-QuickClient($Desktop) {
    try {
        Assert-QuickProgram $Desktop.App
        if ($null -ne $Desktop.Manager -and -not (Get-QuickClient)) {
            try {$Desktop.Manager.Resume()} catch {Write-Host 'Windows 未能重启，正在使用已核对的本机程序。'}
            Start-Sleep -Milliseconds 800
        }
        if (-not (Get-QuickClient)) {
            $exe=$Desktop.App.Path
            Start-Process -FilePath $exe -WorkingDirectory ([IO.Path]::GetDirectoryName($exe)) -WindowStyle Hidden
        }
    } finally {
        if ($null -ne $Desktop.Manager) {$Desktop.Manager.Dispose();$Desktop.Manager=$null}
    }
}
function Assert-QuickRunning([bool]$Installed) {
    Assert-LocalSession
    $live=Get-TunStatus
    if ($live.EcUp) {throw '校园 VPN 已连接，请断开后重试。'}
    if ((Invoke-LocalCore).mode -ine 'rule') {throw '请将 Clash 切换到规则模式。'}
    if (-not (Test-RoutingMode $live $Installed)) {throw 'Clash 路由与预期不符，请检查虚拟网卡、自动路由和用户自定义网段。'}
    Assert-FakeIp $live.Index
    return $live
}
function Assert-QuickRendered([bool]$HasBase) {
    $file=Join-Path $appDir 'clash-verge.yaml'
    if (-not [IO.File]::Exists($file)) {throw '请先启动 Clash，选中可用订阅，打开虚拟网卡和自动路由，再试一次。'}
    Assert-PlainPath $file
    Assert-RenderedPool
    $text=[IO.File]::ReadAllText($file)
    $mode=[regex]::Matches($text,'(?m)^mode:[ \t]*([^\r\n]*)')
    $tun=[regex]::Matches($text,'(?ms)^tun:[ \t]*\r?\n(.*?)(?=^[^\s-]|\z)')
    if ($mode.Count -ne 1 -or $mode[0].Groups[1].Value.Trim() -ine 'rule' -or $tun.Count -ne 1) {
        throw '请确认 Clash 已选「规则」模式并打开虚拟网卡。'
    }
    $body=$tun[0].Groups[1].Value
    foreach ($key in 'enable','auto-route') {
        $match=[regex]::Matches($body,'(?m)^  '+$key+':[ \t]*([^\r\n]*)')
        if ($match.Count -ne 1 -or $match[0].Groups[1].Value.Trim() -cne 'true') {throw '请先开启虚拟网卡与自动路由。'}
    }
    $sets=[regex]::Matches($body,'(?m)^  ((?:inet[46]-)?route-(?:exclude-)?address(?:-set)?):[ \t]*([^\r\n]*)')
    $seen=@{}
    foreach ($set in $sets) {
        $key=$set.Groups[1].Value
        if ($seen.ContainsKey($key)) {throw '虚拟路由设置重复，请先核对。'}
        $seen[$key]=$true
        if ($set.Groups[2].Value.Trim() -in '[]','null') {continue}
        if ($HasBase -and $key -ceq 'route-address' -and (Test-RenderedRoutes)) {continue}
        throw '已有其他自定义虚拟路由，已保留。'
    }
}
function Get-QuickPlan {
    Assert-OfflineVpn
    Assert-QuickDesktop
    $binding=Get-SelectedBinding -GlobalScope
    $path=Get-TargetPath $binding
    $base=Get-Backup
    $auto=Test-NnuAutoRecord
    $switched=Test-CampusSwitch $pacState
    $files=Get-SwitchFiles $pacState
    if ([IO.Directory]::Exists($stateDir)) {Assert-PlainPath $stateDir}
    if ([IO.Directory]::Exists($files.Root)) {Assert-PlainPath $files.Root}
    if ($base -and -not (Test-GlobalTarget $base)) {throw '已装单订阅版，未更改。若要换多订阅，请运行 3 还原后再运行 0。'}
    if (-not $base -and ($auto -or $switched)) {throw '有网页分流记录但缺少基础备份。请先核对或用原工具还原。'}
    Assert-PlainPath $jsFile
    $patch=[IO.File]::ReadAllBytes($jsFile)
    if ((Get-Sha256 $patch) -cne $jsDigest) {throw '全局扩展文件校验失败，请重新解压。'}
    $original=[IO.File]::ReadAllBytes($path)
    $currentHash=Get-Sha256 $original
    if (-not $base -and $currentHash -ceq $jsDigest) {throw '已存在同样的全局扩展，但缺少此版本的安装记录。请沿用原工具，未重复安装。'}
    Assert-QuickRendered ([bool]$base)
    $hasDns=$false
    if ($base) {
        $null=Get-ActiveBinding $base
        if (Get-ToolRule $base.Id 'Web') {throw '已启用旧版 33 域名策略。请先运行 5 撤回，再运行 0。'}
        $hasDns=[bool](Get-ToolRule $base.Id)
        if ($hasDns -and -not (Test-PolicyEffective)) {throw '原有 OpenAI DNS 策略未生效，请先运行 2 检查。'}
    } elseif (-not (Test-DefaultScript $original)) {
        throw '全局扩展已有内容或由其他版本管理。不会覆盖，请先用原工具核对。'
    }
    if (-not $hasDns) {Assert-PolicyFree}
    $file=Join-Path $appDir 'verge.yaml'
    Assert-PlainPath $file
    $text=[IO.File]::ReadAllText($file,[Text.UTF8Encoding]::new($false,$true))
    $cfg=Get-CampusSettings $text
    $fields=Get-SwitchFields $text
    if ($cfg.enable_tun_mode -cne 'true' -or -not $fields.GuardOff) {throw '请打开 Clash 虚拟网卡，关闭系统代理守卫。'}
    $body=New-CampusPac $campusList
    $digest=Get-CampusDigest $body
    if ($auto) {
        $previous=Get-CampusBackup $pacState
        $expected=if ($switched) {'false'} else {'true'}
        if (-not $cfg.marker -or $previous.Digest -cne $digest -or $cfg.body -cne $body -or
            $cfg.proxy_auto_config -cne 'true' -or $cfg.enable_system_proxy -cne $expected) {
            throw '现有校园 PAC、清单或代理开关已变。请保留自己的 Campus.txt 并核对原安装。'
        }
    } elseif (-not $cfg.stock -or $cfg.enable_system_proxy -cne 'false' -or $cfg.proxy_auto_config -cne 'false') {
        throw '请先关闭 Clash 系统代理并保留默认 PAC。不会覆盖其他代理或自定义 PAC。'
    }
    if ($switched) {
        $meta=Get-SwitchMeta $files
        if ($meta.Digest -cne $digest -or $fields.Path -cne (Get-SwitchHook $files.Start)) {throw '已安装的切换组件和启动脚本不匹配。'}
    } else {
        if ($fields.Line -cne 'startup_script: null') {throw 'Clash 启动脚本已被占用，保留原脚本。'}
        if ([IO.File]::Exists($files.State)) {throw '存在未识别的切换状态文件，请先核对。'}
        $null=Get-SwitchInputs $files $switchSource
    }
    if ($auto -and -not $switched -and (Get-QuickClient)) {
        $sys=Get-ItemProperty -LiteralPath 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings'
        if ($sys.AutoConfigURL) {$null=Get-CampusLive $appDir $campusList $pacState}
        else {Assert-CampusSystemProxy}
    } else {Assert-CampusSystemProxy}
    $key=@($binding.Profile,$currentHash,$base.Id,$auto,$switched,$hasDns,$digest) -join '|'
    return [pscustomobject]@{Binding=$binding;Base=$base;Dns=$hasDns;Auto=$auto;Switch=$switched;Key=$key
        Path=$path;Original=$original;Hash=$currentHash;Patch=$patch;Digest=$digest}
}
function Wait-QuickReady($Desktop) {
    $until=(Get-Date).AddSeconds(55)
    $problem='等待 Clash 生成配置'
    do {
        Assert-OfflineVpn
        try {
            if (-not (Get-QuickClient)) {throw '未找到 Clash Verge 进程。'}
            Assert-QuickProgram $Desktop.App
            if (-not (Test-RenderedRoutes)) {throw '全局扩展尚未生成 29 条专用路由。'}
            Assert-RenderedPool
            $now=Assert-QuickRunning $true
            $pac=Get-EffectiveCampusPac $appDir $campusList $pacState
            if (-not $pac.Original -or $pac.Port -ne $now.Port) {throw '未进入原规则模式。'}
            $agent=@(Get-Process -Name NnuCampusSwitch -ErrorAction SilentlyContinue)
            if ($agent.Count -ne 1 -or -not (Test-SwitchProgramPath $agent[0].Path (Get-SwitchFiles $pacState).Exe)) {throw '切换程序未从预期目录启动。'}
            return
        } catch {$problem=$_.Exception.Message}
        Start-Sleep -Milliseconds 1000
    } while ((Get-Date) -lt $until)
    throw "启动检查超时。$problem"
}
function Confirm-QuickInstall($Desktop,$Plan,$Progress) {
    $backup=$Progress.Backup
    Wait-QuickReady $Desktop
    Assert-SameProfile $Plan.Binding
    $null=Get-ActiveBinding $Backup
    Assert-EndpointHealth
    Assert-OfflineVpn
    if (-not $Plan.Dns) {
        Write-Host '正在添加 OpenAI 专用解析规则。Windows 会请求确认，该规则对本机所有用户生效。'
        $Progress.RequestedDns=$true
        try {Set-ToolDns $Backup.Id $true}
        catch {
            if ($_.Exception.NativeErrorCode -eq 1223 -or $_.Exception.InnerException.NativeErrorCode -eq 1223) {
                throw '已取消 Windows 授权。没有完成 DNS 安装。'
            }
            throw
        }
    }
    if (-not (Get-ToolRule $Backup.Id) -or -not (Test-PolicyEffective) -or -not (Test-SystemAnswers)) {
        throw '未通过 OpenAI 专用解析检查。'
    }
    Assert-EndpointHealth
    Assert-OfflineVpn
    Assert-SameProfile $Plan.Binding
    $final=Get-QuickPlan
    if (-not $final.Switch -or -not $final.Dns -or $final.Base.Id -cne $Backup.Id -or $final.Digest -cne $Plan.Digest) {
        throw '安装结束时设置发生变化。'
    }
}
function Write-QuickSettings($Plan,$Progress) {
    Assert-OfflineVpn
    Assert-SwitchStopped (Get-SwitchFiles $pacState)
    Assert-CampusSystemProxy
    if (-not $Plan.Base) {
        $Progress.Backup=Save-Backup $Plan.Binding $Plan.Original $jsDigest
        $Progress.AddedBase=$true
        Set-ProfileBytes $Plan.Path $Plan.Hash $Plan.Patch
    }
    Assert-SameProfile $Plan.Binding
    $null=Get-ActiveBinding $Progress.Backup
    if (-not $Plan.Auto) {
        Assert-OfflineVpn
        $Progress.AddedAuto=$true
        Set-CampusProxy $appDir $campusList $pacState 6>$null
    }
    if (-not $Plan.Switch) {
        $Progress.AddedSwitch=$true
        Set-CampusSwitch $appDir $campusList $pacState $switchSource 6>$null
    }
    $after=Get-QuickPlan
    if (-not $after.Switch -or $after.Base.Id -cne $Progress.Backup.Id -or $after.Digest -cne $Plan.Digest) {
        throw '写入期间配置发生变化。'
    }
}
function Undo-QuickChanges($Desktop,$Progress) {
    Assert-OfflineVpn
    $owner=$Progress.Backup
    if ($owner -and (Get-Backup).Id -cne $owner.Id) {throw '备份已变，无法确认归属。'}
    if ($Progress.RequestedDns -and (Get-ToolRule $owner.Id)) {
        Set-ToolDns $owner.Id $false
    }
    if (-not ($Progress.AddedBase -or $Progress.AddedAuto -or $Progress.AddedSwitch)) {return}
    if (Get-QuickClient) {
        if (-not $Desktop.Launched) {throw '安装期间另一个 Clash 实例被打开，未关闭它。'}
        Suspend-QuickClient $Desktop
    }
    Assert-OfflineVpn
    if ($Progress.AddedSwitch -and (Test-CampusSwitch $pacState)) {Uninstall-NnuSwitch}
    if ($Progress.AddedAuto -and (Test-NnuAutoRecord)) {Uninstall-NnuAuto}
    if ($Progress.AddedBase) {
        Restore-File $owner
        Remove-Backup $owner
    }
}
function Install-NnuOneClick {
    Write-Host '南师大 EasyConnect × Clash Verge Rev   一键安装' -ForegroundColor Cyan
    Write-Host '将启用多订阅修复、OpenAI 专用 DNS、校园 PAC 和随校园 VPN 切换。已有其他配置时不会强行覆盖。'
    Write-Host '安装期间请勿关闭窗口。请保持校园 VPN 断开，看到 [4/4] 后再登录。' -ForegroundColor Yellow
    Write-Host '[1/4] 正在检查校园 VPN、扩展、系统代理与本机备份。'
    $plan=Get-QuickPlan
    $app=Get-QuickProgram
    $desktop=@{App=$app;Manager=$null;Launched=$false}
    $progress=@{Backup=$plan.Base;AddedBase=$false;AddedAuto=$false;AddedSwitch=$false;RequestedDns=$false}
    $needRestart=-not $plan.Switch
    if ($app.Running) {
        $null=Assert-QuickRunning ([bool]$plan.Base)
        Assert-EndpointHealth
        if ($plan.Switch) {
            try {
                $pac=Get-EffectiveCampusPac $appDir $campusList $pacState
                if (-not $pac.Original -or -not (Test-RenderedRoutes)) {$needRestart=$true}
            } catch {$needRestart=$true}
        }
    }
    if ($needRestart -or -not $app.Running) {Initialize-QuickRestart}
    try {
        if ($needRestart) {
            if ($app.Running) {Suspend-QuickClient $desktop}
            if (Get-QuickClient) {throw 'Clash 已重新打开，未开始写入。'}
            $again=Get-QuickPlan
            if ($again.Key -cne $plan.Key) {throw '退出时配置或订阅已变，保留新设置。'}
            Write-Host '[2/4] 正在备份并应用扩展、校园分流和切换程序。'
            Write-QuickSettings $again $progress
        } else {
            Write-Host '[2/4] 自动切换已安装，保留现有扩展和启动脚本。'
        }
        Write-Host '[3/4] 正在核对 Clash 重载的路由、启动脚本、代理状态和网络。'
        if ($needRestart -or -not $app.Running) {
            $desktop.Launched=$true
            Resume-QuickClient $desktop
        }
        Confirm-QuickInstall $desktop $plan $progress
        Write-Host '[4/4] 安装和检查通过。未连接校园 VPN 时使用原 Clash 规则。' -ForegroundColor Green
        Write-Host '现在可登录 EasyConnect，无需再点火焰图标。保留规则模式和虚拟网卡，系统代理总开关与守卫保持关闭。'
        Write-Host '复查请双击 2。需要完整撤回时请断开校园 VPN，从托盘退出 Clash，再双击 3。'
    } catch {
        $cause=$_.Exception.Message
        if ($progress.AddedBase -or $progress.AddedAuto -or $progress.AddedSwitch -or $progress.RequestedDns) {
            Write-Host '未完成，正在撤回本次新增的设置。请保持窗口打开。' -ForegroundColor Yellow
            try {Undo-QuickChanges $desktop $progress}
            catch {throw "安装未完成（$cause）。撤回未完成（$($_.Exception.Message)）。请保留备份，断开校园 VPN，退出 Clash 后运行 3 或核对原配置。"}
            throw "已撤回本次新增设置。$cause"
        }
        throw
    } finally {
        try {
            if ($app.Running -and -not (Get-QuickClient)) {Resume-QuickClient $desktop}
        } finally {
            if ($null -ne $desktop.Manager) {$desktop.Manager.Dispose();$desktop.Manager=$null}
        }
    }
}
