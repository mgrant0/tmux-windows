# Robustness: the server outliving the client that started it, and bells.
$tmux = if ($env:TMUX_EXE) { $env:TMUX_EXE } else { (Resolve-Path (Join-Path $PSScriptRoot "..\tmux\tmux.exe")).Path }
$base = if ($env:RUNNER_TEMP) { $env:RUNNER_TEMP } else { $env:TEMP }
$work = Join-Path $base ("work-" + [System.IO.Path]::GetRandomFileName())
New-Item -ItemType Directory -Force $work | Out-Null
Set-Location $work
$script:failed = 0
Remove-Item Env:SHELL -ErrorAction SilentlyContinue
$script:text = ""

function T {
    param([string]$line, [int]$ms = 20000, [string]$expect = $null, [int]$code = 0, [switch]$quiet, [switch]$anycode)
    Write-Host ">>> tmux $line"
    $out = Join-Path $work "out.txt"; $err = Join-Path $work "err.txt"
    $p = Start-Process -FilePath $tmux -ArgumentList $line -NoNewWindow -PassThru `
        -RedirectStandardOutput $out -RedirectStandardError $err
    $null = $p.Handle
    if (-not $p.WaitForExit($ms)) { $p.Kill(); Write-Host "FAIL timeout after $ms ms"; $script:failed++ }
    $script:text = (Get-Content $out -Raw -Encoding UTF8)
    if ($script:text -and -not $quiet) { Write-Host $script:text.TrimEnd() }
    Get-Content $err | ForEach-Object { Write-Host "stderr: $_" }
    Write-Host "<<< exit $($p.ExitCode)"
    if (-not $anycode -and $p.ExitCode -ne $code) { Write-Host "FAIL exit code $($p.ExitCode), want $code"; $script:failed++ }
    if ($expect -and -not ($script:text -and $script:text.Contains($expect))) {
        Write-Host "FAIL output does not contain: $expect"; $script:failed++
    } elseif ($expect) { Write-Host "PASS output contains: $expect" }
}
function Check { param([bool]$ok, [string]$what)
    if ($ok) { Write-Host "PASS $what" } else { Write-Host "FAIL $what"; $script:failed++ } }
function WaitFile { param([string]$path, [int]$seconds = 15)
    for ($i = 0; $i -lt $seconds * 10; $i++) { if (Test-Path $path) { return $true }; Start-Sleep -Milliseconds 100 }
    return $false }

# 1. The client that starts the server is killed while the config is still loading.
[System.IO.File]::WriteAllText("$work\slow.conf",
    "new-session -d -s keep`nrun-shell -b 'echo ready> ready.txt'`nrun-shell -d 2 'exit 0'`nset -g @loaded 1`n")
$c = Start-Process -FilePath $tmux -ArgumentList "-L lost -f slow.conf new-session -d -s client" -NoNewWindow -PassThru `
    -RedirectStandardOutput "$work\c.out" -RedirectStandardError "$work\c.err"
$null = $c.Handle
Check (WaitFile "$work\ready.txt") "the server is up and loading its config"
$server = Get-CimInstance Win32_Process | Where-Object { $_.Name -eq "tmux.exe" -and $_.ParentProcessId -eq $c.Id }
Write-Host "client $($c.Id), server $($server.ProcessId)"
Stop-Process -Id $c.Id -Force
Start-Sleep -Seconds 4
T "-L lost show-options -gv @loaded" -expect "1"
T "-L lost has-session -t keep"
T "-L lost kill-server"

# 2. The same, but the client's whole process tree is killed (taskkill /T, as some
#    terminals, CI systems and Git's sh do).
$c = Start-Process -FilePath $tmux -ArgumentList "-L tree -f /dev/null new-session -d -s keep" -NoNewWindow -PassThru `
    -RedirectStandardOutput "$work\c.out" -RedirectStandardError "$work\c.err"
$null = $c.Handle
$null = $c.WaitForExit(15000)
T "-L tree has-session -t keep"
$c = Start-Process -FilePath $tmux -ArgumentList "-L tree2 -f slow.conf new-session -d -s client" -NoNewWindow -PassThru `
    -RedirectStandardOutput "$work\c.out" -RedirectStandardError "$work\c.err"
$null = $c.Handle
Remove-Item "$work\ready.txt" -ErrorAction SilentlyContinue
$null = WaitFile "$work\ready.txt"
cmd /c "taskkill /T /F /PID $($c.Id)" | ForEach-Object { Write-Host "taskkill: $_" }
Start-Sleep -Seconds 4
T "-L tree2 show-options -gv @loaded" -expect "1"
T "-L tree2 has-session -t keep"
Write-Host "PASS-OR-FAIL above: the server must outlive a tree kill of the client that started it"
T "-L tree kill-server"
T "-L tree2 kill-server"

# 3. One bell in a window gives one alert.
T "-L bell -f /dev/null new-session -d -s mon -x 80 -y 24"
T "-L bell set-option -g monitor-bell on"
T "-L bell set-option -g @log `"`""
T "-L bell set-hook -g alert-bell `"set -gaF @log '|#{hook_window_name}'`""
T "-L bell new-window -d -t mon -n bellw"
Start-Sleep -Seconds 1
T "-L bell send-keys -t mon:bellw `"echo `" C-g Enter"
Start-Sleep -Seconds 2
T "-L bell show-options -gv @log"
Write-Host "NOTE bell log: $($script:text)"
Check ($script:text -and ($script:text.Trim() -eq "|bellw")) "one bell, one alert"
T "-L bell kill-server"

# 4. A server that is going takes no more connections: the next command after
#    kill-server starts a new server, and is never told "server exited
#    unexpectedly". The panes are "sleep 60" under Git's sh, as in upstream's
#    tests, which is where this was seen (Server 2025: 2 rounds of 6 before the
#    fix). Without Git's sh there is nothing to run.
$sh = "C:\Program Files\Git\usr\bin\sh.exe"
if (Test-Path $sh) {
    $comspec = $env:COMSPEC; $path = $env:PATH
    $env:COMSPEC = $sh
    $env:PATH = "C:\Program Files\Git\usr\bin;" + $env:PATH
    $bad = 0
    for ($round = 0; $round -lt 8; $round++) {
        & $tmux -L going -f /dev/null new-session -d -s main "sleep 60"
        for ($w = 1; $w -lt 8; $w++) { & $tmux -L going new-window -d -t main:$w "sleep 60" }
        & $tmux -L going kill-server
        $err = Join-Path $work "going.err"
        $p = Start-Process -FilePath $tmux -ArgumentList "-L going -f /dev/null new-session -d -s after `"sleep 60`"" `
            -NoNewWindow -PassThru -RedirectStandardOutput (Join-Path $work "going.txt") -RedirectStandardError $err
        $null = $p.Handle
        if (-not $p.WaitForExit(20000)) { $p.Kill() }
        $said = (Get-Content $err -Raw)
        if ($p.ExitCode -ne 0 -or $said) { $bad++; Write-Host "round ${round}: exit $($p.ExitCode): $said" }
        & $tmux -L going kill-server 2>$null
        Start-Sleep -Seconds 2
    }
    $env:COMSPEC = $comspec; $env:PATH = $path
    Check ($bad -eq 0) "a command right after kill-server starts a new server ($bad of 8 did not)"
} else { Write-Host "NOTE no Git sh here: the kill-server check is not run" }
Write-Host "checks that failed: $script:failed"
