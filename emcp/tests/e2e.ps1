# Pruebas end-to-end de `emcp` como CLIENTE MCP real (Windows).
# Uso:  powershell -NoProfile -ExecutionPolicy Bypass -File tests/e2e.ps1 [-Bin RUTA]
# Salida: lineas PASS/FAIL y resumen; exit 0 si todo pasa, 1 si algo falla.
#
# Que cubre (lo que necesita CUALQUIER cliente/IA para usarlo sin sorpresas):
#   - handshake interactivo DE VERDAD: stdin ABIERTO, sin cerrar (asi lo usa una
#     IA); cada lectura lleva WATCHDOG, asi un cuelgue FALLA en vez de colgarnos.
#   - tools/list bien formado (nombre/description/inputSchema, sin duplicados).
#   - todas las herramientas responden sin cuelgues.
#   - llamadas funcionales reales (1 por MCP).
#   - pool: muchas llamadas seguidas (unico camino; EMCP_POOL=0 se ignora).
#   - errores de protocolo (-32700/-32601/-32602) y tool inexistente.
#   - tiempo limite: una llamada lenta se corta y la sesion se recrea.
#   - limpieza: al cerrar no quedan workers huerfanos (Job Object).
#
# Lecciones (evitar falsos fallos y cuelgues del propio test):
#  - NO se cierra stdin: probamos el camino interactivo.
#  - StandardOutputEncoding=UTF8 (el binario emite UTF-8; PS 5.1 usa CP-850).
#  - StandardInput.AutoFlush=$true: si no, la peticion se queda en el buffer.
#  - variables con nombre propio y UNICO: PowerShell las compara sin distinguir
#    mayusculas, asi que $S y $s son la MISMA variable (nos paso: $s = Abre
#    pisaba la ruta del binario y el 2o arranque fallaba). Igual con $p/$P.
#  - los workers de OTRA sesion (p.ej. el editor) no se tocan: solo se comparan
#    los PIDs de workers antes/despues para detectar fugas.

param([string]$Bin = "")

$ErrorActionPreference = 'Continue'
[Console]::OutputEncoding = [Text.Encoding]::UTF8

$raiz = Split-Path -Parent $PSScriptRoot
if([string]::IsNullOrEmpty($Bin)){ $Bin = Join-Path $raiz 'zig-out\bin\emcp.exe' }
if(-not (Test-Path $Bin)){ Write-Host "No existe el binario: $Bin"; exit 2 }
$RUTA_BIN = (Resolve-Path $Bin).Path

$script:Np = 0
$script:Nf = 0
$script:abiertas = New-Object System.Collections.ArrayList
function Ok($nombre, $cond, $detalle = ""){
  if($cond){ $script:Np++; "PASS  $nombre" }
  else { $script:Nf++; "FAIL  $nombre  << $detalle >>" }
}

$NOMBRES_WORKER = @('world-time','math','sys','mcp-crypto','mcp-ml','mcp-runner')
function PidsWorkers(){
  return @(Get-Process -Name $NOMBRES_WORKER -ErrorAction SilentlyContinue |
    ForEach-Object { $_.Id } | Sort-Object)
}

