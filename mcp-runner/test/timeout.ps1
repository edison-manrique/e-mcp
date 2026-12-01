$ErrorActionPreference = "Continue"
$exe = Join-Path $PSScriptRoot "..\zig-out\bin\mcp-runner.exe"

function Run-One {
    param([string]$Json, [int]$TimeoutSec = 60)
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $exe
    $psi.RedirectStandardInput = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.UseShellExecute = $false
    $p = [System.Diagnostics.Process]::Start($psi)
    $p.StandardInput.Write($Json + "`n")
    $p.StandardInput.Close()
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $exited = $p.WaitForExit($TimeoutSec * 1000)
    $sw.Stop()
    if (-not $exited) {
        $out = $p.StandardOutput.ReadToEnd()
        try { $p.Kill() } catch {}
        return @{ Timeout = $true; Sec = $sw.Elapsed.TotalSeconds; Out = $out }
    }
    $out = $p.StandardOutput.ReadToEnd()
    return @{ Timeout = $false; Sec = $sw.Elapsed.TotalSeconds; Out = $out; Exit = $p.ExitCode }
}

function Tool {
    param([string]$Code, [string]$Lang, [int]$TimeoutMs)
    $args = @{ code = $Code; lang = $Lang }
    if ($TimeoutMs -gt 0) { $args.timeout_ms = $TimeoutMs }
    $req = @{ jsonrpc = "2.0"; id = 1; method = "tools/call"; params = @{ name = "run_code"; arguments = $args } }
    return Run-One ($req | ConvertTo-Json -Depth 10 -Compress) 90
}

Write-Host "== Rust loop timeout_ms=2000 ==" -ForegroundColor Cyan
$r = Tool 'fn main(){ loop { std::hint::black_box(1); } }' "rust" 2000
Write-Host ("  timeout={0} sec={1:N2}" -f $r.Timeout, $r.Sec)
Write-Host ("  out={0}" -f $r.Out)

Write-Host "== Python loop timeout_ms=2000 ==" -ForegroundColor Cyan
$r = Tool 'while True: pass' "python" 2000
Write-Host ("  timeout={0} sec={1:N2}" -f $r.Timeout, $r.Sec)
Write-Host ("  out={0}" -f $r.Out)

Write-Host "== JS loop timeout_ms=2000 ==" -ForegroundColor Cyan
$r = Tool 'while(true){}' "js" 2000
Write-Host ("  timeout={0} sec={1:N2}" -f $r.Timeout, $r.Sec)
Write-Host ("  out={0}" -f $r.Out)

Write-Host "== Zig loop timeout_ms=2000 ==" -ForegroundColor Cyan
$r = Tool 'const std=@import("std"); pub fn main() void { while(true){} }' "zig" 2000
Write-Host ("  timeout={0} sec={1:N2}" -f $r.Timeout, $r.Sec)
Write-Host ("  out={0}" -f $r.Out)

Write-Host "== Rust quick timeout_ms=2000 (should NOT timeout) ==" -ForegroundColor Cyan
$r = Tool 'fn main(){ println!("ok"); }' "rust" 2000
Write-Host ("  timeout={0} sec={1:N2}" -f $r.Timeout, $r.Sec)
Write-Host ("  out={0}" -f $r.Out)

Write-Host "== Rust sleep 3s timeout_ms=2000 ==" -ForegroundColor Cyan
$r = Tool 'fn main(){ std::thread::sleep(std::time::Duration::from_secs(3)); println!("done"); }' "rust" 2000
Write-Host ("  timeout={0} sec={1:N2}" -f $r.Timeout, $r.Sec)
Write-Host ("  out={0}" -f $r.Out)
