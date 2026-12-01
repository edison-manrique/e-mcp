# Casos de USO REALES de la CLI `sys` (flujos de agente) + rutas de error.
# Uso: powershell -NoProfile -ExecutionPolicy Bypass -File tests/usecases.ps1 [-Bin RUTA]
# Salida: PASS/FAIL + resumen; exit 0 si todo pasa.

param([string]$Bin = "")

$ErrorActionPreference = 'Continue'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
if([string]::IsNullOrEmpty($Bin)){ $Bin = Join-Path (Split-Path -Parent $PSScriptRoot) 'zig-out\bin\sys.exe' }
if(-not (Test-Path $Bin)){ Write-Host "No existe el binario: $Bin"; exit 2 }
$S = (Resolve-Path $Bin).Path
$repo = Split-Path -Parent $PSScriptRoot          # raiz del proyecto (para search/list reales)
$src  = Join-Path $repo 'src'

$uc = Join-Path $env:TEMP 'sys-uc'
Remove-Item $uc -Recurse -Force -ErrorAction SilentlyContinue
New-Item -ItemType Directory -Force -Path $uc | Out-Null

# Tool: base temporal dentro del sandbox (asi `job list` esta aislado).
$env:SYS_TMPDIR = $uc

$script:Np=0; $script:Nf=0
function Ok($n,$c,$d=""){ if($c){$script:Np++; "PASS  $n"} else {$script:Nf++; "FAIL  $n  << $d >>"} }
function Quote($s){ if($s -match '[\s"]'){ return '"' + ($s -replace '"','\"') + '"' } return $s }
function RunL { param([int]$ms,[string[]]$a,[byte[]]$entrada=$null)
  $psi = New-Object Diagnostics.ProcessStartInfo
  $psi.FileName=$S; $psi.UseShellExecute=$false; $psi.RedirectStandardOutput=$true; $psi.RedirectStandardError=$true
  $psi.StandardOutputEncoding=New-Object Text.UTF8Encoding($false); $psi.StandardErrorEncoding=New-Object Text.UTF8Encoding($false)
  $psi.Arguments=(($a|ForEach-Object{Quote $_}) -join ' ')
  if($entrada -ne $null){ $psi.RedirectStandardInput=$true }
  $pr=[Diagnostics.Process]::Start($psi); $to=$pr.StandardOutput.ReadToEndAsync(); $te=$pr.StandardError.ReadToEndAsync()
  if($entrada -ne $null){ $pr.StandardInput.BaseStream.Write($entrada,0,$entrada.Length); $pr.StandardInput.BaseStream.Flush(); $pr.StandardInput.Close() }
  if(-not $pr.WaitForExit($ms)){ try{$pr.Kill()}catch{}; return [pscustomobject]@{code=124;out='<WATCHDOG>';err=''} }
  return [pscustomobject]@{code=$pr.ExitCode; out=$to.Result; err=$te.Result}
}
function RJ { param([string[]]$a) try { (RunL 20000 $a).out | ConvertFrom-Json } catch { $null } }
function Bytes($s){ return [Text.Encoding]::UTF8.GetByteCount($s) }

"=== casos de uso reales sys ($S) ==="

# ---------------- UC1: flujo de agente sobre un proyecto ----------------
"--- UC1: crear/editar/buscar/leer un mini-proyecto ---"
$proj = Join-Path $uc 'proj'
(RunL 20000 @('--sys','mkdir','--path',$proj)).out | Out-Null
$j = RJ @('--write', (Join-Path $proj 'main.txt'), '--content', "linea1`nlinea2`nlinea3`n", '--mode','create')
Ok "write create" ($j.bytes -gt 0) "j=$($j | ConvertTo-Json -Compress)"
$j = RJ @('--write', (Join-Path $proj 'main.txt'), '--content', "linea4`n", '--mode','append')
Ok "write append" ($j.bytes -gt 0) ""
# atomicidad de write: create/append no dejan temporales huerfanos.
$wt = @(Get-ChildItem $proj -Filter '*.tmp' -ErrorAction SilentlyContinue)
Ok 'write create/append: sin temporales huerfanos' ($wt.Count -eq 0) "tmp=$($wt.Count)"
$r = RJ @('--read', (Join-Path $proj 'main.txt'))
Ok "read devuelve 4 lineas" ($r.total -eq 4 -and $r.returned -eq 4) "total=$($r.total) ret=$($r.returned)"
Ok "read numera lineas (N: texto)" ($r.text -match '^1: linea1' -and $r.text -match '4: linea4') "text=[$($r.text)]"
$r2 = RJ @('--read', (Join-Path $proj 'main.txt'), '--offset','2', '--limit','1')
Ok "read paginado offset/limit" ($r2.returned -eq 1 -and $r2.text -match '3: linea3') "ret=$($r2.returned) [$(($r2.text -replace "`n",'\n'))]"
$j = RJ @('--edit', (Join-Path $proj 'main.txt'), '--old','linea3', '--new','LINEA_TRES')
Ok "edit sub" ($j.replaced -eq 1 -and $j.total -eq 1) "j=$($j|ConvertTo-Json -Compress)"
$j = RJ @('--edit', (Join-Path $proj 'main.txt'), '--mode','ins','--at','1','--new','cabecera')
Ok "edit ins al inicio" ($j.replaced -eq 1) ""
$j = RJ @('--edit', (Join-Path $proj 'main.txt'), '--mode','del','--del','5')
Ok "edit del (linea 5)" ($j.replaced -eq 1) ""
$r = RJ @('--read', (Join-Path $proj 'main.txt'))
Ok "estado final coherente" ($r.total -eq 4 -and $r.text -match '^1: cabecera' -and $r.text -match 'LINEA_TRES') "total=$($r.total) [$(($r.text -replace "`n",' | '))]"

