#requires -Version 7.2
# Run in the project root, app or one package. Only this invocation gets custom caches.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string[]]$Arguments
)
$ErrorActionPreference = 'Stop'
$root = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../../..'))
$base = Join-Path $root 'tools'
$sdk = Join-Path $base 'flutter'
$exe = Join-Path $sdk 'bin/flutter.bat'
if (!(Test-Path -LiteralPath $exe -PathType Leaf)) { throw "缺少受控 Flutter SDK：$exe" }
$ver = Get-Content -LiteralPath (Join-Path $sdk 'bin/cache/dart-sdk/version') -Raw
if ($ver.Trim() -ne '3.14.0') { throw "请核对锁文件中的 Dart SDK 版本" }
$rev = git -C $sdk rev-parse HEAD
if ($LASTEXITCODE -or $rev -ne 'ab2912035e160d9cad6306df307576da6128ebdb') { throw 'Flutter SDK 与基线提交不一致' }
# Avoid injecting a second command into a Windows .bat invocation.
foreach ($arg in $Arguments) {
    if ($arg -notmatch '^[a-zA-Z0-9_./:\\=,+-]+$') { throw '本脚本只接受简单参数。复杂输入使用项目里的固定运行配置。' }
}
$vars = @{
    PATH = "$sdk\bin;$env:PATH"
    FLUTTER_ROOT = $sdk
    PUB_CACHE = "$base\cache\pub"
    TEMP = "$base\cache\tmp"
    TMP = "$base\cache\tmp"
    NUGET_PACKAGES = "$base\cache\nuget"
    NUGET_HTTP_CACHE_PATH = "$base\cache\nuget-http"
    npm_config_cache = "$base\cache\npm"
    GRADLE_USER_HOME = "$base\cache\gradle"
    FLUTTER_SUPPRESS_ANALYTICS = 'true'
    DART_SUPPRESS_ANALYTICS = 'true'
    CI = 'true'
}
$old = @{}
try {
    foreach ($k in $vars.Keys) {
        $old[$k] = [Environment]::GetEnvironmentVariable($k,'Process')
        [Environment]::SetEnvironmentVariable($k,$vars[$k],'Process')
    }
    foreach ($dir in 'pub','tmp','nuget','nuget-http','npm','gradle') {
        $dest = Join-Path $base "cache/$dir"
        if (!(Test-Path -LiteralPath $dest)) { [void][IO.Directory]::CreateDirectory($dest) }
    }
    & $exe @Arguments
    if ($LASTEXITCODE -ne 0) { throw "Flutter exit $LASTEXITCODE" }
} finally {
    foreach ($k in $old.Keys) { [Environment]::SetEnvironmentVariable($k,$old[$k],'Process') }
}
