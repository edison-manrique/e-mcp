$ErrorActionPreference = "Continue"
$exe = Join-Path $PSScriptRoot "..\zig-out\bin\mcp-runner.exe"
$script:pass = 0
$script:fail = 0

function Invoke-Runner {
    param([string[]]$Lines, [int]$TimeoutSec = 120)
    $payload = ($Lines -join "`n") + "`n"
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $exe
    $psi.RedirectStandardInput = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.UseShellExecute = $false
    $psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8
    $psi.StandardErrorEncoding = [System.Text.Encoding]::UTF8
    $p = [System.Diagnostics.Process]::Start($psi)
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($payload)
    $p.StandardInput.BaseStream.Write($bytes, 0, $bytes.Length)
    $p.StandardInput.BaseStream.Flush()
    $p.StandardInput.Close()
    if (-not $p.WaitForExit($TimeoutSec * 1000)) {
        $p.Kill()
        return @{ Timeout = $true; Out = ""; Err = "" }
    }
    $out = $p.StandardOutput.ReadToEnd()
    $err = $p.StandardError.ReadToEnd()
    return @{ Timeout = $false; Out = $out; Err = $err; Exit = $p.ExitCode }
}

function Parse-Lines { param([string]$Out)
    $Out -split "`n" | Where-Object { $_.Trim().Length -gt 0 } | ForEach-Object {
        try { $_ | ConvertFrom-Json } catch { $_ }
    }
}

function Call-Tool {
    param([string]$ToolName, [hashtable]$ToolArgs, [int]$Id = 1, [int]$TimeoutSec = 120)
    $req = @{ jsonrpc = "2.0"; id = $Id; method = "tools/call"; params = @{ name = $ToolName; arguments = $ToolArgs } }
    $json = ($req | ConvertTo-Json -Depth 20 -Compress)
    $r = Invoke-Runner -Lines @($json) -TimeoutSec $TimeoutSec
    $parsed = Parse-Lines $r.Out
    return @{ Raw = $r; Resp = $parsed }
}

function Assert {
    param([string]$Name, [bool]$Cond, [string]$Detail = "")
    if ($Cond) { $script:pass++; Write-Host "  [PASS] $Name" -ForegroundColor Green }
    else { $script:fail++; Write-Host "  [FAIL] $Name  $Detail" -ForegroundColor Red }
}

function Tool-Text { param($Call)
    try {
        $resp = $Call.Resp | Select-Object -First 1
        return $resp.result.content[0].text
    } catch { return "<no-text>" }
}

function Tool-IsError { param($Call)
    try {
        $resp = $Call.Resp | Select-Object -First 1
        return [bool]$resp.result.isError
    } catch { return $false }
}

Write-Host "`n=== 1. LENGUAJES (via MCP run_code) ===" -ForegroundColor Cyan

$t = Call-Tool "run_code" @{ code = 'fn main(){ println!("hola"); }'; lang = "rust" }
$o = Tool-Text $t
Assert "rust hola" ($o -match '"stdout":"hola' -and $o -match '"exit":0') "got: $o"

$t = Call-Tool "run_code" @{ code = 'const std = @import("std"); pub fn main() !void { std.debug.print("hi {d}\n", .{2+2}); }'; lang = "zig" }
$o = Tool-Text $t
Assert "zig hi (stderr)" ($o -match 'hi 4' -and $o -match '"exit":0') "got: $o"

$t = Call-Tool "run_code" @{ code = 'print("py", 2+2)'; lang = "python" }
$o = Tool-Text $t
Assert "python" ($o -match '"stdout":"py 4' -and $o -match '"exit":0') "got: $o"

$t = Call-Tool "run_code" @{ code = 'console.log("js", 2+2);'; lang = "js" }
$o = Tool-Text $t
Assert "javascript" ($o -match '"stdout":"js 4' -and $o -match '"exit":0') "got: $o"

$t = Call-Tool "run_code" @{ code = 'const x: number = 2+2; console.log("ts", x);'; lang = "ts" }
$o = Tool-Text $t
Assert "typescript" ($o -match '"stdout":"ts 4' -and $o -match '"exit":0') "got: $o"

