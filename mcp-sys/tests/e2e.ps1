# Pruebas end-to-end de la CLI `sys` (Windows).
# Uso:  powershell -NoProfile -ExecutionPolicy Bypass -File tests/e2e.ps1 [-Bin RUTA]
# Salida: líneas PASS/FAIL y resumen; exit 0 si todo pasa, 1 si algo falla.
#
# Lecciones aprendidas (evitar falsos fallos y cuelgues del propio test):
#  - consola/lectura en UTF-8 (el binario emite UTF-8; PS 5.1 usa CP-850).
#  - cada llamada con WATCHDOG (WaitForExit(ms)): si el tool se cuelga,
#    el test FALLA en vez de colgarse (esto nos pasó con el bug de timeout).
#  - variables con nombre propio (nada de $p, que en PS choca con $P).
#  - recorrido de descendientes a prueba de ciclos ($seen).
#  - limpieza final (pings huérfanos y jobs).

param([string]$Bin = "")

$ErrorActionPreference = 'Continue'
[Console]::OutputEncoding = [Text.Encoding]::UTF8

if([string]::IsNullOrEmpty($Bin)){
  $Bin = Join-Path (Split-Path -Parent $PSScriptRoot) 'zig-out\bin\sys.exe'
}
if(-not (Test-Path $Bin)){ Write-Host "No existe el binario: $Bin"; exit 2 }
$S = (Resolve-Path $Bin).Path

$sbx = Join-Path $env:TEMP 'sys-e2e'
Remove-Item $sbx -Recurse -Force -ErrorAction SilentlyContinue
New-Item -ItemType Directory -Force -Path $sbx | Out-Null

# Tool: base temporal y auditoria deterministas DENTRO del sandbox (asi
# `job list` no ve jobs de otras corridas y el log de auditoria cae aqui).
$env:SYS_TMPDIR = $sbx
$env:SYS_AUDIT = "1"

$script:Np = 0
$script:Nf = 0
function Ok($nombre, $cond, $detalle = ""){
  if($cond){ $script:Np++; "PASS  $nombre" }
  else { $script:Nf++; "FAIL  $nombre  << $detalle >>" }
}

function Quote($s){ if($s -match '[\s"]'){ return '"' + ($s -replace '"','\"') + '"' } return $s }

# Ejecuta el binario con watchdog y stdin opcional (bytes crudos).
# Devuelve {code,out}. Escribir por BaseStream evita depender de la
# encoding de stdin (PS 5.1/.NET 4.x no tiene StandardInputEncoding).
function RunLimite {
  param([int]$ms, [string[]]$a, [byte[]]$entrada = $null)
  $psi = New-Object Diagnostics.ProcessStartInfo
  $psi.FileName = $S
  $psi.UseShellExecute = $false
  $psi.RedirectStandardOutput = $true
  $psi.RedirectStandardError = $true
  $psi.StandardOutputEncoding = New-Object Text.UTF8Encoding($false)
  $psi.StandardErrorEncoding = New-Object Text.UTF8Encoding($false)
  $psi.Arguments = (($a | ForEach-Object { Quote $_ }) -join ' ')
  if($entrada -ne $null){ $psi.RedirectStandardInput = $true }
  $pr = [Diagnostics.Process]::Start($psi)
  $tOut = $pr.StandardOutput.ReadToEndAsync()
  $tErr = $pr.StandardError.ReadToEndAsync()
  if($entrada -ne $null){
    $pr.StandardInput.BaseStream.Write($entrada, 0, $entrada.Length)
    $pr.StandardInput.BaseStream.Flush()
    $pr.StandardInput.Close()
  }
  if(-not $pr.WaitForExit($ms)){ try { $pr.Kill() } catch {}; return [pscustomobject]@{ code = 124; out = '<WATCHDOG-TIMEOUT>' } }
  $out = $tOut.Result
  if($tErr.Result){ $out = $out + $tErr.Result }
  return [pscustomobject]@{ code = $pr.ExitCode; out = $out }
}
function RunJson { param([string[]]$a) (RunLimite 20000 $a).out | ConvertFrom-Json }
function BytesUtf8($s){ return [Text.Encoding]::UTF8.GetByteCount($s) }
function Pings { return @(Get-Process ping -ErrorAction SilentlyContinue).Count }
function LimpiaPing { Get-Process ping -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue }
function Descendientes($raiz){
  $todos = @(Get-CimInstance Win32_Process -ErrorAction SilentlyContinue | Select-Object ProcessId,ParentProcessId,Name)
  $vistos = @{}; $res = @(); $cola = New-Object System.Collections.Queue
  $cola.Enqueue([int]$raiz)
  while($cola.Count -gt 0){
    $pad = [int]$cola.Dequeue()
    if($vistos.ContainsKey($pad)){ continue }
    $vistos[$pad] = $true
    foreach($k in $todos){
      $kp = [int]$k.ProcessId
      if([int]$k.ParentProcessId -eq $pad -and -not $vistos.ContainsKey($kp)){ $res += $k; $cola.Enqueue($kp) }
    }
  }
  return $res
}

