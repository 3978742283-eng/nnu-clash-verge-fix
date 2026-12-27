# Resolve a known, locally verified Clash script with the OS PAC interpreter.
function Initialize-CampusWinHttp {
    if ('NnuProxyResolver' -as [type]) {return}
    Add-Type -TypeDefinition @'
using System;
using System.ComponentModel;
using System.Runtime.InteropServices;
public static class NnuProxyResolver {
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct OPTIONS {
        public uint Flags;
        public uint DetectFlags;
        [MarshalAs(UnmanagedType.LPWStr)] public string ConfigUrl;
        public IntPtr Reserved;
        public uint ReservedFlag;
        [MarshalAs(UnmanagedType.Bool)] public bool AutoLogin;
    }
    [StructLayout(LayoutKind.Sequential)]
    private struct RESULT { public uint Type; public IntPtr Proxy; public IntPtr Bypass; }
    [DllImport("winhttp.dll", CharSet=CharSet.Unicode, SetLastError=true)]
    private static extern IntPtr WinHttpOpen(string agent,uint access,string proxy,string bypass,uint flags);
    [DllImport("winhttp.dll", CharSet=CharSet.Unicode, SetLastError=true)]
    private static extern bool WinHttpGetProxyForUrl(IntPtr session,string url,ref OPTIONS options,out RESULT result);
    [DllImport("winhttp.dll", SetLastError=true)]
    private static extern bool WinHttpCloseHandle(IntPtr h);
    [DllImport("kernel32.dll")]
    private static extern IntPtr GlobalFree(IntPtr block);
    public static string[] Resolve(string localPac, string[] urls) {
        Uri uri = new Uri(localPac);
        if(uri.Scheme!="http" || uri.Host!="127.0.0.1" || uri.AbsolutePath!="/commands/pac" || uri.UserInfo.Length!=0 || uri.Query.Length!=0)
            throw new ArgumentException("Only local Clash PAC permitted.");
        var s = WinHttpOpen("NNU-PAC-Check",1,null,null,0);
        if (s==IntPtr.Zero) throw new Win32Exception(Marshal.GetLastWin32Error());
        try {
            var opt = new OPTIONS {Flags=2, ConfigUrl=localPac, AutoLogin=false};
            string[] outp = new string[urls.Length];
            for (int i=0;i<urls.Length;++i) {
                RESULT res = new RESULT();
                try {
                    if(!WinHttpGetProxyForUrl(s,urls[i],ref opt,out res)) throw new Win32Exception(Marshal.GetLastWin32Error());
                    outp[i] = res.Type==1 ? "DIRECT" : res.Type==3 ? Marshal.PtrToStringUni(res.Proxy) : "Unknown";
                } finally {
                    if(res.Proxy!=IntPtr.Zero) GlobalFree(res.Proxy);
                    if(res.Bypass!=IntPtr.Zero) GlobalFree(res.Bypass);
                }
            }
            return outp;
        } finally {WinHttpCloseHandle(s);}
    }
}
'@
}
function Test-CampusDecisions {
    param($Live,[string[]]$Campus,[string[]]$Ordinary)
    Initialize-CampusWinHttp
    $all=@($Campus)+@($Ordinary)
    $urls=[string[]]@($all | ForEach-Object { 'https://'+$_+'/' })
    $dest=[NnuProxyResolver]::Resolve($Live.Url,$urls)
    $proxy='127.0.0.1:'+$Live.Port
    $bad=@()
    for ($i=0; $i -lt $all.Count; $i++) {
        $expect=if ($i -lt $Campus.Count) {'DIRECT'} else {$proxy}
        if ($dest[$i] -cne $expect) { $bad+=$all[$i] }
    }
    if ($bad.Count) {throw ('代理分流结果不符：'+($bad -join ', '))}
    Write-Host "Windows PAC 验证通过。$($Campus.Count) 个校园和本地地址交给系统，$($Ordinary.Count) 个普通网页交给 Clash。"
}
function Show-CampusLookup {
    param($Live)
    if (-not $Live.Original) {Initialize-CampusWinHttp}
    Write-Host '输入域名或网站地址，按回车查询。直接回车退出。仅本地计算，查询时不访问目标网站。'
    while ($true) {
        $value=Read-Host '网站'
        if ([string]::IsNullOrWhiteSpace($value)) {break}
        $value=$value.Trim()
        if ($value -notmatch '^[a-z]+://') {$value='https://'+$value}
        $uri=$null
        if (-not [Uri]::TryCreate($value,[UriKind]::Absolute,[ref]$uri) -or $uri.Scheme -notin 'http','https' -or $uri.UserInfo -or
            $uri.HostNameType -notin 'Dns','IPv4','IPv6' -or $value.Length -gt 4096) {
            Write-Host '请只输入不含凭证的域名或 HTTP、HTTPS 网址。' -ForegroundColor Yellow
            continue
        }
        $target=if ($uri.HostNameType -eq 'IPv6') {$uri.Host} else {$uri.IdnHost}
        $clean=$uri.Scheme+'://'+$target+'/'
        if ($Live.Original) {
            Write-Host "$target  校园例外已停用，按原有 Clash 和系统规则处理。"
            continue
        }
        $result=[NnuProxyResolver]::Resolve($Live.Url,[string[]]@($clean))[0]
        if ($result -ceq 'DIRECT') {
            Write-Host "$target  交给 Windows。校园 VPN 连接后由其路由表决定出口，局域网地址保留本地选路。"
        } elseif ($result -ceq ('127.0.0.1:'+$Live.Port)) {
            Write-Host "$target  交给 Clash。最终直连、代理或拦截取决于当前规则。"
        } else { throw '代理配置已变化，请重新运行检测。' }
    }
}
function Test-CampusExamples {
    param($Live,[int]$Port,[string]$Mode)
    if ($Port -ne $Live.Port -or $Mode -ne 'rule') {throw '请核对 Clash 的混合端口和「规则」模式。'}
    if ($Live.Original) {return}
    $campus=@('www.nnu.edu.cn','lib.nnu.edu.cn','opac.njnu.edu.cn','www.cnki.net','kns.cnki.net','www.jstor.org','www.webofscience.com','www.sciencedirect.com','new.wanfangdata.com.cn','qikan.cqvip.com','localhost','10.0.0.1')
    $web=@('www.google.com','www.youtube.com','www.baidu.com','docs.python.org','www.bbc.com','developer.mozilla.org','chatgpt.com','api.openai.com','notjstor.org','nnu.edu.cn.fake.test')
    Write-Host "已核对本机 PAC 服务和 $($Live.Count) 条校园例外。普通网站按 Clash 规则处理。"
    Test-CampusDecisions $Live $campus $web
}
function Show-DatabaseRoutes {
    param([int[]]$CampusIndices)
    if (-not $CampusIndices.Count) {return}
    foreach ($name in 'www.cnki.net','www.jstor.org','www.webofscience.com','www.sciencedirect.com') {
        try {
            $ips=@([Net.Dns]::GetHostAddresses($name) | Where-Object AddressFamily -eq InterNetwork)
            if (-not $ips.Count) {throw 'No IPv4'}
            $other=@($ips | Where-Object { (Get-RouteIndex $_.IPAddressToString) -notin $CampusIndices })
            if ($other.Count -gt 0) {throw 'Check route'}
            Write-Host ("{0,-26}  EasyConnect (IPv4)" -f $name)
        } catch {Write-Host "$name  未能确认全部 IPv4 地址走校园 VPN，请单独核对。" -ForegroundColor Yellow}
    }
    Write-Host '上述结果只代表当前 IPv4 选路。数据库访问和下载权限需在平台内核对。'
}