(RunL 20000 @('--write', (Join-Path $proj 'notas.txt'), '--content', "una nota con acentos: año, acción, ñ", '--mode','create')).out | Out-Null
$r = RJ @('--read', (Join-Path $proj 'notas.txt'))
Ok "read UTF-8 con acentos" ($r.text -match 'año, acción, ñ') "[$($r.text)]"
$qr = RJ @('--search','acentos', '--path',$proj)
Ok "search encuentra en el arbol" ($qr.total -ge 1 -and $qr.matches[0].file -match 'notas') "total=$($qr.total)"
$l = RJ @('--list',$proj, '--recursive')
Ok "list recursivo enumera" ($l.total -ge 2) "total=$($l.total)"
$st = RJ @('--sys','stat','--path', (Join-Path $proj 'main.txt'))
Ok "sys stat" ($st.size -gt 0 -and $st.kind.Length -gt 0) "kind=$($st.kind) size=$($st.size)"
$ev = RJ @('--sys','env_get','--name','PATH')
Ok "sys env_get PATH" ($ev.value.Length -gt 0) ""

# ---------------- UC2: ejecutar comandos reales ----------------
"--- UC2: exec (éxito, error, stderr, cwd, recorte) ---"
$r = RJ @('--exec','echo hola mundo')
Ok "exec exit 0 + stdout" ($r.exit -eq 0 -and $r.stdout.Trim() -eq 'hola mundo') "exit=$($r.exit) [$($r.stdout.Trim())]"
$r = RJ @('--exec','cmd /c exit 7')
Ok "exec propaga exit code (7)" ($r.exit -eq 7) "exit=$($r.exit)"
$r = RJ @('--exec','echo solo_error 1>&2')
Ok "exec separa stderr" ($r.stderr -match 'solo_error') "stderr=[$($r.stderr.Trim())]"
$r = RJ @('--exec','dir', '--cwd',$uc)
Ok "exec --cwd" ($r.exit -eq 0 -and $r.stdout -match 'sys-uc|proj') "exit=$($r.exit)"
$r = RJ @('--exec','dir C:\Windows\System32', '--max','512')
Ok "exec recorta salida grande" ($r.truncated -eq $true) "trunc=$($r.truncated)"
$r = RunL 20000 @('--exec','echo x', '--max','100')
Ok "exec valida max_bytes (512-8192)" ($r.code -eq 2 -and ($r.out + $r.err) -match 'max') "code=$($r.code) [$($r.err.Trim())]"
$r = RunL 20000 @('--exec','')
Ok "exec rechaza cmd vacío" ($r.code -eq 2) "code=$($r.code)"

# ---------------- UC3: búsqueda real en el repo ----------------
"--- UC3: search sobre el repo (leyendo codigo real) ---"
$qr = RJ @('--search','const','--path',$src, '--glob','*.zig', '--max','5', '--word')
Ok "search word+glob (const)" ($qr.total -ge 1) "total=$($qr.total)"
$qr = RJ @('--search','PELIGROSOS','--path',$src, '--context','1')
Ok "search con contexto" (($qr.matches[0].PSObject.Properties.Name -contains 'before') -or ($qr.matches[0].PSObject.Properties.Name -contains 'after')) ""
$bsqSi = RJ @('--search','serverInfo','--path',$src, '--case')
$bsqNo = RJ @('--search','serverinfo','--path',$src, '--case')
Ok "search --case distingue mayúsculas" ($bsqSi.total -ge 1 -and $bsqNo.total -eq 0) "sensible=$($bsqSi.total) insensible=$($bsqNo.total)"
$qr = RJ @('--search','fn','--path',$src, '--glob','*.zig', '--exclude','main.zig','--max','100')
$enMain = @($qr.matches | Where-Object { $_.file -match 'main\.zig' }).Count
Ok "search --exclude omite main.zig" ($qr.total -ge 1 -and $enMain -eq 0) "enMain=$enMain"

