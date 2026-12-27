# Only scalar settings owned by Clash Verge Rev. Never store complete YAML files.
# The generated clash-verge.yaml and config.yaml's tun.enable are not preferences.
function Get-PreferenceTargets {
    return [ordered]@{
        mode='rule'; 'auto-route'='true'; enable_tun_mode='true'; enable_proxy_guard='false'
        enable_system_proxy='false'; proxy_auto_config='false'
    }
}
function Test-PreferenceValue([string]$Key,[string]$Value) {
    if ($Key -ceq 'mode') {return $Value -cmatch '^(?i:([''"]?)(?:rule|direct|global)\1)\z'}
    if ($Key -cin 'enable_tun_mode','enable_proxy_guard') {return $Value -cin 'true','false','null'}
    return ($Key -cin 'auto-route','enable_system_proxy','proxy_auto_config' -and $Value -cin 'true','false')
}
function Get-PreferenceSlot([string]$Text,[string]$Key) {
    $prefix=''
    $offset=0
    if ($Key -ceq 'auto-route') {
        $sections=[regex]::Matches($Text,'(?im)^[''"]?tun[''"]?[ \t]*:')
        $tun=[regex]::Matches($Text,'(?ms)^tun:[ \t]*(?:#[^\r\n]*)?\r?\n(.*?)(?=^[^\s#-]|\z)')
        if ($sections.Count -ne 1 -or $tun.Count -ne 1) {throw 'config.yaml 中虚拟网卡配置不是唯一的标准 tun 段，未覆盖。'}
        $offset=$tun[0].Groups[1].Index
        $Text=$tun[0].Groups[1].Value
        $prefix='  '
    }
    $token=[regex]::Escape($Key)
    $all=[regex]::Matches($Text,'(?im)^'+$prefix+'[''"]?'+$token+'[''"]?[ \t]*:')
    $match=[regex]::Matches($Text,'(?m)^'+$prefix+$token+':[ \t]+([^#\s]+)(?:[ \t]+#[^\r\n]*)?[ \t]*(?=\r?$)')
    if ($all.Count -ne 1 -or $match.Count -ne 1 -or -not (Test-PreferenceValue $Key $match[0].Groups[1].Value)) {
        throw "无法唯一识别 Clash 设置 $Key，原设置已保留。"
    }
    $capture=$match[0].Groups[1]
    return [pscustomobject]@{Value=$capture.Value;Index=($offset+$capture.Index);Length=$capture.Length}
}
function Get-PreferenceText([string]$File) {
    Assert-PlainPath $appDir
    $path=Join-Path $appDir $File
    if (-not [IO.File]::Exists($path)) {throw "缺少 $File。请先运行一次 Clash Verge Rev 并选中可用订阅。"}
    Assert-PlainPath $path
    return [IO.File]::ReadAllText($path,[Text.UTF8Encoding]::new($false,$true))
}
function Get-PreferenceDigest([string]$Owner,$Values) {
    $parts=foreach ($name in (Get-PreferenceTargets).Keys) {
        if ($Values.Contains($name)) {$name+'='+$Values[$name]}
    }
    return Get-CampusDigest ($Owner+'|'+($parts -join '|'))
}
function Get-PreferenceRecord($Base) {
    $file=Join-Path $stateDir 'preferences-v1.json'
    $result=@{File=$file;Text='';Values=@{}}
    if (-not [IO.File]::Exists($file)) {return $result}
    Assert-PlainPath $stateDir
    Assert-PlainPath $file
    try {
        if (-not $Base -or -not (Test-GlobalTarget $Base) -or (Get-Item -LiteralPath $file).Length -gt 2048) {throw 'owner'}
        $result.Text=[IO.File]::ReadAllText($file,[Text.UTF8Encoding]::new($false,$true))
        $record=$result.Text | ConvertFrom-Json -ErrorAction Stop
        if ($record.Version -ne 1 -or $record.Id -cne $Base.Id -or $record.Id -cnotmatch '^[a-f0-9]{32}$') {throw 'id'}
        foreach ($p in $record.Values.PSObject.Properties) {
            if ($p.Value -isnot [string] -or -not (Test-PreferenceValue $p.Name $p.Value)) {throw 'setting'}
            $result.Values.Add($p.Name,$p.Value)
        }
        if (-not $result.Values.Count -or $record.Digest -cne (Get-PreferenceDigest $Base.Id $result.Values)) {throw 'digest'}
    } catch {throw 'Clash 参数备份与安装记录不符，已保留文件。请核对 preferences-v1.json 和 state.json。'}
    return $result
}
function Get-QuickPreferences($Base,[bool]$Managed,[string]$Verge) {
    $saved=Get-PreferenceRecord $Base
    $core=Get-PreferenceText 'config.yaml'
    $target=Get-PreferenceTargets
    $current=@{}
    $changes=@{}
    foreach ($key in $target.Keys) {
        $text=if ($key -in 'mode','auto-route') {$core} else {$Verge}
        $value=(Get-PreferenceSlot $text $key).Value
        $current[$key]=$value
        # Options 6 and 9 have their own PAC, master switch and restoration checks.
        if ($Managed -and $key -in 'enable_system_proxy','proxy_auto_config') {continue}
        if ($value -cne $target[$key]) {$changes[$key]=$value}
    }
    $fingerprint=Get-PreferenceDigest (Get-CampusDigest $saved.Text) $current
    return @{Record=$saved;Old=$changes;Key=$fingerprint;Needed=($changes.Count -gt 0)}
}
function Assert-PreferenceStopped {
    Assert-OfflineVpn
    if (Get-Process -Name 'clash-verge' -ErrorAction SilentlyContinue) {throw '请先从托盘退出 Clash，避免覆盖正在使用的设置。'}
}
function Set-PreferenceValues($Original,[switch]$Restore) {
    $targets=Get-PreferenceTargets
    foreach ($file in 'config.yaml','verge.yaml') {
        $names=@($targets.Keys | Where-Object { $Original.Contains($_) -and (($_ -in 'mode','auto-route') -eq ($file -eq 'config.yaml')) })
        if (-not $names.Count) {continue}
        Assert-PreferenceStopped
        $before=Get-PreferenceText $file
        $after=$before
        foreach ($key in $names) {
            $slot=Get-PreferenceSlot $after $key
            $expected=$Original[$key]
            $value=$targets[$key]
            if (-not (Test-PreferenceValue $key $expected)) {throw '参数原值不在支持范围内。'}
            if ($Restore) {
                $expected=$targets[$key]
                $value=$Original[$key]
                if ($slot.Value -ceq $value) {continue}
                if ($slot.Value -cne $expected) {
                    Write-Host "设置 $key 已被另行修改，保留现值。" -ForegroundColor Yellow
                    continue
                }
            }
            if ($slot.Value -cne $expected) {throw "设置 $key 已变化，停止写入。"}
            $after=$after.Remove($slot.Index,$slot.Length).Insert($slot.Index,$value)
            if ((Get-PreferenceSlot $after $key).Value -cne $value) {throw "设置 $key 回读不符。"}
        }
        if ($before -cne $after) {
            Assert-PreferenceStopped
            Set-CampusFile (Join-Path $appDir $file) $before $after
        }
    }
}
function Write-QuickPreferences($Plan,$Progress) {
    $prefs=$Plan.Prefs
    if (-not $prefs.Needed) {return}
    Assert-PreferenceStopped
    $base=$Progress.Backup
    $saved=Get-PreferenceRecord $base
    if ($saved.Text -cne $prefs.Record.Text) {throw '参数备份已变化，停止写入。'}
    $merged=$saved.Values.Clone()
    foreach ($key in $prefs.Old.Keys) {
        if (-not $merged.ContainsKey($key)) {$merged[$key]=$prefs.Old[$key]}
    }
    $body=[ordered]@{Version=1;Id=$base.Id;Values=$merged;Digest=(Get-PreferenceDigest $base.Id $merged)}
    $raw=$body | ConvertTo-Json -Depth 3 -Compress
    if ($raw -cne $saved.Text) {Set-CampusFile $saved.File $saved.Text $raw}
    $Progress.Preferences=@{Old=$prefs.Old;Before=$saved.Text;After=$raw}
    if ((Get-PreferenceRecord $base).Text -cne $raw) {throw '参数备份回读失败。'}
    Set-PreferenceValues $prefs.Old
}
function Restore-QuickPreferences($Base,$Rollback=$null) {
    $saved=Get-PreferenceRecord $Base
    if ($Rollback -and $saved.Text -cne $Rollback.After) {throw '参数备份已被更改，保留现场。'}
    if (-not $saved.Text) {return}
    Assert-PreferenceStopped
    $old=if ($Rollback) {$Rollback.Old} else {$saved.Values}
    Set-PreferenceValues $old -Restore
    if ((Get-PreferenceRecord $Base).Text -cne $saved.Text) {throw '参数备份已被更改，未清理。'}
    if ($Rollback -and $Rollback.Before) {
        if ($Rollback.Before -cne $saved.Text) {Set-CampusFile $saved.File $saved.Text $Rollback.Before}
    } else {[IO.File]::Delete($saved.File)}
    Write-Host '已处理本次安装更改的 Clash 模式、虚拟网卡、自动路由和代理设置。'
}
