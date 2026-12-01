# Pruebas de CONCURRENCIA de la CLI `sys` (Windows).
# Uso:  powershell -NoProfile -ExecutionPolicy Bypass -File tests/concurrency.ps1 [-Bin RUTA]
#
# Objetivo: lanzar MUCHOS procesos `sys` a la vez y comprobar que no hay
# interferencia entre llamadas. Riesgos que se atacan:
#   A) aislamiento de salida  (cada exec devuelve SOLO lo suyo)
#   B) integridad del log de auditoría (read-modify-write compartido)
#   C) unicidad de ids de job (createDir atómico)
#   D) tiempo/árbol bajo timeouts simultáneos (Job Objects en paralelo)
#   E) escrituras concurrentes a archivos distintos
#   F) pipeline de peticiones JSON-RPC en un mismo servidor
#   G) appends concurrentes al MISMO archivo (sin lost updates)
#   H) append + overwrite concurrentes al MISMO archivo (sin entrelazado)
#   I) append a archivo read-only (degrada a reemplazo y lo avisa)

param([string]$Bin = "", [int]$N = 16)

$ErrorActionPreference = 'Continue'
[Console]::OutputEncoding = [Text.Encoding]::UTF8

if([string]::IsNullOrEmpty($Bin)){ $Bin = Join-Path (Split-Path -Parent $PSScriptRoot) 'zig-out\bin\sys.exe' }
if(-not (Test-Path $Bin)){ Write-Host "No existe el binario: $Bin"; exit 2 }
$S = (Resolve-Path $Bin).Path

$sbx = Join-Path $env:TEMP 'sys-conc'
Remove-Item $sbx -Recurse -Force -ErrorAction SilentlyContinue
New-Item -ItemType Directory -Force -Path $sbx | Out-Null

# Tool: base temporal y auditoria deterministas dentro del sandbox.
$env:SYS_TMPDIR = $sbx
$env:SYS_AUDIT = "1"

$script:Np = 0
$script:Nf = 0
function Ok($nombre, $cond, $detalle = ""){
  if($cond){ $script:Np++; "PASS  $nombre" }
  else { $script:Nf++; "FAIL  $nombre  << $detalle >>" }
}
function Quote($s){ if($s -match '[\s"]'){ return '"' + ($s -replace '"','\"') + '"' } return $s }
function BytesUtf8($s){ return [Text.Encoding]::UTF8.GetByteCount($s) }
function Pings { return @(Get-Process ping -ErrorAction SilentlyContinue).Count }
function LimpiaPing { Get-Process ping -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue }

# Arranca el binario SIN bloquear; devuelve {pr,out,err} con tareas async.
function Inicia {
  param([string[]]$a, [byte[]]$entrada = $null)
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
  $h = [pscustomobject]@{ pr = $pr; out = $pr.StandardOutput.ReadToEndAsync(); err = $pr.StandardError.ReadToEndAsync() }
  if($entrada -ne $null){ $pr.StandardInput.BaseStream.Write($entrada,0,$entrada.Length); $pr.StandardInput.BaseStream.Flush(); $pr.StandardInput.Close() }
  return $h
}
# Espera un lote con watchdog global. Devuelve el array de handles (con ExitCode y resultado listos).
function EsperaLote($lote, [int]$ms){
  $limite = [DateTime]::UtcNow.AddMilliseconds($ms)
  foreach($h in $lote){
    $resta = [int][Math]::Max(0, ($limite - [DateTime]::UtcNow).TotalMilliseconds)
    if(-not $h.pr.WaitForExit($resta)){ try { $h.pr.Kill() } catch {}; $h | Add-Member -NotePropertyName timeout -NotePropertyValue $true -Force }
    else { $h | Add-Member -NotePropertyName timeout -NotePropertyValue $false -Force }
  }
  return $lote
}
function Json($h){ try { return $h.out.Result | ConvertFrom-Json } catch { return $null } }

"=== concurrency sys ($S)  N=$N ==="

# ---------- A + B: 16 exec en paralelo ----------
"--- A/B: $N exec en paralelo (aislamiento + auditoría) ---"
$log = Join-Path $sbx 'sys-audit.log'
$tokens = @()
for($i=0; $i -lt $N; $i++){ $tokens += ("conc_" + [guid]::NewGuid().ToString('N').Substring(0,10)) }
$lote = @()
for($i=0; $i -lt $N; $i++){ $lote += Inicia @('--exec', ("echo " + $tokens[$i])) }
$lote = EsperaLote $lote 30000
Start-Sleep -Milliseconds 700