# Abre un emcp. El entorno del hijo se hereda del proceso actual: para
# comprobar que EMCP_POOL=0 se ignora se fija la variable justo antes de
# llamar a Abre() (y se quita despues); asi evitamos tocar EnvironmentVariables.
function Abre {
  $psi = New-Object Diagnostics.ProcessStartInfo
  $psi.FileName = $RUTA_BIN
  $psi.UseShellExecute = $false
  $psi.RedirectStandardInput = $true
  $psi.RedirectStandardOutput = $true
  $psi.RedirectStandardError = $true
  $psi.StandardOutputEncoding = New-Object Text.UTF8Encoding($false)
  $psi.StandardErrorEncoding = New-Object Text.UTF8Encoding($false)
  $pr = [Diagnostics.Process]::Start($psi)
  $pr.StandardInput.AutoFlush = $true
  $tErr = $pr.StandardError.ReadToEndAsync()
  $ses = [pscustomobject]@{ p = $pr; tErr = $tErr; roto = $false }
  [void]$script:abiertas.Add($ses)
  return $ses
}
# Abre con una variable de entorno extra para el hijo (se quita enseguida).
function AbreEnv($nombre, $valor){
  Set-Item -Path ("Env:" + $nombre) -Value $valor
  try { return Abre }
  finally { Remove-Item -Path ("Env:" + $nombre) -ErrorAction SilentlyContinue }
}
function Envia($ses, $json){
  if($ses.roto){ return $false }
  try { $ses.p.StandardInput.WriteLine($json) } catch { $ses.roto = $true; return $false }
  return $true
}
# Lee UNA linea con watchdog. Devuelve $null (y marca roto) si no llega a tiempo.
function Leer($ses, $ms = 8000){
  if($ses.roto){ return $null }
  $t = $ses.p.StandardOutput.ReadLineAsync()
  if(-not $t.Wait($ms)){ $ses.roto = $true; return $null }
  return $t.Result
}
function Rpc($ses, $id, $method, $paramsJson, $ms = 8000){
  $json = '{"jsonrpc":"2.0","id":' + $id + ',"method":"' + $method + '"'
  if($null -ne $paramsJson){ $json += ',"params":' + $paramsJson }
  $json += '}'
  if(-not (Envia $ses $json)){ return $null }
  $l = Leer $ses $ms
  if($null -eq $l){ return $null }
  try { return ($l | ConvertFrom-Json) } catch { return $null }
}
function Llamar($ses, $id, $name, $argsJson = '{}', $ms = 8000){
  return Rpc $ses $id 'tools/call' ('{"name":"' + $name + '","arguments":' + $argsJson + '}') $ms
}
function Texto($r){
  if($null -eq $r -or $null -eq $r.result -or $null -eq $r.result.content){ return "" }
  return (($r.result.content | ForEach-Object { $_.text }) -join '')
}
function Cierra($ses){
  if($null -eq $ses){ return }
  [void]$script:abiertas.Remove($ses)
  try { $ses.p.StandardInput.Close() } catch {}
  try { if(-not $ses.p.WaitForExit(5000)){ $ses.p.Kill() } } catch {}
  try { $ses.p.WaitForExit(5000) | Out-Null } catch {}
}
# Mide `n` llamadas seguidas a `time` (para comparar pool vs efimero).
function MideLlamadas($ses, $n, $desde){
  $id = $desde
  $fallos = 0
  $sw = [Diagnostics.Stopwatch]::StartNew()
  for($i = 0; $i -lt $n; $i++){
    $id++
    $r = Llamar $ses $id 'time' '{"zone":"UTC"}' 6000
    if(-not ($null -ne $r -and $r.id -eq $id -and $null -ne $r.result -and -not $r.result.isError)){ $fallos++ }
    if($null -eq $r){ $ses.roto = $true; break }
  }
  $sw.Stop()
  return [pscustomobject]@{ ms = $sw.Elapsed.TotalMilliseconds; fallos = $fallos }
}

"=== e2e emcp  ($RUTA_BIN) ==="
$pidsBase = PidsWorkers
if($pidsBase.Count -gt 0){ "  (aviso: hay $($pidsBase.Count) workers de otra sesion; solo se vigilan fugas NUEVAS)" }

