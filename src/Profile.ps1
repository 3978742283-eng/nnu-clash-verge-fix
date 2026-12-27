# Only accept the flat identifiers emitted by Clash Verge Rev. Never execute YAML.
function Get-Sha256([byte[]]$Bytes) {
    $sha=[Security.Cryptography.SHA256]::Create()
    try { return [BitConverter]::ToString($sha.ComputeHash($Bytes)).Replace('-','') }
    finally { $sha.Dispose() }
}
function Assert-PlainPath([string]$Path) {
    $entry=Get-Item -LiteralPath $Path -Force -ErrorAction Stop
    if ($entry.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw '配置目录或文件是链接，停止自动写入。' }
}
function Read-ProfileKey([string]$Value) {
    $key=($Value -replace '\s+#.*$','').Trim()
    if ($key -cmatch '^"([a-zA-Z0-9_-]+(?:\.js)?)"$' -or $key -cmatch "^'([a-zA-Z0-9_-]+(?:\.js)?)'$") {
        $key=$Matches[1]
    }
    if ($key -cnotmatch '^[a-zA-Z0-9_-]{1,80}(?:\.js)?$') {throw '不支持的订阅标识格式。'}
    return $key
}
function Get-ProfileBinding([string]$Text,[switch]$GlobalScope) {
    # Parse only current, uid, type, option.script and the referenced file.
    # Reject ambiguous mappings instead of taking the first match.
    $lines=$Text -split '\r?\n'
    if (@($lines | Where-Object { $_ -cmatch '^items:' }).Count -ne 1) {throw '订阅索引中没有唯一的 items 列表。'}
    $current=@($lines | Where-Object { $_ -cmatch '^current:\s+' })
    if ($current.Count -ne 1) {throw '未找到唯一的当前订阅。请先在 Clash Verge 选中一个订阅。'}
    $selected=Read-ProfileKey $current[0].Substring(8)
    $rows=@{}
    $row=$null
    $itemIndent=$null
    $inItems=$false
    $inOption=$false
    foreach ($line in $lines) {
        if ($line -cmatch '^items:\s*(#.*)?$') { $inItems=$true; continue }
        if (-not $inItems -or $line -match '^\s*(#|$)') {continue}
        if ($line -cmatch '^(\s*)-\s+uid:\s+(.+)$') {
            $indent=$Matches[1].Length
            if ($null -ne $itemIndent -and $itemIndent -ne $indent) {throw '订阅索引的缩进不一致。'}
            $itemIndent=$indent
            $id=Read-ProfileKey $Matches[2]
            if ($rows.ContainsKey($id)) {throw '订阅索引中有重复标识。'}
            $row=@{uid=$id}
            $rows[$id]=$row
            $inOption=$false
            continue
        }
        if ($line -cmatch '^(\s*)-\s+' -and ($null -eq $itemIndent -or $Matches[1].Length -le $itemIndent)) {
            throw '遇到无法识别的订阅项，未写入。'
        }
        if ($line -cmatch '^\S') { $inItems=$false; $row=$null; continue }
        if ($line -match '^\s*(?:<<:|[''"](?:option|uid|file|script)[''"]\s*:)') {throw '暂不支持此 YAML 写法。'}
        if ($null -eq $row) { continue }
        if ($line -cnotmatch '^(\s+)([a-zA-Z_-]+):\s*(.*)$') {continue}
        $level=$Matches[1].Length-$indent
        $key=$Matches[2]
        $value=$Matches[3]
        if ($level -eq 2) {
            if ($key -ceq 'uid') {throw '订阅条目包含重复标识。'}
            if ($row.uid -ceq 'Script' -and $key -in 'enable','enabled','disabled') {
                if ($row.ContainsKey('hasFlag')) {throw '全局扩展启用状态不明确。'}
                $row.hasFlag=$true
                $row.inactive=if ($key -eq 'disabled') { $value -notmatch '^false\s*$' } else { $value -notmatch '^true\s*$' }
            }
            $inOption=($key -ceq 'option')
            if ($inOption) {
                if ($row.ContainsKey('option') -or $value -notmatch '^(?:\{\s*\}|~|null)?\s*(?:#.*)?$') {
                    throw '暂不支持内联或重复的 option 配置，未写入。'
                }
                $row.option=$true
            }
            if ($key -ceq 'file') {
                if ($row.ContainsKey('hasFile')) {throw '订阅索引中有重复文件名。'}
                $row.hasFile=$true
            }
            if ($key -ceq 'type' -or ($key -ceq 'file' -and $value -match '\.js')) {
                if ($row.ContainsKey($key)) {throw '订阅索引中有重复字段。'}
                $row[$key]=Read-ProfileKey $value
            }
        } elseif ($level -eq 4 -and $inOption -and $key -ceq 'script' -and $value -notmatch '^(null|~)?$') {
            if ($row.ContainsKey('script')) {throw '存在多个扩展脚本指向。'}
            $row.script=Read-ProfileKey $value
        } elseif ($key -ceq 'script' -and $value -notmatch '^(null|~)?$') {
            throw '扩展脚本引用不明确。'
        }
    }
    $profile=$rows[$selected]
    if ($GlobalScope) {
        $globalRow=$rows['Script']
        if (-not $profile -or $profile.uid -cne $selected -or $profile.type -cnotin 'remote','local') {
            throw '没有有效的当前订阅。'
        }
        if (-not $globalRow -or $globalRow.uid -cne 'Script' -or $globalRow.type -cne 'script' -or
            $globalRow.file -cne 'Script.js' -or $globalRow.inactive -or
            @($rows.Values | Where-Object { $_.file -eq 'Script.js' }).Count -ne 1 -or
            @($rows.Values | Where-Object { $_.script -eq 'Script' }).Count) {
            throw '无法确认独立且已启用的全局扩展 Script.js。请检查配置或使用单订阅安装。'
        }
        return [pscustomobject]@{Profile=$selected; Script='Script'; Scope='Global'}
    }
    if (-not $profile -or $profile.uid -cne $selected -or $profile.type -cnotin 'remote','local' -or -not $profile.script) {
        throw '找不到当前订阅的专属扩展脚本。请检查 Clash Verge Rev 的配置格式。'
    }
    $sid=$profile.script
    $scriptRow=$rows[$sid]
    if (-not $scriptRow -or $sid -eq 'Script' -or $scriptRow.uid -cne $sid -or $scriptRow.type -cne 'script' -or
        $scriptRow.file -cne ($sid+'.js') -or $sid -notmatch '^[a-zA-Z0-9_-]{1,80}$' -or
        $sid -match '^(con|prn|aux|nul|com[1-9]|lpt[1-9])$') { throw '未识别到独立的订阅扩展，拒绝修改全局脚本。' }
    if (@($rows.Values | Where-Object { $_.script -eq $sid }).Count -ne 1 -or
        @($rows.Values | Where-Object { $_.file -eq $scriptRow.file }).Count -ne 1) {
        throw '多个订阅共用此扩展，自动安装已停止。'
    }
    return [pscustomobject]@{Profile=$selected; Script=$sid}
}
function Get-SelectedBinding([switch]$GlobalScope) {
    $index=Join-Path $appDir 'profiles.yaml'
    if (-not [IO.File]::Exists($index)) {throw '找不到默认位置的 profiles.yaml。请确认使用的是 Windows 安装版 Clash Verge Rev。'}
    Assert-PlainPath $appDir
    Assert-PlainPath $index
    return Get-ProfileBinding ([IO.File]::ReadAllText($index)) -GlobalScope:$GlobalScope
}
function Test-GlobalTarget($Binding) {
    return ($Binding.Scope -ceq 'Global' -and $Binding.Script -ceq 'Script')
}
function Get-TargetPath($Binding) {
    return Get-ScriptPath $Binding.Script -GlobalScope:(Test-GlobalTarget $Binding)
}
function Get-ScriptPath([string]$Id,[switch]$GlobalScope) {
    if ($GlobalScope) {
        if ($Id -cne 'Script') {throw '多订阅模式只允许使用全局 Script.js。'}
    } elseif ($Id -notmatch '^[A-Za-z0-9_-]{1,80}$' -or $Id -match '^(script|con|prn|aux|nul|com[1-9]|lpt[1-9])$') {
        throw '扩展脚本名不安全。'
    }
    $dir=Join-Path $appDir 'profiles'
    $path=Join-Path $dir ($Id+'.js')
    Assert-PlainPath $appDir
    Assert-PlainPath $dir
    if (-not [IO.File]::Exists($path)) {throw '订阅扩展文件不存在。已停止。'}
    Assert-PlainPath $path
    return $path
}
function Test-DefaultScript([byte[]]$Bytes) {
    if ($Bytes.Length -gt 1024) {return $false}
    $value=[Text.Encoding]::UTF8.GetString($Bytes).TrimStart([char]0xFEFF).Trim()
    return ($value.Length -eq 0 -or $value -cmatch '^(?:// Define main function \(script entry\)\s*\r?\n\s*)?function\s+main\s*\(\s*config\s*(?:,\s*profileName\s*)?\)\s*\{\s*return\s+config\s*;?\s*\}$')
}
function Get-Backup {
    if (-not [IO.File]::Exists($statePath)) {return $null}
    Assert-PlainPath $stateDir
    Assert-PlainPath $statePath
    if ((Get-Item -LiteralPath $statePath).Length -gt 8192) {throw '备份大小异常。'}
    $b=[IO.File]::ReadAllText($statePath) | ConvertFrom-Json
    $original=[Convert]::FromBase64String($b.Original)
    # v1 is always subscription-local. Never let an old record target the global file.
    $single=($b.Version -eq 1 -and -not $b.Scope -and $b.Script -ine 'Script')
    $multi=($b.Version -eq 2 -and (Test-GlobalTarget $b))
    if ((-not $single -and -not $multi) -or $b.Id -cnotmatch '^[a-f0-9]{32}$' -or $b.Script -cnotmatch '^[a-zA-Z0-9_-]{1,80}$' -or
        $b.Profile -cnotmatch '^[a-zA-Z0-9_-]{1,80}$' -or $b.PatchHash -cnotmatch '^[A-F0-9]{64}$' -or
        (Get-Sha256 $original) -cne $b.OriginalHash -or -not (Test-DefaultScript $original)) {
        throw '备份校验未通过。为保护现有配置，已停止。'
    }
    return $b
}
function Save-Backup($Binding,[byte[]]$Original,[string]$PatchHash) {
    if (-not (Test-DefaultScript $Original)) {throw '当前扩展有自定义内容，已保留原文件。请参阅 README。'}
    [void][IO.Directory]::CreateDirectory($stateDir)
    Assert-PlainPath $stateDir
    $b=[ordered]@{ Version=1; Id=[guid]::NewGuid().ToString('N'); Profile=$Binding.Profile; Script=$Binding.Script
        Original=[Convert]::ToBase64String($Original); OriginalHash=(Get-Sha256 $Original); PatchHash=$PatchHash }
    if (Test-GlobalTarget $Binding) { $b.Version=2; $b['Scope']='Global' }
    $pending=Join-Path $stateDir ($b.Id+'.tmp')
    try {
        [IO.File]::WriteAllText($pending,($b | ConvertTo-Json -Compress),[Text.Encoding]::UTF8)
        [IO.File]::Move($pending,$statePath)
    } finally {if ([IO.File]::Exists($pending)) { [IO.File]::Delete($pending) }}
    return Get-Backup
}
function Remove-Backup($Backup) {
    $current=Get-Backup
    if ($current.Id -cne $Backup.Id) {throw '备份已变化，未清理。'}
    [IO.File]::Delete($statePath)
}
function Set-ProfileBytes([string]$Path,[string]$Before,[byte[]]$After) {
    # Atomic same-volume replace. Preserve the displaced file on any mismatch.
    $temp=$Path+'.'+[guid]::NewGuid().ToString('N')+'.tmp'
    $previous=$temp+'.previous'
    try {
        [IO.File]::WriteAllBytes($temp,$After)
        Assert-PlainPath $Path
        if ((Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash -cne $Before) {throw '扩展在操作中发生了变化，未写入。'}
        [IO.File]::Replace($temp,$Path,$previous)
        if ((Get-FileHash -LiteralPath $previous -Algorithm SHA256).Hash -cne $Before -or
            (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash -cne (Get-Sha256 $After)) {
            throw '扩展回读不一致，请保留 profiles 目录下的 .previous 文件。'
        }
        [IO.File]::Delete($previous)
    } finally {if ([IO.File]::Exists($temp)) { [IO.File]::Delete($temp) }}
}
