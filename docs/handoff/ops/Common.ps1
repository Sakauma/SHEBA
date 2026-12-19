#requires -Version 7.2
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$Repo = (Get-Location).ProviderPath
$GitExe = (Get-Command git -CommandType Application | Select-Object -First 1).Source

# One argv per argument, no shell. Read NUL-delimited UTF-8 file names without quoting.
function Invoke-RepoGit([string[]]$Arguments) {
    $pi = [Diagnostics.ProcessStartInfo]::new($GitExe)
    $pi.UseShellExecute = $false
    $pi.WorkingDirectory = $Repo
    $pi.Environment['GIT_OPTIONAL_LOCKS'] = '0'
    $pi.Environment['GIT_TERMINAL_PROMPT'] = '0'
    $pi.RedirectStandardOutput = $true
    $pi.RedirectStandardError = $true
    $pi.StandardOutputEncoding = [Text.Encoding]::UTF8
    foreach ($a in $Arguments) { $pi.ArgumentList.Add($a) }
    $p = [Diagnostics.Process]::Start($pi)
    try {
        $stdout = $p.StandardOutput.ReadToEndAsync()
        $stderr = $p.StandardError.ReadToEndAsync()
        $p.WaitForExit()
        $null = $stderr.GetAwaiter().GetResult() # Do not echo credentials or server output.
        if ($p.ExitCode -ne 0) { throw "git $($Arguments[0]) 失败 ($($p.ExitCode))；在本地核查，不跳步。" }
        return $stdout.GetAwaiter().GetResult().TrimEnd([char[]](13,10))
    } finally { $p.Dispose() }
}

function Assert-Repo {
    foreach ($key in @('GIT_DIR','GIT_WORK_TREE','GIT_INDEX_FILE','GIT_COMMON_DIR')) {
        if ([Environment]::GetEnvironmentVariable($key)) { throw "请清除仓库重定向变量 $key" }
    }
    $top = Invoke-RepoGit @('rev-parse','--show-toplevel')
    if ([IO.Path]::GetFullPath($top) -ne $Repo) { throw '从仓库根目录运行。' }
    $meta = Invoke-RepoGit @('rev-parse','--absolute-git-dir')
    foreach ($flag in @('MERGE_HEAD','CHERRY_PICK_HEAD','REVERT_HEAD','rebase-apply','rebase-merge','sequencer')) {
        if (Test-Path -LiteralPath (Join-Path $meta $flag)) { throw 'Git 仍有进行中的操作。' }
    }
    if (Invoke-RepoGit @('ls-files','--','tools','.local','artifacts','archive')) {
        throw '已跟踪本地专用目录中的文件，请停下核查。'
    }
    foreach ($path in @('tools/','artifacts/','archive/','.local/')) {
        $null = Invoke-RepoGit @('check-ignore','-q','--',$path)
    }
}

function Local-Path([string]$Relative) {
    $path = $Repo
    foreach ($part in ($Relative -split '/')) {
        if (!$part -or $part -in @('.','..') -or $part -match '[:\\*?]') { throw '不规范路径。' }
        $path = Join-Path $path $part
        $existing = Get-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
        if ($existing -and ($existing.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            throw '归档和收据路径中不接受符号链接或目录联接。'
        }
    }
    return $path
}

function Check-Text([string]$Body,[string]$Label) {
    $pattern = '(?i)-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----|github_pat_[\w]{20,}|gh[pousr]_[A-Za-z0-9]{20,}|https?://[^/\s:@]+:[^/\s@]+@|(?:authorization\s*:\s*bearer\s+)[a-z0-9._=-]{18,}|["'']?(?:secretKey|authKey|password|accessToken|refreshToken|api[_-]?key|sessionId)["'']?\s*[:=]\s*["''][^\s"'']{8,}["'']|"(?:friendCode|userId)"\s*:\s*"?\d{8,}'
    if ($Body -match $pattern) { throw "疑似包含账号凭据或个人数据：$Label（不回显内容）" }
}

function Confirm-Index([string[]]$Expected,[string[]]$Actual) {
    if (!$Actual.Count -or $Expected.Count -ne $Actual.Count) { throw '文件数不符或空提交。' }
    foreach ($name in $Actual) {
        if ($name -cnotin $Expected -or $name -match '[\x00-\x1f\\:]') { throw '提交清单不符或文件名异常。' }
        Write-Host "  $name"
    }
    $wanted = [Collections.Generic.HashSet[string]]::new([string[]]$Actual,[StringComparer]::Ordinal)
    $records = (Invoke-RepoGit @('ls-files','-s','-z')).Split([char]0,[StringSplitOptions]::RemoveEmptyEntries)
    foreach ($record in $records) {
        if ($record -notmatch '^(\d+) ([a-f0-9]+) 0\t(.+)$') { throw '索引冲突或文件名异常。' }
        $mode,$oid,$name = $Matches[1],$Matches[2],$Matches[3]
        if (!$wanted.Contains($name)) { continue } # A deletion has no staged blob.
        if ($mode -notin @('100644','100755') -or $name -match '(^|/)(tools|\.local|artifacts|archive|captures?|userdata|accounts|secrets|backups?|\.dart_tool|node_modules|\.pub-cache|\.vs|build|obj|logs|coverage|dist|__pycache__)/|(^|/)(\.env(?!\.example$)(?:\..+)?|auth\.json|user_?data\.json|id_(rsa|ed25519)|[^/]*toplogin[^/]*\.(json|txt))$|\.(db(-\w+)?|sqlite[\w-]*|key|jks|p12|pfx|pem|der|pcap\w*|har|dmp|log|zip|7z|tar|gz|exe|msi|dll|apk|bin|pyc|bak|tmp)$') {
            throw "本地文件、敏感路径或非普通文件：$name"
        }
        if ([long](Invoke-RepoGit @('cat-file','-s',$oid)) -gt 4MB) { throw "文件超出 4 MiB：$name" }
        $body = Invoke-RepoGit @('cat-file','blob',$oid)
        if ($body.Contains([char]0)) {
            if ($name -notmatch '\.(ico|png|webp|jpg|jpeg|woff2|ttf)$') { throw "未认可二进制文件：$name" }
        } else { Check-Text $body $name }
    }
}
