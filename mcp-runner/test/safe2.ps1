$ErrorActionPreference = "Continue"
$exe = Join-Path $PSScriptRoot "..\zig-out\bin\mcp-runner.exe"

function Safe-Run {
    param([string]$Json, [int]$KillAfterSec = 12)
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
    $exited = $p.WaitForExit($KillAfterSec * 1000)
    $sw.Stop()
    if ($exited) {
        $out = $p.StandardOutput.ReadToEnd()
        return "EXITED sec=$([math]::Round($sw.Elapsed.TotalSeconds,2)) out=$out"
    } else {
        & taskkill /PID $p.Id /T /F 2>&1 | Out-Null
        try { $p.Kill() } catch {}
        return "HUNG (>$KillAfterSec s) killed"
    }
}
function Try-Case {
    param([string]$Label, [string]$Code, [string]$Lang, [int]$TimeoutMs = 2000)
    $req = @{ jsonrpc = "2.0"; id = 1; method = "tools/call"; params = @{ name = "run_code"; arguments = @{ code = $Code; lang = $Lang; timeout_ms = $TimeoutMs } } }
    $json = $req | ConvertTo-Json -Depth 10 -Compress
    Write-Host "== $Label (timeout_ms=$TimeoutMs) =="
    Write-Host ("  " + (Safe-Run $json 12))
}

Try-Case "python sleep(10) sin salida" 'import time
time.sleep(10)' "python" 2000

Try-Case "python print + sleep(10)" 'import time
print("start", flush=True)
time.sleep(10)' "python" 2000

Try-Case "js busy loop" 'while(true){}' "js" 2000

Try-Case "rust sleep(10)" 'fn main(){ std::thread::sleep(std::time::Duration::from_secs(10)); }' "rust" 2000