$malA = 0; $sinResp = 0
for($i=0; $i -lt $N; $i++){
  $j = Json $lote[$i]
  if($null -eq $j){ $sinResp++; continue }
  $esperado = $tokens[$i]
  if($lote[$i].pr.ExitCode -ne 0 -or $j.stdout.Trim() -ne $esperado){ $malA++; "    tok[$i] esperado=$esperado salida=[$($j.stdout.Trim())] exit=$($lote[$i].pr.ExitCode)" }
}
Ok "A: $N exec devuelven SOLO su propia salida" ($malA -eq 0 -and $sinResp -eq 0) "cruzados/mal=$malA sinResp=$sinResp"

$logTxt = if(Test-Path $log){ Get-Content $log -Raw } else { "" }
$perdidos = @()
foreach($t in $tokens){ if(($logTxt -split "`r?`n" | Where-Object { $_ -match [regex]::Escape($t) }).Count -eq 0){ $perdidos += $t } }
Ok "B: auditoría conserva las $N entradas concurrentes" ($perdidos.Count -eq 0) "perdidas=$($perdidos.Count)/$N presentes=$($N-$perdidos.Count)"
$lineasValidas = $true
if(Test-Path $log){
  foreach($ln in (Get-Content $log | Where-Object { $_.Trim() })){
    try { $null = $ln | ConvertFrom-Json } catch { $lineasValidas = $false; "    línea corrupta: $ln" }
  }
}
Ok "B: cada línea del log es JSON válido (sin entrelazado)" $lineasValidas

# ---------- C: jobs en paralelo ----------
"--- C: $N job start en paralelo (ids únicos + kill de árbol) ---"
LimpiaPing
$lote = @()
for($i=0; $i -lt $N; $i++){ $lote += Inicia @('--job','start','--exec','ping -n 30 127.0.0.1 > nul') }
$lote = EsperaLote $lote 30000
$jobs = @(); $malC = 0
foreach($h in $lote){
  $j = Json $h
  if($null -eq $j -or $null -eq $j.job -or $j.pid -le 0){ $malC++; continue }
  $jobs += $j.job
}
Ok "C: $N job start devuelven job+pid válidos" ($malC -eq 0 -and $jobs.Count -eq $N) "mal=$malC obtenidos=$($jobs.Count)"
Ok "C: ids de job únicos" ((@($jobs | Sort-Object -Unique)).Count -eq $N) "únicos=$((@($jobs | Sort-Object -Unique)).Count)/$N"

Start-Sleep -Milliseconds 900
$vivos = Pings
Ok "C: los $N jobs corren a la vez (pings vivos ~$N)" ($vivos -ge ($N - 2)) "pings=$vivos"

$loteK = @()
foreach($id in $jobs){ $loteK += Inicia @('--job','kill','--job-id',$id) }
$loteK = EsperaLote $loteK 30000
Start-Sleep -Milliseconds 1200
Ok "C: kill concurrente deja 0 huérfanos" ((Pings) -eq 0) "pings=$(Pings)"
foreach($id in $jobs){ Inicia @('--job','forget','--job-id',$id) | ForEach-Object { $null = $_.pr.WaitForExit(20000) } }
LimpiaPing

# ---------- D: timeouts en paralelo ----------
"--- D: 8 exec con timeout en paralelo (árbol bajo Job Objects) ---"
LimpiaPing
$M = 8
$lote = @()
for($i=0; $i -lt $M; $i++){ $lote += Inicia @('--exec','ping -n 600 127.0.0.1','--timeout','1200') }
$sw = [Diagnostics.Stopwatch]::StartNew()
$lote = EsperaLote $lote 6000
$sw.Stop()
$malD = 0
foreach($h in $lote){ $j = Json $h; if($null -eq $j -or -not $j.timed_out){ $malD++ } }
Ok "D: los $M cortan por timeout" ($malD -eq 0) "mal=$malD"
Ok "D: lote de timeouts termina en bloque (<4s)" ($sw.ElapsedMilliseconds -lt 4000) "ms=$($sw.ElapsedMilliseconds)"
Start-Sleep -Milliseconds 900
Ok "D: 0 huérfanos tras $M timeouts simultáneos" ((Pings) -eq 0) "pings=$(Pings)"
LimpiaPing

