# Windows x64, Clash.Verge_2.6.0_x64-setup.exe from the upstream v2.6.0 release.
# SHA256 11C0ACB973993910D49C85A6F8D3039372F4C88DDB64417005AFC056656E93C0
# No downloads or service-control commands. Only the vendor handles installation and UAC.
function Test-QuickServiceKey {
    return Test-Path -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Services\clash_verge_service' -ErrorAction Stop
}
function Get-QuickServiceState {
    try {
        $found=@(Get-CimInstance -ClassName Win32_Service -Filter "Name='clash_verge_service'" -ErrorAction Stop)
        if ($found.Count -eq 1 -and $found[0].Name -eq 'clash_verge_service' -and
            $found[0].State -eq 'Running' -and $found[0].StartMode -ne 'Disabled') {return 'Running'}
        if (-not $found.Count) {
            $other=@(Get-Service -ErrorAction Stop | Where-Object {
                $_.Name -eq 'clash_verge_service' -or $_.DisplayName -eq 'Clash Verge Service'
            })
            if (-not $other.Count -and -not (Test-QuickServiceKey)) {return 'Missing'}
        }
    } catch {throw '未能确认 Clash 服务状态，未尝试补装。请在 Clash Verge 设置中检查服务模式。'}
    throw 'Clash 服务已注册但未运行或不可用。请用 Clash Verge 自带的服务管理功能修复，不会重装已有服务。'
}
function Get-QuickServiceRoot {
    return Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'Clash Verge'
}
function Get-QuickServiceHashes {
    return [ordered]@{
        'clash-verge.exe'='51BE08ED605E6AA6844F514342D094FFEF0753B9E3E8A26DC5428758B7033B8B'
        'verge-mihomo.exe'='AB30F18DBE4DAA7923CE119287E6493C190A63EB18CA12ECBC00AB2549AE7A89'
        'verge-mihomo-alpha.exe'='B5E7A3377759692CB00E5649A5FF57C1E4D84E73EA701C8D5B6E7D452A069851'
        'resources\clash-verge-service-install.exe'='913F889640A12FC4C2E7649C8861A394BA7148BCA73FDE8CF51262B10CC2F62B'
        'resources\clash-verge-service-uninstall.exe'='C131C8A4B35A2FF3F7483E5E7BB4B606A686A1DA6DE0C243C50DFA9922D11DAF'
        'resources\clash-verge-service.exe'='25790F77727C800A5B1311CA9FCBE45BF1BB06157D6108A8F7FFAAB0416F5F6E'
    }
}
function Close-QuickServiceBundle($Bundle) {
    foreach ($stream in $Bundle.Streams) {$stream.Dispose()}
}
function Open-QuickServiceBundle($App) {
    $root=Get-QuickServiceRoot
    $resources=Join-Path $root 'resources'
    $streams=[Collections.Generic.List[IO.FileStream]]::new()
    $bundle=@{Streams=$streams;Directory=$resources;Installer=(Join-Path $resources 'clash-verge-service-install.exe')}
    try {
        $known=Get-QuickServiceHashes
        if ($App.Version -cne '2.6.0' -or $App.Path -ine (Join-Path $root 'clash-verge.exe') -or
            $App.Hash -cne $known['clash-verge.exe'] -or $env:PROCESSOR_ARCHITECTURE -ine 'AMD64') {throw 'version'}
        Assert-PlainPath ([IO.Path]::GetDirectoryName($root))
        Assert-PlainPath $root
        Assert-PlainPath $resources
        foreach ($relative in $known.Keys) {
            $path=Join-Path $root $relative
            Assert-PlainPath $path
            # Keep all six verified files open read-only through the vendor call.
            $stream=[IO.File]::Open($path,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read)
            $streams.Add($stream)
            if ((Get-FileHash -Algorithm SHA256 -InputStream $stream).Hash -cne $known[$relative]) {throw 'digest'}
        }
        $bundle.Arguments='--prepare-install --prompt "Clash Verge Service"'
        foreach ($core in 'verge-mihomo.exe','verge-mihomo-alpha.exe') {
            $bundle.Arguments+=' --core '+$core+' "'+(Join-Path $root $core)+'"'
        }
        return $bundle
    } catch {
        Close-QuickServiceBundle $bundle
        throw '缺少 Clash 服务。仅支持核验通过的官方 2.6.0 x64 默认安装目录及原配文件。请用 Clash Verge 自带的服务管理功能安装或修复，再运行 0。'
    }
}
function Test-QuickServiceRequired($App) {
    if ((Get-QuickServiceState) -ceq 'Running') {return $false}
    $bundle=Open-QuickServiceBundle $App
    Close-QuickServiceBundle $bundle
    return $true
}
function Install-QuickService($App) {
    if ((Get-QuickServiceState) -ceq 'Running') {return}
    Assert-OfflineVpn
    if (Get-QuickClient) {throw '请先退出 Clash，再检查服务状态。'}
    Assert-QuickProgram $App
    $bundle=Open-QuickServiceBundle $App
    try {
        if ((Get-QuickServiceState) -cne 'Missing') {return}
        Write-Host '缺少虚拟网卡服务，已核对官方 2.6.0 x64 的 6 个文件。请在 Windows 提示中确认 Clash 自带的服务安装器。' -ForegroundColor Yellow
        Write-Host '服务由 Clash 管理，供整台电脑使用。还原此工具或后续安装失败时不会卸载该服务。'
        $proc=Start-Process -FilePath $bundle.Installer -ArgumentList $bundle.Arguments -WorkingDirectory $bundle.Directory -WindowStyle Hidden -Wait -PassThru -ErrorAction Stop
        if ($proc.ExitCode -ne 0) {throw 'installer'}
    } catch {
        throw '官方服务安装未完成或授权被取消。请在 Clash Verge 内检查或修复服务后重试。'
    } finally {Close-QuickServiceBundle $bundle}
    for ($i=0;$i -lt 15;$i++) {
        try {if ((Get-QuickServiceState) -ceq 'Running') {return}} catch {}
        Start-Sleep -Seconds 1
    }
    throw '尚未确认 Clash 服务已经运行，请用 Clash Verge 自带的服务管理功能检查或修复。'
}
