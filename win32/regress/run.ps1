# Run the tests of the Windows layer and the scripts in scripts\ against one
# build: a directory with tmux.exe and the *-test.exe that win32/build.sh made.
#
#	powershell -ExecutionPolicy Bypass -File win32\regress\run.ps1 build-x86_64
#
# Works with Windows PowerShell 5.1 and PowerShell 7. Exits 1 if anything
# failed.
param([Parameter(Mandatory = $true)][string]$Dir)

$Dir = (Resolve-Path $Dir).Path
$env:TMUX_EXE = Join-Path $Dir "tmux.exe"
$failed = 0
$base = if ($env:RUNNER_TEMP) { $env:RUNNER_TEMP } else { $env:TEMP }
$ps = (Get-Process -Id $PID).Path

if (-not (Test-Path $env:TMUX_EXE)) { Write-Host "no tmux.exe in $Dir"; exit 1 }
& $env:TMUX_EXE -V
if ($LASTEXITCODE -ne 0) { Write-Host "tmux -V exited $LASTEXITCODE"; exit 1 }
$tests = @(Get-ChildItem (Join-Path $Dir "*-test.exe") -ErrorAction SilentlyContinue | Sort-Object Name)
if ($tests.Count -eq 0) { Write-Host "no *-test.exe in $Dir"; exit 1 }
foreach ($exe in $tests) {
    Write-Host "===== $($exe.Name)"
    $out = Join-Path $base "$($exe.BaseName).txt"
    $p = Start-Process -FilePath $exe.FullName -NoNewWindow -PassThru `
        -RedirectStandardOutput $out -WorkingDirectory $base
    $null = $p.Handle
    if (-not $p.WaitForExit(120000)) {
        $p.Kill(); Get-Content $out; Write-Host "===== $($exe.Name): TIMEOUT after 120 s"
        $failed++; continue
    }
    Get-Content $out
    Write-Host "===== $($exe.Name): exit $($p.ExitCode)"
    if ($p.ExitCode -ne 0) { $failed++ }
}
foreach ($s in Get-ChildItem (Join-Path $PSScriptRoot "scripts\*.ps1") | Sort-Object Name) {
    Write-Host "===== $($s.Name)"
    $out = Join-Path $base "$($s.BaseName).txt"
    $p = Start-Process -FilePath $ps -NoNewWindow -PassThru -RedirectStandardOutput $out `
        -ArgumentList "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", "`"$($s.FullName)`""
    $null = $p.Handle
    if (-not $p.WaitForExit(300000)) {
        $p.Kill(); Get-Content $out; Write-Host "===== $($s.Name): TIMEOUT after 300 s"
        $failed++; continue
    }
    $text = Get-Content $out
    $text
    $last = $text | Select-String -Pattern "^checks that failed: (\d+)" | Select-Object -Last 1
    if (-not $last) { Write-Host "===== $($s.Name): did not finish"; $failed++ }
    elseif ([int]$last.Matches[0].Groups[1].Value -ne 0) { $failed++ }
}
Get-Process tmux -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $env:TMUX_EXE } |
    Stop-Process -Force -ErrorAction SilentlyContinue
Write-Host "tests and scripts that failed: $failed"
if ($failed -ne 0) { exit 1 }
exit 0