# ---------- E: escrituras concurrentes a archivos distintos ----------
"--- E: $N write en paralelo (archivos distintos) ---"
$lote = @()
for($i=0; $i -lt $N; $i++){ $lote += Inicia @('--write', "$sbx\f$i.txt", '--content', $tokens[$i], '--mode','create') }
$lote = EsperaLote $lote 30000
$malE = 0
for($i=0; $i -lt $N; $i++){
  $pj = "$sbx\f$i.txt"
  if($lote[$i].pr.ExitCode -ne 0 -or -not (Test-Path $pj) -or ((Get-Content $pj -Raw).Trim() -ne $tokens[$i])){ $malE++ }
}
Ok "E: $N write concurrentes escriben contenido correcto" ($malE -eq 0) "mal=$malE"

# ---------- F: pipeline JSON-RPC en un mismo servidor ----------
"--- F: 10 peticiones JSON-RPC encadenadas en un servidor ---"
$reqs = @()
for($i=0; $i -lt 10; $i++){
  $reqs += ('{"jsonrpc":"2.0","id":' + ($i+1) + ',"method":"tools/call","params":{"name":"exec","arguments":{"cmd":"echo r' + $i + '"}}}')
}
$entrada = [Text.Encoding]::UTF8.GetBytes(($reqs -join "`n"))
$h = Inicia @() $entrada
$h = EsperaLote @($h) 30000
$lineas = @($h.out.Result.Trim() -split "`r?`n" | Where-Object { $_.Trim() })
$idsOk = $true; $valsOk = $true
if($lineas.Count -eq 10){
  for($i=0; $i -lt 10; $i++){
    $r = $lineas[$i] | ConvertFrom-Json
    if($r.id -ne ($i+1)){ $idsOk = $false }
    $txt = ($r.result.content[0].text | ConvertFrom-Json).stdout
    if($txt.Trim() -ne "r$i"){ $valsOk = $false }
  }
} else { $idsOk = $false; $valsOk = $false }
Ok "F: devuelve 10 respuestas (una por petición)" ($lineas.Count -eq 10) "n=$($lineas.Count)"
Ok "F: ids en orden 1..10" $idsOk
Ok "F: cada respuesta trae su stdout correcto" $valsOk

# ---------- G: append concurrente al MISMO archivo (sin lost updates) ----------
"--- G: $N append en paralelo al mismo archivo ---"
$ape = Join-Path $sbx 'append-conc.txt'
Remove-Item $ape -Force -ErrorAction SilentlyContinue
$tokA = @()
for($i=0; $i -lt $N; $i++){ $g = [guid]::NewGuid().ToString('N').Substring(0,8); $tokA += ("A{0:D3}_" -f $i) + $g }
$lote = @()
for($i=0; $i -lt $N; $i++){ $lote += Inicia @('--write', $ape, '--content', $tokA[$i], '--mode','append') }
$lote = EsperaLote $lote 30000
$malG = 0
foreach($h in $lote){ if($h.pr.ExitCode -ne 0){ $malG++ } }
$contG = if(Test-Path $ape){ Get-Content $ape -Raw } else { "" }
$falt = @(); $rep = @()
foreach($t in $tokA){
  $c = ([regex]::Matches($contG, [regex]::Escape($t))).Count
  if($c -eq 0){ $falt += $t } elseif($c -gt 1){ $rep += $t }
}
$esperado = ($tokA | ForEach-Object { $_.Length } | Measure-Object -Sum).Sum
Ok "G: $N append concurrentes -> presentes 1 vez (sin lost update)" ($malG -eq 0 -and $falt.Count -eq 0 -and $rep.Count -eq 0) "exit!=0=$malG faltan=$($falt.Count) repetidos=$($rep.Count)"
Ok "G: nada perdido ni truncado (len exacta)" ($contG.Length -eq $esperado) "len=$($contG.Length) esperado=$esperado"