# ---------------- UC3b: search con regex (motor propio, sin ReDoS) ----------------
"--- UC3b: search --regex (clases, grupos, anclas, {n,m}, alternancia) ---"
$rxdir = Join-Path $uc 'rx'
(RunL 20000 @('--sys','mkdir','--path',$rxdir)).out | Out-Null
(RunL 20000 @('--write', (Join-Path $rxdir 'log.txt'), '--content', "ERROR 2024-01-02 timeout`nemail: ana@x.io`nCOD-4501 y COD-77`nok`n", '--mode','create')).out | Out-Null
$g = RJ @('--search','\d+','--regex','--path',$rxdir)
Ok "regex \d+ (runs de digitos)" ($g.total -ge 2 -and $g.matches[0].match -eq '2024') "total=$($g.total) m0=$($g.matches[0].match)"
$g = RJ @('--search','\w+@\w+\.\w+','--regex','--path',$rxdir)
Ok "regex extrae email (match exacto)" ($g.total -eq 1 -and $g.matches[0].match -eq 'ana@x.io') "m=$($g.matches[0].match)"
$g = RJ @('--search','^ERROR','--regex','--path',$rxdir)
Ok "regex ancla ^ (CI por defecto)" ($g.total -eq 1 -and $g.matches[0].match -eq 'ERROR') "total=$($g.total) m=$($g.matches[0].match)"
$g = RJ @('--search','COD-\d{2,4}','--regex','--path',$rxdir)
Ok "regex cuantificador {n,m} codicioso (multi-match: 2 en 1 linea)" ($g.total -eq 2 -and $g.matches[0].match -eq 'COD-4501') "total=$($g.total) m0=$($g.matches[0].match)"
$g = RJ @('--search','COD','--path',$rxdir)
Ok "search multi-match substring (2 en 1 linea + col)" ($g.total -eq 2 -and $g.matches[0].line -eq 3 -and $g.matches[1].line -eq 3 -and $g.matches[0].col -eq 1 -and $g.matches[1].col -eq 12) "total=$($g.total) c0=$($g.matches[0].col) c1=$($g.matches[1].col)"
$g = RJ @('--search','timeout|disk','--regex','--path',$rxdir)
Ok "regex alternancia" ($g.total -eq 1 -and $g.matches[0].match -eq 'timeout') "m=$($g.matches[0].match)"
$g = RJ @('--search','ERROR','--regex','--case','--path',$rxdir)
Ok "regex --case (sensible)" ($g.total -eq 1) "total=$($g.total)"
$r = RunL 20000 @('--search','(abc','--regex','--path',$rxdir)
Ok "regex invalido -> error claro" ($r.code -eq 2 -and ($r.out + $r.err) -match 'sin cerrar') "code=$($r.code) err=[$($r.err.Trim())]"
(RunL 20000 @('--write', (Join-Path $rxdir 'big.txt'), '--content', ('a'*20000 + 'b'), '--mode','create')).out | Out-Null
$g = RJ @('--search','(a+)+$','--regex','--path',(Join-Path $rxdir 'big.txt'))
Ok "regex sin ReDoS ((a+)+$ no explota)" ($g.total -eq 0) "total=$($g.total)"

