# Windows PowerShell 5.1. Changes only the three Clash Verge fields that control PAC.
function Get-CampusDigest([string]$Value) {
    $hash=[Security.Cryptography.SHA256]::Create()
    try { return [BitConverter]::ToString($hash.ComputeHash([Text.Encoding]::UTF8.GetBytes($Value))).Replace('-','') }
    finally { $hash.Dispose() }
}
function Assert-CampusPath([string]$Path) {
    if ((Get-Item -LiteralPath $Path -Force -ErrorAction Stop).Attributes -band [IO.FileAttributes]::ReparsePoint) {
        throw '目录或文件指向链接，已停止。'
    }
}
function Get-CampusNames([string]$ListPath) {
    Assert-CampusPath $ListPath
    if ((Get-Item -LiteralPath $ListPath).Length -gt 131072) {throw '例外文件过大。'}
    $seen=@{}
    $lineNo=0
    foreach ($line in [IO.File]::ReadAllLines($ListPath)) {
        $lineNo++
        $name=($line -replace '#.*$','').Trim().TrimEnd('.').ToLowerInvariant()
        if (-not $name) {continue}
        if ($name -match '^[0-9.]+$') {
            $valid=$name -match '^(?:[0-9]{1,3}\.){3}[0-9]{1,3}$'
            if ($valid) {
                foreach ($part in $name.Split('.')) {
                    if ([int]$part -gt 255 -or $part -match '^0[0-9]') {$valid=$false}
                }
            }
        } else {
            $valid=$name.Length -le 253 -and $name -cmatch '^(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}$' -and
                $name -notmatch '^(edu|com|net|org|gov|co|ac|mil|int)\.[a-z]{2,3}$' -and
                $name -notin 'github.io','appspot.com','cloudfront.net','azurewebsites.net','pages.dev','workers.dev'
        }
        if (-not $valid) {throw "Campus.txt 第 $lineNo 行需要单个主机名、域名或 IPv4 地址。"}
        if (-not $seen.ContainsKey($name)) {$seen[$name]=$true; $name}
    }
    if (-not $seen.ContainsKey('nnu.edu.cn') -or -not $seen.ContainsKey('njnu.edu.cn')) {throw '缺少学校主域名。'}
    if ($seen.Count -gt 1200) {throw '例外清单过大。'}
}
function New-CampusPac([string]$ListPath) {
    [string[]]$names=@(Get-CampusNames $ListPath)
    [Array]::Sort($names,[StringComparer]::Ordinal)
    $quoted=@($names | ForEach-Object { '  ".'+$_+'": 1' })
    $code=@'
// NNU-Clash PAC v1. Decisions are local and never perform a DNS lookup.
var nnuCampus = {
__NAMES__
};
function FindProxyForURL(url, host) {
  var h = String(host || "").toLowerCase().replace(/\.+$/, "");
  var clash = "PROXY 127.0.0.1:%mixed-port%";
  if (h.charAt(0) === "[" && h.charAt(h.length-1) === "]") {
    h = h.slice(1, -1);
  }
  if (!h || h === "::" || h === "::1" || /^(?:fc[0-9a-f]{2}|fd[0-9a-f]{2}|fe[89ab][0-9a-f]):/.test(h)) return "DIRECT";
  if (h.indexOf("::ffff:") === 0 && h.indexOf(".") !== -1) h = h.slice(7);
  if (h.indexOf(":") !== -1) return clash;
  if (h.indexOf(".") < 0 || /(?:^|\.)(?:localhost|local|lan|home\.arpa)$/.test(h)) return "DIRECT";
  if (/^\d{1,3}(?:\.\d{1,3}){3}$/.test(h)) {
    if (/^(?:0\.|127\.|10\.|169\.254\.|192\.168\.|172\.(?:1[6-9]|2\d|3[01])\.|100\.(?:6[4-9]|[7-9]\d|1[01]\d|12[0-7])\.)/.test(h)) return "DIRECT";
    return nnuCampus["." + h] === 1 ? "DIRECT" : clash;
  }
  var rest = h;
  while (rest.indexOf(".") !== -1) {
    if (nnuCampus["." + rest] === 1) return "DIRECT";
    rest = rest.slice(rest.indexOf(".") + 1);
  }
  return clash;
}
'@
    return $code.Replace('__NAMES__',($quoted -join (','+[char]10))).Replace([string][char]13,'').TrimEnd()
}
function Get-CampusSettings([string]$Text) {
    $state=@{}
    foreach ($key in 'enable_system_proxy','proxy_auto_config','proxy_host','enable_tun_mode') {
        $m=[regex]::Matches($Text,'(?m)^'+$key+':[ \t]*([^\r\n]*)')
        if ($m.Count -ne 1) {throw "无法唯一识别 Clash 参数 $key。"}
        $state[$key]=$m[0].Groups[1].Value.Trim()
    }
    if ($state['enable_system_proxy'] -cnotin 'true','false' -or $state['proxy_auto_config'] -cnotin 'true','false') {
        throw '系统代理参数格式不匹配。'
    }
    if ($state.proxy_host -cne '127.0.0.1') {throw '仅处理回环地址上的 Clash 代理。'}
    $m=[regex]::Matches($Text,'(?ms)^pac_file_content:.*?(?=^[A-Za-z_][a-zA-Z0-9_-]*:|\z)')
    if ($m.Count -ne 1) {throw '无法唯一识别 PAC 设置。'}
    $block=$m[0].Value.TrimEnd([char]13,[char]10)
    $lines=$block -split '\r?\n'
    if ($lines[0] -notmatch '^pac_file_content:\s*\|[+-]?\s*$' -or $lines.Count -lt 2) {throw 'PAC 格式不受支持。已保留现有设置。'}
    $body=foreach ($line in ($lines | Select-Object -Skip 1)) {
        if (-not $line) {'';continue}
        if (-not $line.StartsWith('  ')) {throw 'PAC 缩进不受支持。'}
        $line.Substring(2)
    }
    $state.block=$block
    $state.body=($body -join [char]10).TrimEnd()
    $state.marker=$state.body.StartsWith('// NNU-Clash PAC v1.')
    $state.stock=Test-CampusStock $block
    return [pscustomobject]$state
}
function Edit-CampusSettings([string]$Text,[string]$Block,[string]$System,[string]$Auto) {
    $before=Get-CampusSettings $Text
    $normalized=$Block.Replace([string][char]13,'')
    if ($Text.Contains(([string][char]13+[char]10))) {$normalized=$normalized.Replace(([string][char]10),([string][char]13+[char]10))}
    $out=$Text.Replace($before.block,$normalized)
    $out=[regex]::Replace($out,'(?m)^enable_system_proxy:[ \t]*(?:true|false)[ \t]*(?=\r?$)',('enable_system_proxy: '+$System))
    $out=[regex]::Replace($out,'(?m)^proxy_auto_config:[ \t]*(?:true|false)[ \t]*(?=\r?$)',('proxy_auto_config: '+$Auto))
    $read=Get-CampusSettings $out
    if ($read.enable_system_proxy -cne $System -or $read.proxy_auto_config -cne $Auto -or $read.block -cne $normalized) {throw '生成的代理设置未通过校验。'}
    return $out
}
function ConvertTo-CampusBlock([string]$Body) {
    return 'pac_file_content: |'+[char]10+'  '+$Body.Replace(([string][char]10),([string][char]10+'  '))
}
function Set-CampusFile([string]$Path,[string]$Before,[string]$After) {
    $dir=[IO.Path]::GetDirectoryName($Path)
    Assert-CampusPath $dir
    $tmp=Join-Path $dir ('nnu-'+[guid]::NewGuid().ToString('N')+'.tmp')
    $old=$tmp+'.bak'
    try {
        $bom=$false
        if ([IO.File]::Exists($Path)) {
            Assert-CampusPath $Path
            $bytes=[IO.File]::ReadAllBytes($Path)
            $bom=($bytes.Length -ge 3 -and $bytes[0] -eq 239 -and $bytes[1] -eq 187 -and $bytes[2] -eq 191)
            if ($bytes.Length -ge 2 -and $bytes[0] -in 254,255) {throw '仅支持 UTF-8 配置。'}
        }
        [IO.File]::WriteAllText($tmp,$After,[Text.UTF8Encoding]::new($bom,$true))
        if ([IO.File]::ReadAllText($tmp) -cne $After) {throw '新文件写入校验失败。'}
        if ([IO.File]::Exists($Path)) {
            if (-not $Before -or [IO.File]::ReadAllText($Path) -cne $Before) {throw '文件已变化，停止写入。'}
            [IO.File]::Replace($tmp,$Path,$old)
            if ([IO.File]::ReadAllText($old) -cne $Before) {throw "检测到并发写入，请保留 $old。"}
        } else {
            if ($Before) {throw '文件已被移动。'}
            [IO.File]::Move($tmp,$Path)
        }
        if ([IO.File]::ReadAllText($Path) -cne $After) {throw "修改后校验失败，请保留 $old。"}
        if ([IO.File]::Exists($old)) {[IO.File]::Delete($old)}
    } finally { if ([IO.File]::Exists($tmp)) {[IO.File]::Delete($tmp)} }
}
function Test-CampusStock([string]$Block) {
    return $Block -cmatch '^pac_file_content: \|[+-]?\r?\n  function FindProxyForURL\(url, host\) \{\r?\n    return "PROXY 127\.0\.0\.1:%mixed-port%; SOCKS5 127\.0\.0\.1:%mixed-port%; DIRECT;";\r?\n  \}\z'
}
function Get-CampusBackup([string]$Path) {
    if (-not [IO.File]::Exists($Path)) {return}
    Assert-CampusPath $Path
    if ((Get-Item -LiteralPath $Path).Length -gt 4096) {throw 'PAC 备份大小异常。'}
    $b=[IO.File]::ReadAllText($Path) | ConvertFrom-Json
    if ($b.Version -ne 1 -or $b.Digest -cnotmatch '^[A-F0-9]{64}$' -or
        ($b.Previous -and $b.Previous -cnotmatch '^[A-F0-9]{64}$') -or
        $b.Original -isnot [string] -or -not (Test-CampusStock $b.Original)) {
        throw '原始 PAC 模板备份校验失败，未覆盖。'
    }
    return $b
}
function Set-CampusProxy {
    param([string]$AppDir,[string]$ListPath,[string]$Record,[switch]$Restore)
    $cfg=Join-Path $AppDir 'verge.yaml'
    Assert-CampusPath $AppDir
    Assert-CampusPath $cfg
    $before=[IO.File]::ReadAllText($cfg,[Text.UTF8Encoding]::new($false,$true))
    $now=Get-CampusSettings $before
    $folder=[IO.Path]::GetDirectoryName($Record)
    if ([IO.Directory]::Exists($folder)) {Assert-CampusPath $folder}
    $hook='\'+[IO.Path]::GetFileName($folder)+'\Switch\Start'
    if ($before -match ('(?m)^startup_script:[^\r\n]*'+[regex]::Escape($hook)+'\.(?:ps1|bat)[^\r\n]*(?=\r?$)')) {
        throw '当前配置仍绑定自动切换脚本。请先检查切换备份并撤回自动切换。'
    }
    $saved=Get-CampusBackup $Record
    $current=Get-CampusDigest $now.body
    $ours=($saved -and $now.marker -and ($current -ceq $saved.Digest -or $current -ceq $saved.Previous))
    $empty=($now.stock -and $now.enable_system_proxy -ceq 'false' -and $now.proxy_auto_config -ceq 'false')
    if ($Restore -and -not $saved) {
        if ($now.marker) {throw '有自动分流脚本但缺少本机备份，未覆盖。'}
        Write-Host '未发现本工具的自动分流备份，无需更改。'
        return
    }
    if (-not $ours -and -not $empty) {throw '现有系统代理或 PAC 脚本由其他配置管理，保留原状。'}
    if ($ours -and $now.enable_system_proxy -ceq 'true' -and $now.proxy_auto_config -cne 'true') {
        throw '检测到系统代理已切换为其他模式。请先核对现有设置。'
    }
    if ($Restore) {
        if ($empty) {Write-Host '已是原始 PAC 设置。';return}
        $after=Edit-CampusSettings $before $saved.Original 'false' 'false'
    } else {
        if ($now.enable_tun_mode -cne 'true') {throw '请先开启 Clash 虚拟网卡。'}
        $body=New-CampusPac $ListPath
        $digest=Get-CampusDigest $body
        $after=Edit-CampusSettings $before (ConvertTo-CampusBlock $body) 'true' 'true'
        if ($after -ceq $before -and $ours) {Write-Host '自动分流已安装，未重复写入。';return}
    }
    if (Get-Process -Name 'clash-verge' -ErrorAction SilentlyContinue) {throw '请先从托盘完全退出 Clash Verge，再变更自动分流。'}
    if (-not $Restore) {
        $original=if ($ours) {$saved.Original} else {$now.block}
        $prior=if ($ours) {$current} else {''}
        $recordText=if ($saved) {[IO.File]::ReadAllText($Record)} else {''}
        $meta=[ordered]@{Version=1;Original=$original;Digest=$digest;Previous=$prior}
        [void][IO.Directory]::CreateDirectory($folder)
        Set-CampusFile $Record $recordText ($meta | ConvertTo-Json -Compress)
        if ((Get-CampusBackup $Record).Digest -cne $digest) {throw 'PAC 备份写入失败。'}
    }
    if (Get-Process -Name 'clash-verge' -ErrorAction SilentlyContinue) {throw 'Clash 已重新打开，本次没有修改配置。'}
    Set-CampusFile $cfg $before $after
    if ($Restore) {Write-Host '已恢复原始 PAC 和系统代理开关。'} else {Write-Host '已启用校园例外和 Clash 规则分流。'}
}
function Assert-CampusSystemProxy {
    $existing=Get-ItemProperty -LiteralPath 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings'
    if ($existing.ProxyEnable -eq 1 -or $existing.AutoConfigURL) {throw 'Windows 正在使用其他代理或脚本，请先检查，已保留原状。'}
}
function Get-CampusLive {
    param([string]$AppDir,[string]$ListPath,[string]$Record,[switch]$Switched)
    $cfg=Get-CampusSettings ([IO.File]::ReadAllText((Join-Path $AppDir 'verge.yaml')))
    $body=New-CampusPac $ListPath
    $saved=Get-CampusBackup $Record
    $system=if ($Switched) {'false'} else {'true'}
    $same=$cfg.body -ceq $body -and $cfg.enable_system_proxy -ceq $system -and $cfg.proxy_auto_config -ceq 'true'
    $ini=Get-ItemProperty -LiteralPath 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings'
    $url=[string]$ini.AutoConfigURL
    if ($url -cnotmatch '^http://127\.0\.0\.1:([0-9]{1,5})/commands/pac$') {throw 'Windows 尚未加载 Clash 本机 PAC 地址。'}
    $listenPort=[int]$Matches[1]
    $cv=@(Get-Process -Name 'clash-verge' -ErrorAction Stop)
    $owners=@(Get-NetTCPConnection -State Listen -LocalPort $listenPort -LocalAddress '127.0.0.1')
    if ($cv.Count -ne 1 -or $owners.Count -ne 1 -or $owners[0].OwningProcess -ne $cv[0].Id) {throw '无法确认 PAC 服务归属于 Clash Verge。'}
    $client=[Net.WebClient]::new()
    try {
        $client.Proxy=$null
        $raw=[Text.Encoding]::UTF8.GetString($client.DownloadData($url)).Replace([string][char]13,'').TrimEnd()
    } finally { $client.Dispose() }
    if ($raw -cnotmatch 'PROXY 127\.0\.0\.1:([0-9]{1,5})"') {throw '未找到有效的 Clash 代理端口。'}
    $port=[int]$Matches[1]
    $loaded=$raw -ceq $body.Replace('%mixed-port%',([string]$port))
    $trusted=$saved -and (Get-CampusDigest $body) -ceq $saved.Digest
    if (-not $same -or -not $trusted -or -not $loaded -or $ini.ProxyEnable -eq 1) {throw '磁盘 PAC、本机备份或 Windows 实际使用的规则不一致。'}
    return [pscustomobject]@{Url=$url;Port=$port;Count=@(Get-CampusNames $ListPath).Count;Digest=$saved.Digest}
}