# ---------- H: append + overwrite concurrentes al MISMO archivo ----------
# El append usa APPEND real del SO (O_APPEND/FILE_APPEND_DATA) y reintenta si
# un overwrite renombra OTRO inodo sobre el mismo path (el rename cambia el
# inodo y un fd/lock viejo quedaria huerfano). Invariante: el archivo es SIEMPRE
# una secuencia de registros completos de 13 bytes (nunca bytes entrelazados ni
# registros a medias), y ningun registro se duplica (el reintento no re-anexa).
"--- H: $N append + $([int]($N/2)) overwrite concurrentes (sin entrelazado) ---"
$apeH = Join-Path $sbx 'mix-conc.txt'
Remove-Item $apeH -Force -ErrorAction SilentlyContinue
$N2 = [int]($N / 2)
$tokH = @(); for($k=0; $k -lt $N; $k++){ $tokH += ("A{0:D2}" -f $k) + [guid]::NewGuid().ToString('N').Substring(0,10) }   # 13 bytes
$tokO = @(); for($k=0; $k -lt $N2; $k++){ $tokO += ("O{0:D2}" -f $k) + [guid]::NewGuid().ToString('N').Substring(0,10) }  # 13 bytes
$lote = @()
for($k=0; $k -lt $N; $k++){ $lote += Inicia @('--write', $apeH, '--content', $tokH[$k], '--mode','append') }
for($k=0; $k -lt $N2; $k++){ $lote += Inicia @('--write', $apeH, '--content', $tokO[$k], '--mode','overwrite') }
$lote = EsperaLote $lote 30000
$badExitH = 0; foreach($h in $lote){ if($h.pr.ExitCode -ne 0){ $badExitH++ } }
$contH = if(Test-Path $apeH){ Get-Content $apeH -Raw } else { "" }
$okLenH = ($contH.Length -gt 0) -and (($contH.Length % 13) -eq 0)
$recsH = @(); if($okLenH){ for($o=0; $o -lt $contH.Length; $o+=13){ $recsH += $contH.Substring($o,13) } }
$badRecH = @($recsH | Where-Object { $_ -notmatch '^[AO][0-9a-fA-F]{12}$' })
$dupH = @($recsH | Group-Object | Where-Object { $_.Count -gt 1 })
Ok "H: $N append + $N2 overwrite concurrentes -> sin registros partidos" ($okLenH -and $badRecH.Count -eq 0) "len=$($contH.Length) malos=$($badRecH.Count)"
Ok "H: ningun registro duplicado (el reintento no re-anexa)" ($dupH.Count -eq 0) "dups=$($dupH.Count)"
Ok "H: todos los procesos terminan OK" ($badExitH -eq 0) "exit!=0=$badExitH"

# ---------- I: append a archivo de SOLO LECTURA (degrada a reemplazo) ----------
# En Windows no se puede abrir para anexar un archivo read-only: se reemplaza
# (temp+rename quitando el atributo) y el resultado lo AVISA con via=replace.
# Ademas el atributo read-only debe quedar intacto tras la operacion.
"--- I: append a archivo read-only (degrada + avisa, conserva atributo) ---"
$ro = Join-Path $sbx 'ro.txt'
Remove-Item $ro -Force -ErrorAction SilentlyContinue
[IO.File]::WriteAllText($ro, 'base')
[IO.File]::SetAttributes($ro, [IO.FileAttributes]::ReadOnly)
$h = Inicia @('--write', $ro, '--content', '-mas', '--mode','append')
$h = EsperaLote @($h) 15000
$j = Json $h
$contI = [IO.File]::ReadAllText($ro)
$esRoI = ([IO.File]::GetAttributes($ro)) -band [IO.FileAttributes]::ReadOnly
Ok "I: append a read-only funciona (base -> base-mas)" ($h.pr.ExitCode -eq 0 -and $contI -eq 'base-mas') "exit=$($h.pr.ExitCode) cont=[$contI]"
Ok "I: avisa la degradacion con via=replace" ($null -ne $j -and $j.via -eq 'replace') "via=$($j.via)"
Ok "I: conserva el atributo read-only" ([bool]$esRoI) "attr=$($esRoI)"
if($esRoI){ [IO.File]::SetAttributes($ro, [IO.FileAttributes]::Normal) }

LimpiaPing
""
"=== RESUMEN CONCURRENCIA: PASS=$script:Np  FAIL=$script:Nf ==="
if($script:Nf -gt 0){ exit 1 } else { exit 0 }