# ---------------- UC3c: edit con regex (captura $n, occ, unique, anclas) ----------------
"--- UC3c: edit --regex (sub con grupos, occ, unique, anclas) ---"
$ef = Join-Path $rxdir 'edit.txt'
(RunL 20000 @('--write', $ef, '--content', "name=ana`nid=4501`nname=bob`n", '--mode','create')).out | Out-Null
$e = RJ @('--edit', $ef, '--old','(\w+)=(\w+)', '--new','$2=$1', '--regex','--all')
$efr = RJ @('--read', $ef)
Ok "edit regex swap \$2=\$1 (replace_all)" ($e.replaced -eq 3 -and $efr.text -match 'ana=name' -and $efr.text -match '4501=id') "rep=$($e.replaced)"
(RunL 20000 @('--write', $ef, '--content', "name=ana`n", '--mode','overwrite')).out | Out-Null
$e = RJ @('--edit', $ef, '--old','(?P<k>\w+)=(?<v>\w+)', '--new','$v=$k', '--regex')
Ok "edit regex grupos con nombre (\$v=\$k)" ($e.replaced -eq 1 -and (RJ @('--read',$ef)).text -match 'ana=name') "rep=$($e.replaced)"
(RunL 20000 @('--write', $ef, '--content', "10px 20em`n", '--mode','overwrite')).out | Out-Null
$e = RJ @('--edit', $ef, '--old','\d+(?=px)', '--new','N', '--regex')
Ok "edit regex lookahead \d+(?=px)" ($e.replaced -eq 1 -and (RJ @('--read',$ef)).text -match 'Npx 20em') "rep=$($e.replaced) txt=$((RJ @('--read',$ef)).text)"
(RunL 20000 @('--write', $ef, '--content', "keep`nDROP 1`ndrop 2`nkeep2`n", '--mode','overwrite')).out | Out-Null
$e = RJ @('--edit', $ef, '--mode','del', '--del','^DROP', '--regex')
$r = RJ @('--read', $ef)
Ok "edit del --regex borra lineas (case)" ($e.replaced -eq 1 -and $r.total -eq 3) "rep=$($e.replaced) tot=$($r.total)"
(RunL 20000 @('--write', $ef, '--content', "a`nMARK`nb`n", '--mode','overwrite')).out | Out-Null
$e = RJ @('--edit', $ef, '--mode','ins', '--old','^MARK', '--new','#', '--regex')
$r = RJ @('--read', $ef)
Ok "edit ins --regex inserta antes del match" ($e.replaced -eq 1 -and $r.total -eq 4 -and $r.text -match '2: #' -and $r.text -match '3: MARK') "rep=$($e.replaced) tot=$($r.total)"
(RunL 20000 @('--write', $ef, '--content', "foo=1`nbar=2`nFOO=3`n", '--mode','overwrite')).out | Out-Null
$e = RJ @('--edit', $ef, '--old','^foo=', '--new','X_', '--regex')
Ok "edit regex ancla ^ (sensible; 1)" ($e.replaced -eq 1 -and $e.total -eq 1 -and (RJ @('--read',$ef)).text -match 'X_1') "rep=$($e.replaced) tot=$($e.total)"
(RunL 20000 @('--write', $ef, '--content', "foo=1`nbar=2`nFOO=3`n", '--mode','overwrite')).out | Out-Null
$e = RJ @('--edit', $ef, '--old','(?i)^foo=', '--new','Y_', '--regex')
Ok "edit regex (?i) inline (2 hay, 1 reemplaza)" ($e.total -eq 2 -and $e.replaced -eq 1) "tot=$($e.total) rep=$($e.replaced)"
(RunL 20000 @('--write', $ef, '--content', "a=1`nb=2`nc=3`n", '--mode','overwrite')).out | Out-Null
$e = RJ @('--edit', $ef, '--old','=(\d)', '--new','=<${1}>', '--regex','--occ','2')
Ok "edit regex --occ 2 (solo el 2do)" ($e.replaced -eq 1 -and (RJ @('--read',$ef)).text -match 'b=<2>' -and (RJ @('--read',$ef)).text -match 'a=1') "rep=$($e.replaced)"
$r = RunL 20000 @('--edit', $ef, '--old','\w+', '--new','x', '--regex','--unique')
Ok "edit regex --unique con varios -> error" ($r.code -eq 2 -and $r.err -match 'nico') "code=$($r.code) err=[$($r.err.Trim())]"
$r = RunL 20000 @('--edit', $ef, '--old','(', '--new','x', '--regex')
Ok "edit regex invalido -> error claro" ($r.code -eq 2 -and $r.err -match 'sin cerrar') "code=$($r.code) err=[$($r.err.Trim())]"
(RunL 20000 @('--write', $ef, '--content', "abcdefghijkl`n", '--mode','overwrite')).out | Out-Null
$e = RJ @('--edit', $ef, '--old','(a)(b)(c)(d)(e)(f)(g)(h)(i)(j)(k)(l)', '--new','$12$1', '--regex','--all')
Ok 'edit regex $12 (grupo 12) -> la' ($e.replaced -eq 1 -and (RJ @('--read',$ef)).text -match 'la') "rep=$($e.replaced)"
(RunL 20000 @('--write', $ef, '--content', "12px 345px`n", '--mode','overwrite')).out | Out-Null
$e = RJ @('--edit', $ef, '--old','(?<=\d{2,3})px', '--new','Q', '--regex','--all')
Ok 'edit regex lookbehind variable \d{2,3} (?<=...)' ($e.replaced -eq 2 -and (RJ @('--read',$ef)).text -match '12Q' -and (RJ @('--read',$ef)).text -match '345Q') "rep=$($e.replaced)"
(RunL 20000 @('--write', $ef, '--content', "abQ xyzQ`n", '--mode','overwrite')).out | Out-Null
$e = RJ @('--edit', $ef, '--old','(?<=ab|xyz)Q', '--new','Z', '--regex','--all')
Ok 'edit regex lookbehind variable (alternancia)' ($e.replaced -eq 2 -and (RJ @('--read',$ef)).text -match 'abZ' -and (RJ @('--read',$ef)).text -match 'xyzZ') "rep=$($e.replaced)"
(RunL 20000 @('--write', $ef, '--content', "a=1`r`nb=2`r`n", '--mode','overwrite')).out | Out-Null
$e = RJ @('--edit', $ef, '--old','=', '--new',"`n", '--regex','--all')
$raw = [System.IO.File]::ReadAllText($ef)
Ok 'edit regex preserva CRLF en reemplazo multilinea' ($e.replaced -eq 2 -and $raw -match "a`r`n1`r`n" -and (($raw -replace "`r`n","") -notmatch "`n")) "rep=$($e.replaced)"
$r = RunL 20000 @('--edit', $ef, '--old','(?<=a+)b', '--new','x', '--regex')
Ok 'edit regex lookbehind sin tope (?<=a+) -> error claro' ($r.code -eq 2 -and $r.err -match 'acotada') "code=$($r.code) err=[$($r.err.Trim())]"
# escritura atomica: ningun temporal '.tmp' huerfano tras los edit.
$tmpLeft = @(Get-ChildItem $rxdir -Filter '*.tmp' -ErrorAction SilentlyContinue)
Ok 'edit: sin temporales huerfanos (escritura atomica)' ($tmpLeft.Count -eq 0) "tmp=$($tmpLeft.Count)"

