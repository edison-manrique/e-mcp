# Smoke tests para mcp-ml (CLI). Ejecutar desde mcp-ml/:  powershell -ExecutionPolicy Bypass -File .\tests\usecases.ps1
$ErrorActionPreference = "Stop"
$M = Join-Path (Split-Path -Parent $PSScriptRoot) "zig-out\bin\mcp-ml.exe"
$pass = 0; $fail = 0

function Check($name, $script, $expect) {
    $out = Invoke-Expression $script 2>&1
    $txt = ($out | Out-String)
    if ($txt -match $expect) {
        Write-Host "PASS: $name" -ForegroundColor Green
        $script:pass++
    } else {
        Write-Host "FAIL: $name" -ForegroundColor Red
        Write-Host "  output: $txt"
        Write-Host "  expect: $expect"
        $script:fail++
    }
}

$tmp = "$env:TEMP\opencode"
New-Item -ItemType Directory -Force -Path $tmp | Out-Null
"1,3`n2,5`n3,7`n4,9`n5,11`n6,13" | Out-File -Encoding ascii "$tmp\lin.csv"
"1,2`n3,4`n5,6" | Out-File -Encoding ascii "$tmp\mat.csv"
"0,1`n1,2" | Out-File -Encoding ascii "$tmp\koop.csv"
"0.1,0.0998,0.1987,0.2955,0.3894,0.4794,0.5646,0.6442,0.7174,0.7833`n0.0,0.0998,0.1987,0.2955,0.3894,0.4794,0.5646,0.6442,0.7174,0.7833`n0.2,0.1987,0.1951,0.2836,0.3698,0.4531,0.5323,0.6069,0.6762,0.7398" | Out-File -Encoding ascii "$tmp\pde.csv"
"0.1,0.0998,0.1987,0.2955,0.3894,0.4794,0.5646,0.6442,0.7174,0.7833`n0.0,0.0998,0.1987,0.2955,0.3894,0.4794,0.5646,0.6442,0.7174,0.7833" | Out-File -Encoding ascii "$tmp\dmd.csv"
# Lineal con ruido gaussiano ~5%: el default id,sqr debe seguir recuperando 2x.
$inv = [System.Globalization.CultureInfo]::InvariantCulture
$rng = [System.Random]::new(42)
$lines = for ($i = 0; $i -lt 200; $i++) {
    $x = -2.0 + 4.0 * $i / 199.0
    $y = -2.0 * $x + ($rng.NextDouble() - 0.5) * 0.5
    [string]::Format($inv, "{0},{1}", $x, $y)
}
$lines | Out-File -Encoding ascii "$tmp\lin_noise.csv"
# Trayectoria armonica con ruido ~2%: t, x0=sin(t)+n, x1=cos(t)+n.
$trng = [System.Random]::new(7)
$rows = for ($i = 0; $i -lt 400; $i++) {
    $t = $i * 0.01
    $x0 = [Math]::Sin($t) + ($trng.NextDouble() - 0.5) * 0.04
    $x1 = [Math]::Cos($t) + ($trng.NextDouble() - 0.5) * 0.04
    [string]::Format($inv, "{0},{1},{2}", $t, $x0, $x1)
}
$rows | Out-File -Encoding ascii "$tmp\traj.csv"
& $M --sindy --data "$tmp\lin.csv" --save "$tmp\model.json" | Out-Null
& $M --sindy-dynamical --data "$tmp\traj.csv" --window-half 10 --save "$tmp\model_dyn.json" | Out-Null

Check "chaos" "& '$M' --chaos" "lambda"
Check "sindy" "& '$M' --sindy --data '$tmp\lin.csv'" "2.0000"
Check "sindy-ruido" "& '$M' --sindy --data '$tmp\lin_noise.csv'" '"active":2'
Check "sindy-dynamical" "& '$M' --sindy-dynamical --data '$tmp\traj.csv' --window-half 10" 'x1'
Check "sindy-load-x0" "& '$M' --sindy-load '$tmp\model.json' --x0 '1.0'" "predictions"
Check "sindy-load-data" "& '$M' --sindy-load '$tmp\model_dyn.json' --x0 '1,0'" '"dim":2'
Check "svd" "& '$M' --svd --data '$tmp\mat.csv'" "singular_values"
Check "sequence" "& '$M' --sequence --values '0,1,4,9,16,25'" "next"
Check "pinv" "& '$M' --pinv --data '$tmp\mat.csv'" "rows"
Check "koopman" "& '$M' --koopman --data '$tmp\koop.csv'" "lifted_dim"
Check "koopman_predict" "& '$M' --koopman-predict --data '$tmp\koop.csv' --steps 3" "trajectory"
Check "pdefind" "& '$M' --pdefind --data '$tmp\pde.csv' --dt 0.1 --dx 0.5" "equation"
Check "help" "& '$M' --help" "mcp-ml"
Check "help-topic" "& '$M' --help-topic ops" "sindy_load_predict"
Check "model_load" "& '$M' --model-load '$tmp\model.json'" "formula"

Write-Host ""
Write-Host "PASS=$pass FAIL=$fail"
if ($fail -gt 0) { exit 1 }