try {
  "--- CLI: verificacion de integridad ---"
  $v = & $RUTA_BIN --verificar 2>&1 | Out-String
  # El numero de MCPs cambia con el registro: se exige "N/N disponibles".
  Ok "--verificar: todos los MCPs disponibles (exit 0)" (($LASTEXITCODE -eq 0) -and ($v -match '(\d+)/\1 disponibles')) "exit=$LASTEXITCODE"

  "--- handshake interactivo (stdin ABIERTO: uso real de una IA) ---"
  $s = Abre
  $ini = Rpc $s 1 'initialize' '{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"e2e","version":"1"}}'
  Ok "initialize responde sin cerrar stdin" ($null -ne $ini -and $ini.result.serverInfo.name -eq 'emcp') "r=$($null -eq $ini)"
  Ok "initialize: capabilities.tools presente" ($null -ne $ini -and ($ini.result.capabilities.PSObject.Properties.Name -contains 'tools')) ""
  Ok "initialize: version semver" ($null -ne $ini -and $ini.result.serverInfo.version -match '^\d+\.\d+\.\d+$') "v=$($ini.result.serverInfo.version)"
  Ok "initialize: protocolVersion devuelta" ($null -ne $ini -and $ini.result.protocolVersion -match '^\d{4}-') "pv=$($ini.result.protocolVersion)"

  # Notificacion: NO debe responder; el orden de respuestas no debe romperse.
  Envia $s '{"jsonrpc":"2.0","method":"notifications/initialized"}' | Out-Null
  $pong = Rpc $s 2 'ping' '{}'
  Ok "notifications/initialized no rompe el orden (id=2)" ($null -ne $pong -and $pong.id -eq 2) "id=$($pong.id)"

  "--- tools/list ---"
  $tl = Rpc $s 3 'tools/list' '{}'
  $tools = @()
  if($null -ne $tl -and $null -ne $tl.result){ $tools = @($tl.result.tools) }
  # El numero de herramientas depende de los MCPs registrados: se calcula
  # desde mcps/index.json (3 meta-tools + las tools de cada MCP registrado).
  $esperadas = 3
  $nMcp = 0
  $idxPath = Join-Path $raiz 'mcps\index.json'
  if(Test-Path $idxPath){
    $idx = Get-Content $idxPath -Raw | ConvertFrom-Json
    $nMcp = @($idx.mcps).Count
    foreach($m in $idx.mcps){ $esperadas += @($m.tools).Count }
  }
  Ok "tools/list: $esperadas herramientas" ($tools.Count -eq $esperadas) "n=$($tools.Count) esp=$esperadas"
  Ok "todas con nombre valido" (@($tools | Where-Object { -not $_.name -or $_.name -notmatch '^[a-z0-9_]+$' }).Count -eq 0) ""
  Ok "todas con description" (@($tools | Where-Object { -not $_.description }).Count -eq 0) ""
  Ok "todas con inputSchema (type=object)" (@($tools | Where-Object { -not $_.inputSchema -or $_.inputSchema.type -ne 'object' }).Count -eq 0) ""
  Ok "sin nombres duplicados" (@($tools | Group-Object name | Where-Object { $_.Count -gt 1 }).Count -eq 0) ""
  Ok "incluye las 3 meta-tools" (@(@('registrar','desregistrar','registrados') | Where-Object { @($tools.name) -notcontains $_ }).Count -eq 0) ""
  $falta = @(@('time','calc','exec','generar','chaos_lorenz','run_code','ip_geo','blender_estado') | Where-Object { @($tools.name) -notcontains $_ })
  Ok "incluye herramientas de los MCPs registrados" ($falta.Count -eq 0) ($falta -join ',')

  "--- smoke: todas las herramientas responden (sin cuelgues) ---"
  $malos = @()
  $id = 100
  foreach($t in $tools){
    $id++
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $r = Llamar $s $id $t.name '{}' 6000
    $sw.Stop()
    $ok = ($null -ne $r) -and ($r.id -eq $id) -and ($null -eq $r.error) -and ($null -ne $r.result)
    if(-not $ok){ $malos += ("{0}({1:N0}ms)" -f $t.name, $sw.Elapsed.TotalMilliseconds) }
    if($null -eq $r){ break }
  }
  Ok "todas las herramientas responden (respuesta JSON-RPC bien formada)" ($malos.Count -eq 0) ($malos -join ' ')

  "--- llamadas funcionales reales (1 por MCP) ---"
  $func = @(
    @{ n = 'time';         a = '{"zone":"UTC"}';             m = '.' },
    @{ n = 'calc';         a = '{"expr":"2^10+sqrt(16)"}';   m = '1028' },
    @{ n = 'sys';          a = '{"op":"info"}';              m = '.' },
    @{ n = 'entropia';     a = '{}';                         m = '.' },
    @{ n = 'chaos_lorenz'; a = '{}';                         m = '.' },
    @{ n = 'runner_help';  a = '{}';                         m = '.' }
  )
  $id = 200
  foreach($f in $func){
    $id++
    $r = Llamar $s $id $f.n $f.a 10000
    $txt = Texto $r
    $good = ($null -ne $r) -and (-not $r.result.isError) -and ($txt.Length -gt 0) -and ($txt -match $f.m)
    Ok ("llamada " + $f.n) $good ("txt=" + $txt.Substring(0, [Math]::Min(60, $txt.Length)))
  }

  "--- pool: reutilizacion (unico camino de tools/call) ---"
  $pool = MideLlamadas $s 60 300
  Ok "pool: 60 llamadas seguidas sin fallos" ($pool.fallos -eq 0) "fallos=$($pool.fallos)"
  Ok "pool: un solo worker world-time vivo" (@(Get-Process -Name 'world-time' -ErrorAction SilentlyContinue).Count -le 1) ""

  # EMCP_POOL=0 se retiro: el flag se ignora y todo pasa por el pool.
  $s2 = AbreEnv 'EMCP_POOL' '0'
  $null = Rpc $s2 1 'initialize' '{}'
  $rOk = Llamar $s2 500 'calc' '{"expr":"1+1"}'
  Ok "EMCP_POOL=0 (retirado): responde por el pool" (($null -ne $rOk) -and -not $rOk.result.isError) ""
  Cierra $s2

  "--- errores de protocolo ---"
  $e = Rpc $s 501 'metodo_inexistente' '{}'
  Ok "-32601 metodo desconocido" ($null -ne $e -and $e.error.code -eq -32601) "code=$($e.error.code)"
  Envia $s '{esto-no-es-json}' | Out-Null
  $l = Leer $s
  $j = $null
  try { $j = $l | ConvertFrom-Json } catch {}
  Ok "-32700 JSON invalido (id=null)" ($null -ne $j -and $j.error.code -eq -32700 -and $null -eq $j.id) "line=$l"
  $r = Rpc $s 502 'tools/call' '{}'
  Ok "-32602 tools/call sin name" ($null -ne $r -and $r.error.code -eq -32602) "code=$($r.error.code)"
  $r = Rpc $s 503 'tools/call' '{"name":"time","arguments":"x"}'
  Ok "-32602 arguments no-objeto" ($null -ne $r -and $r.error.code -eq -32602) "code=$($r.error.code)"
  $r = Rpc $s 504 'tools/call' '{"name":""}'
  Ok "-32602 name vacio" ($null -ne $r -and $r.error.code -eq -32602) "code=$($r.error.code)"
  $r = Rpc $s 505 'tools/call' $null
  Ok "-32602 sin params" ($null -ne $r -and $r.error.code -eq -32602) "code=$($r.error.code)"
  $r = Llamar $s 506 'no_existe_xyz' '{}'
  Ok "tool inexistente -> isError (no -32601)" ($null -ne $r -and $null -eq $r.error -and $r.result.isError -eq $true) ""

  "--- meta-tool registrados ---"
  $r = Llamar $s 600 'registrados' '{}'
  $txt = Texto $r
  $nListados = @($txt -split "`n" | Where-Object { $_ -match '^\s*- ' }).Count
  Ok "registrados lista los $nMcp MCPs" (($nListados -eq $nMcp) -and ($txt -match 'mcp-time') -and ($txt -match 'mcp-runner')) "n=$nListados esp=$nMcp"

  "--- cierre limpio ---"
  Cierra $s
  Start-Sleep -Milliseconds 800
  $err = ""
  try { $err = $s.tErr.Result } catch {}
  Ok "stderr del servidor limpio" ($err.Trim().Length -eq 0) ("err=" + $err.Trim())

  "--- tiempo limite: deadline absoluto (sin cuelgue) ---"
  $st = AbreEnv 'EMCP_TIMEOUT_MS' '1000'
  $null = Rpc $st 1 'initialize' '{}'
  $lenta = (@(1..30 | ForEach-Object { 'sum(i,1,1000000,sqrt(i))' }) -join '+')  # ~2.7 s
  $sw = [Diagnostics.Stopwatch]::StartNew()
  $r = Llamar $st 2 'calc' ('{"expr":"' + $lenta + '"}') 6000
  $sw.Stop()
  $txtT = Texto $r
  Ok "llamada lenta cortada por timeout (~1s)" ($null -ne $r -and $r.result.isError -eq $true -and ($txtT -match 'excedio el tiempo') -and $sw.Elapsed.TotalMilliseconds -lt 4000) ("ms={0:N0} txt={1}" -f $sw.Elapsed.TotalMilliseconds, $txtT)
  $r2 = Llamar $st 3 'calc' '{"expr":"1+1"}'
  Ok "tras el timeout la sesion se recrea y responde" ($null -ne $r2 -and -not $r2.result.isError) ("txt=" + (Texto $r2))
  Cierra $st
}
catch {
  Ok "sin excepciones inesperadas en el test" $false ("$_")
}
finally {
  $snap = $script:abiertas.ToArray()
  foreach($ses in $snap){ Cierra $ses }
}
Start-Sleep -Milliseconds 800

"--- limpieza: sin workers huerfanos ---"
$pidsFin = PidsWorkers
$nuevos = @($pidsFin | Where-Object { $pidsBase -notcontains $_ })
Ok "sin workers huerfanos (Job Object al salir)" ($nuevos.Count -eq 0) ("nuevos=" + ($nuevos -join ','))

""
"=== RESUMEN: PASS=$script:Np  FAIL=$script:Nf ==="
if($script:Nf -gt 0){ exit 1 } else { exit 0 }