# ---------------- UC3d: search modo files (nombres con regex) ----------------
"--- UC3d: search --files (rutas con regex, --case, --glob) ---"
$fnd = Join-Path $uc 'fn'
(RunL 20000 @('--sys','mkdir','--path',(Join-Path $fnd 'src'))).out | Out-Null
(RunL 20000 @('--sys','mkdir','--path',(Join-Path $fnd 'docs'))).out | Out-Null
(RunL 20000 @('--write', (Join-Path $fnd 'src\regex.zig'), '--content','x','--mode','create')).out | Out-Null
(RunL 20000 @('--write', (Join-Path $fnd 'src\main.zig'), '--content','y','--mode','create')).out | Out-Null
(RunL 20000 @('--write', (Join-Path $fnd 'docs\guide.md'), '--content','z','--mode','create')).out | Out-Null
(RunL 20000 @('--write', (Join-Path $fnd 'build.zig'), '--content','w','--mode','create')).out | Out-Null
$g = RJ @('--search','\.zig$','--regex','--files','--path',$fnd)
Ok "files: regex en rutas (.zig fin)" ($g.total -eq 3 -and $g.mode -eq 'files' -and $g.entries[0].name -eq 'build.zig') "total=$($g.total) e0=$($g.entries[0].name)"
$g = RJ @('--search','^src/','--regex','--files','--path',$fnd)
Ok "files: ancla ^src/ (subruta)" ($g.total -eq 2 -and $g.entries[0].name -eq 'src/main.zig') "total=$($g.total)"
$g = RJ @('--search','\.ZIG$','--regex','--files','--case','--path',$fnd)
Ok "files: --case sensible -> 0" ($g.total -eq 0) "total=$($g.total)"
$g = RJ @('--search','\.ZIG$','--regex','--files','--path',$fnd)
Ok "files: CI por defecto -> 3" ($g.total -eq 3) "total=$($g.total)"
$g = RJ @('--search','.','--regex','--files','--glob','*.md','--path',$fnd)
Ok "files: --glob filtra por basename" ($g.total -eq 1 -and $g.entries[0].name -eq 'docs/guide.md') "total=$($g.total)"
$g = RJ @('--search','regex','--files','--path',(Join-Path $fnd 'src\regex.zig'))
Ok "files: archivo unico por basename" ($g.total -eq 1 -and $g.entries[0].name -eq 'regex.zig') "total=$($g.total)"
$g = RJ @('--search','^regex\.zig$','--regex','--files','--path',$fnd)
Ok 'files: ancla ^$ casa por basename' ($g.total -eq 1 -and $g.entries[0].name -eq 'src/regex.zig') "total=$($g.total)"

