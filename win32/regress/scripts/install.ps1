# win32/install.ps1: install from a zip, update while a server runs, the
# user's PATH kept as it was written, uninstall. With TMUX_INSTALL_TEST_NET
# set, also a real download from the releases page.
$tmux = if ($env:TMUX_EXE) { $env:TMUX_EXE } else { Join-Path $PSScriptRoot "..\tmux\tmux.exe" }
$base = if ($env:RUNNER_TEMP) { $env:RUNNER_TEMP } else { $env:TEMP }
$work = Join-Path $base ("work-" + [System.IO.Path]::GetRandomFileName())
New-Item -ItemType Directory -Force $work | Out-Null
Set-Location $work
$script:failed = 0
$installer = Join-Path $PSScriptRoot "..\..\install.ps1"
$ps = (Get-Process -Id $PID).Path
foreach ($n in 'TMUX_INSTALL_VERSION', 'TMUX_INSTALL_PREVIEW', 'TMUX_INSTALL_DIR', 'TMUX_INSTALL_NO_PATH') {
    Remove-Item "Env:$n" -ErrorAction SilentlyContinue
}

function Check([string]$what, [bool]$ok) {
    if ($ok) { Write-Host "PASS $what" } else { Write-Host "FAIL $what"; $script:failed++ }
}
# Run the installer in a PowerShell of its own; gives its exit code and
# leaves its output in $script:text.
function I {
    param([string]$line, [int]$code = 0, [string]$with = $ps, [switch]$piped, [string]$command)
    Write-Host ">>> install.ps1 $line"
    $out = Join-Path $work "out.txt"; $err = Join-Path $work "err.txt"
    # -piped: as "irm | iex" runs it, as text in a session that has a
    # variable named like one of the script's, then more commands to show
    # that the session is still there and as it was.
    $how = if ($piped) {
        "-Command `"`$Dir = 'the session''s own'; iex (Get-Content -Raw '$installer'); " +
            "'Dir is ' + `$Dir; 'functions left: ' + @(Get-Command Get-UserPath, Edit-UserPath -ErrorAction SilentlyContinue).Count; " +
            "'the session goes on'`""
    } elseif ($command) { "-Command `"$command`"" }
    else { "-File `"$installer`" $line" }
    $p = Start-Process -FilePath $with -NoNewWindow -PassThru `
        -RedirectStandardOutput $out -RedirectStandardError $err `
        -ArgumentList "-NoProfile -ExecutionPolicy Bypass $how"
    $null = $p.Handle
    if (-not $p.WaitForExit(120000)) { $p.Kill(); Write-Host "FAIL timeout"; $script:failed++ }
    $script:text = [string](Get-Content $out -Raw) + [string](Get-Content $err -Raw)
    Write-Host $script:text.TrimEnd()
    Write-Host "<<< exit $($p.ExitCode)"
    Check "exit code $code" ($p.ExitCode -eq $code)
}
function UserPath {
    $k = Get-Item HKCU:\Environment
    if ($k.GetValueNames() -notcontains 'Path') { return $null }
    return $k.GetValue('Path', '', 'DoNotExpandEnvironmentNames')
}

# A zip laid out like a release's.
$name = "tmux-test-windows-any"
New-Item -ItemType Directory -Force (Join-Path $work "$name\licences") | Out-Null
Copy-Item $tmux (Join-Path $work "$name\tmux.exe")
Set-Content (Join-Path $work "$name\VERSIONS") "tmux commit test"
Set-Content (Join-Path $work "$name\licences\tmux.txt") "a licence"
$zip = Join-Path $work "$name.zip"
Compress-Archive -Path (Join-Path $work $name) -DestinationPath $zip
New-Item -ItemType Directory -Force (Join-Path $work "empty\x") | Out-Null
Set-Content (Join-Path $work "empty\x\readme.txt") "no tmux here"
$bad = Join-Path $work "bad.zip"
Compress-Archive -Path (Join-Path $work "empty\x") -DestinationPath $bad

$dir = Join-Path $work "to dir\tmux"
$before = UserPath

Write-Host "===== from a zip, PATH left alone"
I "-Zip `"$zip`" -Dir `"$dir`" -NoPath"
Check "tmux.exe is there" (Test-Path (Join-Path $dir "tmux.exe"))
Check "the licences are there" (Test-Path (Join-Path $dir "licences\tmux.txt"))
Check "VERSIONS is there" (Test-Path (Join-Path $dir "VERSIONS"))
Check "it says what it installed" ($script:text -match 'tmux \S+, .* is installed in ')
Check "PATH untouched" ((UserPath) -ceq $before)
$v = & (Join-Path $dir "tmux.exe") -V
Check "the installed tmux runs: $v" ($LASTEXITCODE -eq 0 -and $v -like 'tmux *')

Write-Host "===== a zip without tmux.exe"
I "-Zip `"$bad`" -Dir `"$(Join-Path $work 'never')`" -NoPath" -code 1
Check "nothing was installed" (-not (Test-Path (Join-Path $work 'never\tmux.exe')))

Write-Host "===== a zip with a name that leads out of it"
Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
$slip = Join-Path $work "slip.zip"
$z = [IO.Compression.ZipFile]::Open($slip, 'Create')
$w = New-Object IO.StreamWriter ($z.CreateEntry('..\..\tmux-install-slip.txt').Open())
$w.Write('out'); $w.Close(); $z.Dispose()
I "-Zip `"$slip`" -Dir `"$(Join-Path $work 'never')`" -NoPath" -code 1
Check "it is refused" ($script:text -match 'outside')
Check "nothing landed outside" (-not (Test-Path (Join-Path ([IO.Path]::GetTempPath()) 'tmux-install-slip.txt')))

Write-Host "===== a folder given relative to where PowerShell is"
I "(relative -Dir)" -command "Set-Location '$work'; & '$installer' -Zip '$zip' -Dir '.\rel dir' -NoPath"
Check "it lands under PowerShell's folder" (Test-Path (Join-Path $work "rel dir\tmux.exe"))

Write-Host "===== update while a server is running"
$inst = Join-Path $dir "tmux.exe"
$p = Start-Process -FilePath $inst -ArgumentList "-L install-test -f /dev/null new-session -d" `
    -NoNewWindow -PassThru
$null = $p.Handle; $null = $p.WaitForExit(20000)
& $inst -L install-test ls | Out-Null
Check "a server runs from the installed tmux.exe" ($LASTEXITCODE -eq 0)
I "-Zip `"$zip`" -Dir `"$dir`" -NoPath"
Check "it says a server still runs the previous build" ($script:text -match 'kill-server')
Check "the running one was renamed" (Test-Path "$inst.old")
& $inst -L install-test ls | Out-Null
Check "the new tmux.exe reaches the old server" ($LASTEXITCODE -eq 0)
& $inst -L install-test kill-server
Start-Sleep -Seconds 2
I "-Zip `"$zip`" -Dir `"$dir`" -NoPath"
Check "the renamed one is gone after the next install" (-not (Test-Path "$inst.old"))

Write-Host "===== PATH"
$key = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey('Environment')
$had = $key.GetValueNames() -contains 'Path'
$kind = if ($had) { $key.GetValueKind('Path') } else { $null }
try {
    # Why: an entry written with %NAME% has to come back as it was written.
    $start = (@(([string]$before) -split ';' | Where-Object { $_ }) +
        '%USERPROFILE%\tmux install test' + 'C:\tmux install test 2\') -join ';'
    $key.SetValue('Path', $start, [Microsoft.Win32.RegistryValueKind]::ExpandString)
    I "-Zip `"$zip`" -Dir `"$dir`""
    Check "the folder is added at the end" ((UserPath) -ceq "$start;$dir")
    Check "PATH is still an expandable string" ($key.GetValueKind('Path') -eq 'ExpandString')
    Check "it says to open a new window" ($script:text -match 'new terminal')
    I "-Zip `"$zip`" -Dir `"$dir`""
    Check "a second install does not add it twice" ((UserPath) -ceq "$start;$dir")
    I "-Uninstall -Dir `"$dir`""
    Check "uninstall takes it out again" ((UserPath) -ceq $start)
    Check "the folder is gone" (-not (Test-Path $dir))
    I "-Uninstall -Dir `"$dir`""
    Check "a second uninstall changes nothing" ((UserPath) -ceq $start)

    # A folder with something of the user's in it is kept, and stays on
    # PATH.
    I "-Zip `"$zip`" -Dir `"$dir`""
    Set-Content (Join-Path $dir "mine.txt") "keep"
    I "-Uninstall -Dir `"$dir`""
    Check "uninstall keeps a file it did not install" (Test-Path (Join-Path $dir "mine.txt"))
    Check "and removes tmux.exe" (-not (Test-Path (Join-Path $dir "tmux.exe")))
    Check "and the licences" (-not (Test-Path (Join-Path $dir "licences")))
    Check "the folder that stays is still on PATH" ((UserPath) -ceq "$start;$dir")
    # Without a tmux.exe beside them, licences and VERSIONS are not tmux's.
    New-Item -ItemType Directory -Force (Join-Path $dir "licences") | Out-Null
    I "-Uninstall -Dir `"$dir`""
    Check "a licences folder with no tmux.exe beside it is left alone" (Test-Path (Join-Path $dir "licences"))
    Remove-Item (Join-Path $dir "licences"), (Join-Path $dir "mine.txt") -Recurse -Force
    I "-Uninstall -Dir `"$dir`""
    Check "once the folder is empty it goes, and its PATH entry" (-not (Test-Path $dir) -and (UserPath) -ceq $start)
} finally {
    if ($had) { $key.SetValue('Path', $before, $kind) } else { $key.DeleteValue('Path', $false) }
    $key.Close()
}
Check "PATH is as it was before the test" ((UserPath) -ceq $before)

if ($env:TMUX_INSTALL_TEST_NET) {
    Write-Host "===== a real download"
    $machine = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Environment').PROCESSOR_ARCHITECTURE
    $want = if ($machine -eq 'ARM64') { 'arm64' } else { 'x64' }
    $net = Join-Path $work "net"
    I "-Preview -Dir `"$net`" -NoPath"
    Check "it took the $want zip" ($script:text -match "Downloading \S+-windows-$want\.zip")
    $v = $null
    if (Test-Path (Join-Path $net "tmux.exe")) { $v = & (Join-Path $net "tmux.exe") -V }
    Check "the downloaded tmux runs: $v" ($v -like 'tmux *')
    # Why: a file marked as from the internet is what Windows warns about.
    $mark = Get-Item (Join-Path $net "tmux.exe") -Stream Zone.Identifier -ErrorAction SilentlyContinue
    Check "it is not marked as from the internet" ((Test-Path (Join-Path $net "tmux.exe")) -and -not $mark)
    I "-Version no-such-release -Dir `"$(Join-Path $work 'never2')`" -NoPath" -code 1
    # As "irm | iex" runs it, with the options in the environment.
    $env:TMUX_INSTALL_DIR = Join-Path $work "net-piped"
    $env:TMUX_INSTALL_NO_PATH = '1'
    $env:TMUX_INSTALL_PREVIEW = '1'
    I "(piped)" -piped
    Check "piped: installed where TMUX_INSTALL_DIR says" (Test-Path (Join-Path $work "net-piped\tmux.exe"))
    Check "piped: PATH untouched" ((UserPath) -ceq $before)
    Check "piped: the session goes on" ($script:text -match 'the session goes on')
    Check "piped: the session's own variable is as it was" ($script:text -match "Dir is the session's own")
    Check "piped: no functions are left behind" ($script:text -match 'functions left: 0')
    $env:TMUX_INSTALL_VERSION = 'no-such-release'
    I "(piped, a release that does not exist)" -piped
    Check "piped: it says why" ($script:text -match 'tmux is not installed: there is no release no-such-release')
    Check "piped: a failure does not end the session" ($script:text -match 'the session goes on')
    foreach ($n in 'TMUX_INSTALL_VERSION', 'TMUX_INSTALL_PREVIEW', 'TMUX_INSTALL_DIR', 'TMUX_INSTALL_NO_PATH') {
        Remove-Item "Env:$n" -ErrorAction SilentlyContinue
    }
    # A token GitHub does not take must not stop it.
    $token = $env:GITHUB_TOKEN
    $env:GITHUB_TOKEN = 'not-a-token'
    I "-Preview -Dir `"$(Join-Path $work 'net-token')`" -NoPath"
    Check "a bad GITHUB_TOKEN does not stop it" (Test-Path (Join-Path $work 'net-token\tmux.exe'))
    $env:GITHUB_TOKEN = $token
    I "-Version `"../../../rate_limit`" -Dir `"$(Join-Path $work 'never2')`" -NoPath" -code 1
    Check "a tag with a path in it is refused" ($script:text -match 'not a release tag')
    # The 32-bit PowerShell, which on Arm64 and x64 alike is not the
    # machine's own kind.
    $x86 = Join-Path $env:WINDIR "SysWOW64\WindowsPowerShell\v1.0\powershell.exe"
    if (Test-Path $x86) {
        $net = Join-Path $work "net-x86"
        I "-Preview -Dir `"$net`" -NoPath" -with $x86
        Check "32-bit PowerShell took the $want zip too" ($script:text -match "Downloading \S+-windows-$want\.zip")
    }
}

Write-Host "checks that failed: $script:failed"