"=== e2e sys  ($S) ==="

"--- encoding / decodificación ---"
$o = RunJson @('--exec','arp -a','--encoding','oem')
Ok "encoding=oem (arp)" ($o.encoding -eq 'oem' -and $o.exit -eq 0) "enc=$($o.encoding) exit=$($o.exit)"
$o = RunJson @('--exec','echo hola & arp -a 1>&2')
Ok "encoding=mixed (stdout utf8 + stderr oem)" ($o.encoding -eq 'mixed') "enc=$($o.encoding)"
$o = RunJson @('--exec','arp -a','--base64')
$dec = $null; try { $dec = [Convert]::FromBase64String($o.stdout) } catch {}
Ok "base64 devuelve bytes crudos decodificables" ($o.encoding -eq 'base64' -and $dec -ne $null) "enc=$($o.encoding)"

"--- recorte (no aborto) ---"
$o = RunJson @('--exec','tasklist','--max','512')
Ok "trunca por max_bytes sin abortar" ($o.truncated -eq $true -and (BytesUtf8 $o.stdout) -le 512) "trunc=$($o.truncated) bytes=$(BytesUtf8 $o.stdout)"

"--- timeout es deadline absoluto (no inactividad) ---"
LimpiaPing
$sw = [Diagnostics.Stopwatch]::StartNew()
$o = RunJson @('--exec','ping -n 600 127.0.0.1','--timeout','1200')
$sw.Stop()
Ok "ping -n 600 --timeout 1200 corta en <3s" ($o.timed_out -eq $true -and $sw.ElapsedMilliseconds -lt 3000) "ms=$($sw.ElapsedMilliseconds) timed_out=$($o.timed_out)"
Start-Sleep -Milliseconds 800
Ok "timeout no deja ping huérfano" ((Pings) -eq 0) "ping=$(Pings)"
LimpiaPing

"--- denylist por palabra ---"
Ok "git add . permitido"        (-not ((RunLimite 20000 @('--exec','git add .')).out -match 'destructivo'))
Ok "echo add 1 permitido"       (-not ((RunLimite 20000 @('--exec','echo add 1')).out -match 'destructivo'))
Ok "del /s bloqueado"           (    (RunLimite 20000 @('--exec','del /s /q C:\no_xyz')).out -match 'destructivo')
Ok "format bloqueado"           (    (RunLimite 20000 @('--exec','format c:')).out -match 'destructivo')
Ok "dd if= bloqueado"           (    (RunLimite 20000 @('--exec','dd if=/dev/zero of=x')).out -match 'destructivo')