# ---------------- UC4: job en segundo plano real ----------------
"--- UC4: job (start/poll/lines/finish/kill/forget) ---"
$j = RJ @('--job','start','--exec','cmd /c ping -n 3 127.0.0.1 > nul & echo TERMINADO')
Start-Sleep -Milliseconds 1200
$p = RJ @('--job','poll','--job-id',$j.job,'--lines','5')
Ok "job poll running" ($p.running -eq $true) "running=$($p.running)"
# esperar fin
$finOk=$false
for($i=0;$i -lt 25;$i++){ Start-Sleep -Milliseconds 300; $p = RJ @('--job','poll','--job-id',$j.job,'--lines','5'); if(-not $p.running -and $null -ne $p.exit){ $finOk=$true; break } }
Ok "job termina y expone exit 0" ($finOk -and $p.exit -eq 0) "running=$($p.running) exit=$($p.exit)"
Ok "job poll --lines trae la salida" ($p.out -match 'TERMINADO') "out=[$($p.out)]"
$j2 = RJ @('--job','start','--exec','ping -n 60 127.0.0.1 > nul')
Start-Sleep -Milliseconds 700
(RunL 20000 @('--job','kill','--job-id',$j2.job)).out | Out-Null
Start-Sleep -Milliseconds 700
$p2 = RJ @('--job','poll','--job-id',$j2.job)
Ok "job kill -> no running" ($p2.running -eq $false) "running=$($p2.running) killed=$($p2.killed)"
foreach($id in @($j.job,$j2.job)){ (RunL 20000 @('--job','forget','--job-id',$id)).out | Out-Null }
$lg = RJ @('--job','list')
Ok "job forget limpia (list vacío)" (@($lg.jobs).Count -eq 0) "n=$(@($lg.jobs).Count)"

# ---------------- UC5: errores y guards (no deben tener efecto) ----------------
"--- UC5: rutas de error y guards ---"
$r = RunL 20000 @('--read', (Join-Path $uc 'no_existe.txt'))
Ok "read inexistente -> error exit 2" ($r.code -eq 2) "code=$($r.code)"
$r = RunL 20000 @('--write', (Join-Path $proj 'main.txt'), '--content','x', '--mode','create')
Ok "write create existente -> error" ($r.code -eq 2) "code=$($r.code)"
# el create fallido se hizo atomico (temp+renamePreserve): no deja '.tmp'.
$wt2 = @(Get-ChildItem $proj -Filter '*.tmp' -ErrorAction SilentlyContinue)
Ok 'write create fallido: sin temporales huerfanos' ($wt2.Count -eq 0 -and ($r.out + $r.err) -match 'Ya existe') "tmp=$($wt2.Count) msg=[$(($r.out+$r.err).Trim())]"
$r = RunL 20000 @('--edit', (Join-Path $proj 'main.txt'), '--old','NO_EXISTE_XYZ', '--new','y')
Ok "edit sin match -> error con tip" ($r.code -eq 2 -and ($r.out + $r.err) -match 'coincidencia|Tip') "err=[$($r.err.Trim())]"
$r = RunL 20000 @('--sys','rm','--path','/')
Ok "rm '/' bloqueado" ($r.code -eq 2) "code=$($r.code)"
$r = RunL 20000 @('--sys','rm','--path','..')
Ok "rm '..' bloqueado" ($r.code -eq 2) "code=$($r.code)"
$r = RunL 20000 @('--sys','op_inexistente')
Ok "sys op inválido -> error" ($r.code -eq 2) "code=$($r.code)"
$r = RunL 20000 @('--exec','format c:')
Ok "denylist: format bloqueado" ($r.code -eq 2 -and ($r.out + $r.err) -match 'destructivo') "code=$($r.code) [$($r.err.Trim())]"
$r = RunL 20000 @('--exec','erase /s /q C:\NO_EXISTE_ZX')
Ok "denylist: erase /s bloqueado" ($r.code -eq 2 -and ($r.out + $r.err) -match 'destructivo') "code=$($r.code)"
$r = RunL 20000 @('--exec','del/s /q C:\NO_EXISTE_ZX')
Ok "denylist: del/s (sin espacio) bloqueado" ($r.code -eq 2 -and ($r.out + $r.err) -match 'destructivo') "code=$($r.code)"
$r = RJ @('--exec','echo add 1')
Ok "denylist: 'echo add 1' permitido" ($r.exit -eq 0) "exit=$($r.exit)"

