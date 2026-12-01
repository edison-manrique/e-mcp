# Benchmarks de velocidad para mcp-ml. Ejecutar desde mcp-ml/: powershell -ExecutionPolicy Bypass -File .\tests\perf.ps1
$M = Join-Path (Split-Path -Parent $PSScriptRoot) "zig-out\bin\mcp-ml.exe"
$tmp = "$env:TEMP\opencode"
New-Item -ItemType Directory -Force -Path $tmp | Out-Null

$py = "import random; lines=[f'{random.random()*10},{2.5*x*x-1.5*x+0.5}' for x in [random.random()*10 for _ in range(1000)]]; open(r'$tmp/big.csv','w').write(chr(10).join(lines))"
python -c $py
$py2 = "import random; open(r'$tmp/bigmat.csv','w').write(chr(10).join(','.join(str(random.random()) for _ in range(20)) for _ in range(200)))"
python -c $py2

function Bench($name, $args) {
    $t = Measure-Command { & $M @args | Out-Null }
    Write-Host ("{0,-12} {1,8:N2} ms" -f $name, $t.TotalMilliseconds)
}

Bench "sindy-1k" @("--sindy","--data","$tmp\big.csv")
Bench "svd-200x20" @("--svd","--data","$tmp\bigmat.csv")
Bench "chaos" @("--chaos")
Write-Host "OK"