"--- stdin / BOM ---"
$r = RunLimite 20000 @('--exec','-') ([byte[]](0xEF,0xBB,0xBF) + [Text.Encoding]::UTF8.GetBytes("echo desde stdin"))
$j = try { $r.out | ConvertFrom-Json } catch { $null }
Ok "--exec - con BOM de stdin funciona" ($j -and $j.exit -eq 0 -and $j.stdout -match 'desde stdin') "out=$($r.out.Trim())"

"--- edit exacto y difuso (indent + CRLF intactos) ---"
[IO.File]::WriteAllBytes("$sbx\e.txt", [Text.Encoding]::ASCII.GetBytes("a`r`n    z=10`r`nb`r`n"))
RunLimite 20000 @('--edit',"$sbx\e.txt",'--old','z = 10','--new','z=20') | Out-Null
$hex = ((([IO.File]::ReadAllBytes("$sbx\e.txt")) | ForEach-Object { $_.ToString('x2') }) -join ' ')
Ok "edit difuso conserva indent+CRLF" ($hex -eq '61 0d 0a 20 20 20 20 7a 3d 32 30 0d 0a 62 0d 0a') "hex=$hex"

"--- auditoría ---"
$log = Join-Path $sbx 'sys-audit.log'
RunLimite 20000 @('--exec','echo e2e_audit_marca') | Out-Null
$jA = $null
if(Test-Path $log){ $jA = Get-Content $log -Tail 1 | ConvertFrom-Json }
Ok "sys-audit.log registra el cmd" ($jA -and $jA.cmd -match 'e2e_audit_marca' -and ($jA.PSObject.Properties.Name -contains 'ms')) "line=$($jA | ConvertTo-Json -Compress)"

"--- job: start/poll/kill árbol ---"
$j = RunJson @('--job','start','--exec','cmd /c ping -n 40 127.0.0.1 > nul')
Start-Sleep -Milliseconds 900
$desc = @(Descendientes $j.pid)
Ok "job start expone pid y crea descendientes" ($j.pid -gt 0 -and $desc.Count -ge 1) "pid=$($j.pid) hijos=$($desc.Count)"
RunLimite 20000 @('--job','kill','--job-id',$j.job) | Out-Null
Start-Sleep -Milliseconds 1000
Ok "job kill mata el árbol" (@(Descendientes $j.pid).Count -eq 0) "quedan=$(@(Descendientes $j.pid).Count)"
RunLimite 20000 @('--job','forget','--job-id',$j.job) | Out-Null

"--- esquema / protocolo ---"
$req = @(
 '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}',
 '{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}}'
) -join "`n"
$rs = RunLimite 20000 @() ([Text.Encoding]::UTF8.GetBytes($req))
$lineas = @($rs.out.Trim() -split "`r?`n" | Where-Object { $_.Trim() })
$inicial = $lineas[0] | ConvertFrom-Json
$tlist = $lineas[1] | ConvertFrom-Json
Ok "initialize -> sys version" ($inicial.result.serverInfo.version -match '^\d+\.\d+\.\d+$') "v=$($inicial.result.serverInfo.version)"
Ok "tools/list = 9 herramientas" (@($tlist.result.tools).Count -eq 9) "n=$(@($tlist.result.tools).Count)"

"--- determinismo ---"
$a1 = (RunJson @('--exec','echo determinista')).stdout
$a2 = (RunJson @('--exec','echo determinista')).stdout
Ok "3 ejecuciones idénticas" ($a1 -eq $a2 -and $a2 -eq (RunJson @('--exec','echo determinista')).stdout) "[$a1][$a2]"

"--- limpieza ---"
$jlist = (RunLimite 20000 @('--job','list')).out | ConvertFrom-Json
foreach($it in @($jlist.jobs)){ RunLimite 20000 @('--job','forget','--job-id',$it.job) | Out-Null }
LimpiaPing

""
"=== RESUMEN: PASS=$script:Np  FAIL=$script:Nf ==="
if($script:Nf -gt 0){ exit 1 } else { exit 0 }