# ---------------- UC6: binario y límites ----------------
"--- UC6: binario / límites ---"
$bin = Join-Path $uc 'b.bin'
$cmdBin = "powershell -NoProfile -Command `"[IO.File]::WriteAllBytes('$bin',[byte[]](65,0,66,0,67))`""
(RunL 20000 @('--exec', $cmdBin)).out | Out-Null
$r = RunL 20000 @('--read', $bin)
Ok "read rechaza binario (NUL)" ($r.code -eq 2) "code=$($r.code) out=[$($r.out.Trim())]"
# edit tambien rechaza binario (no lo corrompe).
$r = RunL 20000 @('--edit', $bin, '--old','AB','--new','Z')
Ok "edit rechaza binario (NUL)" ($r.code -eq 2) "code=$($r.code)"
# search regex: '$' casa antes de CRLF (no deja '\r' en el texto).
$crlf = Join-Path $uc 'crlf.txt'
[IO.File]::WriteAllText($crlf, "foo`r`nbar`r`n")
$g = RJ @('--search','foo$','--regex','--path',$crlf)
Ok 'search regex $ casa antes de CRLF' ($g.total -eq 1 -and $g.matches[0].text -eq 'foo') "total=$($g.total) txt=$($g.matches[0].text)"
# unicode round-trip (emoji + tab) sin perder bytes.
$uni = Join-Path $uc 'uni.txt'
(RunL 20000 @('--write', $uni, '--content', "tab`tfin emoji 😀", '--mode','overwrite')).out | Out-Null
$u = RJ @('--read', $uni)
Ok 'unicode round-trip (emoji + tab)' ($u.text -match '😀' -and $u.text -match 'tab') "text=$($u.text)"
# Nota: >100KB no cabe en la linea de comandos de Windows (~32KB de argv);
# ese limite de `write` se prueba por MCP (UC7).
# archivo de 5000 lineas -> read paginado
$mil = Join-Path $uc 'muchas.txt'
$sb = New-Object Text.StringBuilder; 1..5000 | ForEach-Object { [void]$sb.AppendLine("L$_") }
[IO.File]::WriteAllText($mil, $sb.ToString())
$r = RJ @('--read', $mil, '--offset','4999', '--limit','10')
Ok "read offset cerca del EOF" ($r.returned -eq 1 -and $r.text -match '5000: L5000') "ret=$($r.returned)"
$l = RJ @('--list',$uc, '--max','2')
Ok "list trunca por max" ($l.truncated -eq $true -and @($l.entries).Count -le 2) "trunc=$($l.truncated) n=$(@($l.entries).Count)"