$t = Call-Tool "run_code" @{ code = '#include <stdio.h>
int main(){ printf("c %d\n", 2+2); return 0; }'; lang = "c" }
$o = Tool-Text $t
Assert "c" ($o -match '"stdout":"c 4' -and $o -match '"exit":0') "got: $o"

$t = Call-Tool "run_code" @{ code = '#include <iostream>
int main(){ std::cout << "cpp " << 2+2 << "\n"; return 0; }'; lang = "cpp" }
$o = Tool-Text $t
Assert "cpp" ($o -match '"stdout":"cpp 4' -and $o -match '"exit":0') "got: $o"

Write-Host "`n=== 2. STDOUT / STDERR / EXIT CODE ===" -ForegroundColor Cyan

$t = Call-Tool "run_code" @{ code = 'fn main(){ eprintln!("err line"); std::process::exit(3); }'; lang = "rust" }
$o = Tool-Text $t
Assert "exit code 3" ($o -match '"exit":3') "got: $o"
Assert "stderr captured" ($o -match 'err line') "got: $o"

$t = Call-Tool "run_code" @{ code = 'fn main(){ println!("out"); eprintln!("err"); }'; lang = "rust" }
$o = Tool-Text $t
Assert "both streams" ($o -match '"stdout":"out\\n"' -and $o -match '"stderr":"err\\n"') "got: $o"

Write-Host "`n=== 3. ERRORES DE COMPILACION ===" -ForegroundColor Cyan
$t = Call-Tool "run_code" @{ code = 'fn main(){ let x = ; }'; lang = "rust" }
$o = Tool-Text $t
Assert "compile error rust" ($o -match '"exit":-1' -and $o -match 'error') "got: $o"

$t = Call-Tool "run_code" @{ code = 'int main( { }'; lang = "c" }
$o = Tool-Text $t
Assert "compile error c" ($o -match '"exit":-1') "got: $o"

Write-Host "`n=== 4. TIMEOUT ===" -ForegroundColor Cyan
$sw = [System.Diagnostics.Stopwatch]::StartNew()
$t = Call-Tool "run_code" @{ code = 'fn main(){ loop { std::hint::black_box(1); } }'; lang = "rust"; timeout_ms = 2000 } -TimeoutSec 60
$sw.Stop()
$o = Tool-Text $t
Assert "timeout kills hung process" ($o -match 'run error|Terminated|timeout') "got: $o (elapsed $($sw.Elapsed.TotalSeconds)s)"
Assert "timeout under 20s" ($sw.Elapsed.TotalSeconds -lt 20) "elapsed $($sw.Elapsed.TotalSeconds)s"

Write-Host "`n=== 5. MAX_BYTES ===" -ForegroundColor Cyan
$big = 'fn main(){ for _ in 0..10000 { println!("abcdefghij"); } }'
$t = Call-Tool "run_code" @{ code = $big; lang = "rust"; max_bytes = 50 }
$o = Tool-Text $t
try { $j = $o | ConvertFrom-Json; $len = $j.stdout.Length } catch { $len = -1 }
Assert "max_bytes truncates" ($len -le 50 -and $len -gt 0) "len=$len"

Write-Host "`n=== 6. FILE PARAM ===" -ForegroundColor Cyan
$dir = "C:\Users\LENOVO\AppData\Local\Temp\opencode\runner-tests"
New-Item -ItemType Directory -Force -Path $dir | Out-Null
Set-Content -Path "$dir\hello.py" -Value 'print("from-file-py")' -NoNewline -Encoding ascii
$t = Call-Tool "run_code" @{ file = "$dir\hello.py" }
$o = Tool-Text $t
Assert "file + infer py" ($o -match 'from-file-py') "got: $o"

Set-Content -Path "$dir\hello.rs" -Value 'fn main(){ println!("from-file-rs"); }' -NoNewline -Encoding ascii
$t = Call-Tool "run_code" @{ file = "$dir\hello.rs" }
$o = Tool-Text $t
Assert "file + infer rs" ($o -match 'from-file-rs') "got: $o"

$t = Call-Tool "run_code" @{ file = "$dir\no-existe.py" }
$o = Tool-Text $t
Assert "file missing -> isError" ((Tool-IsError $t) -and $o -match 'FileNotFound|NotFound') "got: $o"

Write-Host "`n=== 7. VALIDACION / ERRORES ===" -ForegroundColor Cyan
$t = Call-Tool "run_code" @{}
Assert "no code/file -> isError" ((Tool-IsError $t) -and ((Tool-Text $t) -match 'obligatorio')) "got: $(Tool-Text $t)"

$t = Call-Tool "run_code" @{ code = 'x'; lang = "cobol" }
$o = Tool-Text $t
Assert "unsupported lang" ($o -match 'unsupported lang') "got: $o"

$t = Call-Tool "tool_inexistente" @{}
Assert "unknown tool -> isError" ((Tool-IsError $t) -and ((Tool-Text $t) -match 'desconocida')) "got: $(Tool-Text $t)"

Write-Host "`n=== 8. PROTOCOLO (framing/ids) ===" -ForegroundColor Cyan
$calls = @(
  '{"jsonrpc":"2.0","id":"str-id","method":"ping"}',
  '{"jsonrpc":"2.0","id":99,"method":"metodo/inexistente"}',
  'esto no es json',
  '{"jsonrpc":"2.0","id":100,"method":"initialize"}'
)
$r = Invoke-Runner -Lines $calls -TimeoutSec 30
$pl = Parse-Lines $r.Out
Assert "4 respuestas" ($pl.Count -eq 4) "count=$($pl.Count) out=$($r.Out)"
Assert "id string echo" ($r.Out -match '"id":"str-id"') "out=$($r.Out)"
Assert "method not found -32601" ($r.Out -match '\-32601') "out=$($r.Out)"

Write-Host "`n=== 9. JSON MULTILINEA / BRACES EN STRINGS ===" -ForegroundColor Cyan
$pretty = @(
  '{',
  '  "jsonrpc": "2.0",',
  '  "id": 7,',
  '  "method": "tools/call",',
  '  "params": { "name": "runner_help", "arguments": {} }',
  '}'
)
$r = Invoke-Runner -Lines $pretty -TimeoutSec 30
Assert "pretty JSON multilinea" ($r.Out -match '"id":7' -and $r.Out -match 'mcp-runner') "out=$($r.Out)"

$t = Call-Tool "run_code" @{ code = 'fn main(){ println!("{{{}}}", 42); }'; lang = "rust" }
$o = Tool-Text $t
Assert "braces en string rust" ($o -match '42') "got: $o"

Write-Host "`n=== 10. UNICODE / ESCAPES ===" -ForegroundColor Cyan
$u = [string]([char]0x00f1) + [string]([char]0x00e1) + [string]([char]0x4e2d) + [string]([char]0x6587) + [string]([char]0xd83d) + [string]([char]0xde00)
$code = 'fn main(){ println!("' + $u + ' quoted"); }'
$t = Call-Tool "run_code" @{ code = $code; lang = "rust" }
$o = Tool-Text $t
Assert "unicode out (ascii-safe)" ($o -match 'quoted' -and $o -match '"exit":0') "got: $o"

$t = Call-Tool "run_code" @{ code = 'fn main(){ println!("tab\there"); }'; lang = "rust" }
$o = Tool-Text $t
Assert "tab escape in output" ($o -match 'tab\\there') "got: $o"

Write-Host "`n=== 11. RAMDISK CUSTOM ===" -ForegroundColor Cyan
$custom = "R:\runner_custom"
New-Item -ItemType Directory -Force -Path $custom | Out-Null
$t = Call-Tool "run_code" @{ code = 'fn main(){ println!("custom"); }'; lang = "rust"; ramdisk = $custom }
$o = Tool-Text $t
Assert "ramdisk custom" ($o -match 'custom' -and $o -match '"exit":0') "got: $o"

Write-Host "`n=== 12. MULTIPLES RUNS + CONCURRENCIA ===" -ForegroundColor Cyan
$reqs = @()
for ($i = 0; $i -lt 5; $i++) {
  $reqs += (@{ jsonrpc = "2.0"; id = $i; method = "tools/call"; params = @{ name = "run_code"; arguments = @{ code = "fn main(){ println!($i); }"; lang = "rust" } } } | ConvertTo-Json -Depth 10 -Compress)
}
$r = Invoke-Runner -Lines $reqs -TimeoutSec 180
$cnt = ($r.Out -split "`n" | Where-Object { $_.Trim().Length -gt 0 }).Count
Assert "5 runs secuenciales" ($cnt -eq 5) "count=$cnt"

Write-Host "`n=== RESUMEN ===" -ForegroundColor Cyan
Write-Host "PASS: $script:pass  FAIL: $script:fail" -ForegroundColor $(if ($script:fail -eq 0) { "Green" } else { "Red" })