# ---------------- UC7: protocolo MCP (servidor persistente) ----------------
"--- UC7: MCP por JSON-RPC (tools/call reales) ---"
# OJO PowerShell: la coma tiene MAS precedencia que '+'. Cada elemento del
# array que concatena con '+' debe ir entre parentesis, o el '+' parte el
# elemento en varios (esto rompia id3/id9 con -32700).
$reqs = @(
  '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}',
  '{"jsonrpc":"2.0","id":"abc","method":"tools/call","params":{"name":"exec","arguments":{"cmd":"echo mcp_ok"}}}',
  ('{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"read","arguments":{"path":"' + (Join-Path $proj 'main.txt').Replace('\','\\') + '"}}}'),
  '{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"no_existe","arguments":{}}}',
  ('{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"read","arguments":{"path":"' + (Join-Path $proj 'main.txt').Replace('\','/') + '"}}}'),
  '{"jsonrpc":"2.0","method":"notifications/initialized","params":{}}',
  '{esto no es json}',
  '{"jsonrpc":"2.0","id":7,"method":"metodo_raro","params":{}}',
  ('{"jsonrpc":"2.0","id":9,"method":"tools/call","params":{"name":"write","arguments":{"path":"' + ((Join-Path $uc 'grande.txt').Replace('\','\\')) + '","content":"' + ('x' * 120000) + '","mode":"create"}}}')
) -join "`n"
$resp = (RunL 20000 @() ([Text.Encoding]::UTF8.GetBytes($reqs))).out
$ls = @($resp.Trim() -split "`r?`n" | Where-Object { $_.Trim() })
$got = @{}; foreach($l in $ls){ $o=$l|ConvertFrom-Json; if($null -ne $o.id){ $got[[string]$o.id]=$o } }
Ok "initialize responde (id 1)" ($null -ne $got['1']) ""
Ok "tools/call exec por MCP" ($got['abc'].result.content[0].text -match 'mcp_ok') "id abc"
Ok "tools/call read por MCP" ($got['3'].result.content[0].text -match 'cabecera') "id 3"
$p5 = ($got['5'].result.content[0].text | ConvertFrom-Json).path
Ok "tools/call read con / por MCP" ($got['5'].result.content[0].text -match 'cabecera') "id 5"
Ok "MCP normaliza / a backslash en la ruta" ($p5 -match '\\' -and $p5 -notmatch '/') "path=$p5"
Ok "herramienta desconocida -> isError" ($got['4'].result.isError -eq $true) ""
Ok "notificación: sin respuesta" (-not $got.ContainsKey('')) "respuestas=$($ls.Count)"
Ok "JSON inválido -> error -32700" (($ls | Where-Object { $_ -match '-32700' }).Count -eq 1) "lineas=$($ls.Count)"
Ok "método raro -> error JSON-RPC" ($null -ne $got['7'].error) "id 7"
Ok "write >100KB por MCP -> isError" ($got['9'].result.isError -eq $true) "isError=$($got['9'].result.isError)"

# ---------------- UC8: rm/mv en lote (glob/regex, dry_run, force) ----------------
"--- UC8: rm/mv en lote por glob/regex (1 llamada) ---"
$lote = Join-Path $uc 'lote'
New-Item -ItemType Directory -Force -Path $lote | Out-Null
Set-Content -Path (Join-Path $lote 'a.tmp') -Value 'a'
Set-Content -Path (Join-Path $lote 'b.tmp') -Value 'b'
Set-Content -Path (Join-Path $lote 'keep.txt') -Value 'k'
Set-Content -Path (Join-Path $lote 'img_01.jpg') -Value '1'
Set-Content -Path (Join-Path $lote 'img_02.jpg') -Value '2'

$j = RJ @('--list',$lote,'--pattern','^img_\d+','--regex')
Ok "list --regex filtra por nombre" ($j.total -eq 2) "total=$($j.total)"
$j = RJ @('--search','^img_','--regex','--mode','files','--path',$lote)
Ok "search --mode files (alias de --files)" ($j.mode -eq 'files' -and $j.total -eq 2) "mode=$($j.mode) total=$($j.total)"

$j = RJ @('--sys','rm','--path',$lote,'--glob','*.tmp','--dry-run')
Ok "rm lote dry-run no borra" ($j.matched -eq 2 -and $j.done -eq 0 -and (Test-Path (Join-Path $lote 'a.tmp'))) "matched=$($j.matched) done=$($j.done)"
$j = RJ @('--sys','rm','--path',$lote,'--glob','*.tmp')
Ok "rm lote glob borra los 2 .tmp" ($j.done -eq 2 -and -not (Test-Path (Join-Path $lote 'a.tmp')) -and (Test-Path (Join-Path $lote 'keep.txt'))) "done=$($j.done)"

$j = RJ @('--sys','mv','--path',$lote,'--pattern','^img_(\d+)\.jpg$','--regex','--subst','$1-photo.jpg','--dry-run')
Ok "mv lote dry-run no mueve" ($j.matched -eq 2 -and $j.done -eq 0 -and (Test-Path (Join-Path $lote 'img_01.jpg'))) "matched=$($j.matched)"
$j = RJ @('--sys','mv','--path',$lote,'--pattern','^img_(\d+)\.jpg$','--regex','--subst','$1-photo.jpg')
Ok "mv lote regex+subst renombra 2" ($j.done -eq 2 -and (Test-Path (Join-Path $lote '01-photo.jpg')) -and (Test-Path (Join-Path $lote '02-photo.jpg'))) "done=$($j.done)"

Set-Content -Path (Join-Path $lote 'img_02.jpg') -Value 'nuevo'
$r = RunL 20000 @('--sys','mv','--path',$lote,'--pattern','^img_(\d+)\.jpg$','--regex','--subst','$1-photo.jpg')
Ok "mv lote colisión aborta sin mover" ($r.code -eq 2 -and (Test-Path (Join-Path $lote 'img_02.jpg'))) "code=$($r.code)"
$r = RunL 20000 @('--sys','mv','--path',$lote,'--pattern','^img_(\d+)\.jpg$','--regex','--subst','$1-photo.jpg','--force')
Ok "mv lote --force pisa el destino" ($r.code -eq 0 -and -not (Test-Path (Join-Path $lote 'img_02.jpg'))) "code=$($r.code)"

Set-Content -Path (Join-Path $lote 'single.txt') -Value 's'
$r = RunL 20000 @('--sys','rm','--path',(Join-Path $lote 'single.txt'),'--pattern','.*','--regex')
Ok "rm con path=archivo + pattern ya no borra en silencio" ($r.code -eq 2 -and (Test-Path (Join-Path $lote 'single.txt'))) "code=$($r.code)"

"--- limpieza ---"
Get-Process ping -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
""
"=== RESUMEN CASOS DE USO: PASS=$script:Np  FAIL=$script:Nf ==="
if($script:Nf -gt 0){ exit 1 } else { exit 0 }
