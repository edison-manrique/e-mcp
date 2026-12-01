# Auditoría — `mcp-sys`: renombrado y borrado múltiple por regex/glob

| Campo | Valor |
|---|---|
| Fecha | 2026-10-19 |
| Componente | `mcp-sys` (binario `sys.exe`) — **v1.16.0** |
| Alcance | tools `sys` (`rm`, `mv`), `search`, `list`, `exec`; paridad CLI ↔ MCP; ergonomía para lotes |
| Método | revisión de código (Zig 0.16.0) + pruebas de caja negra por CLI y por JSON-RPC (`tools/call`) |
| Naturaleza | auditoría (solo lectura) + **corrección aplicada** en código, esquemas, ayuda y tests |
| Estado | **Resuelto** — ver §4 (implementación) y §8 (verificación) |

---

## 1. Resumen ejecutivo

1. **Leer nombres por regex en una sola llamada: SÍ existe** → tool `search` con `regex:true` + `mode:"files"`; `list` ahora también acepta `regex:true`.
2. **Borrar múltiples por regex/glob en una sola llamada: SÍ (implementado)** → `sys rm` con `path`=carpeta + `pattern`/`glob` (+`regex`), `max` y `dry_run`.
3. **Renombrar múltiples por regex/glob en una sola llamada: SÍ (implementado)** → `sys mv` con `path`=carpeta + `pattern`/`glob` (+`regex`) + `subst` (`$1..$N`) y/o `dest` (carpeta), `max`, `dry_run`, `force`.
4. Ya **no hace falta `exec`** para lotes; el lote nativo aplica `checkRmSafe` **por archivo**. `exec` sigue disponible para lo que no cubre el MCP.
5. Fricciones corregidas:
   - `--mode files|content` en `search` es **alias** de `--files` (ya no se ignora).
   - `list.pattern` acepta `regex:true` (MCP) / `--regex` (CLI), igual que `search`.
   - Parámetros nuevos alineados CLI ↔ MCP: `pattern`/`glob`, `regex`, `subst`, `dry_run`, `max`, `force`.

**Recomendación original**: implementar `glob`/`regex` + `dry_run` nativos en `rm` y `mv` → **implementado**.

---

## 2. Matriz de capacidades (verificado)

| Operación | 1 archivo/carpeta (nativo) | Múltiple por regex/glob en **1 llamada** | Vía |
|---|---|---|---|
| Leer/listar nombres | `list` (glob o regex) / `search` | **Sí** | nativo (`list`/`search`) |
| Borrar | `sys rm` — 1 `path` o lote | **Sí** (glob/regex) | nativo |
| Renombrar | `sys mv` — 1 par o lote | **Sí** (glob/regex + `subst`) | nativo |
| Ejecutar shell | `exec` | — | nativo |

Evidencia dura (estado **anterior** a la corrección; el estado actual está en §8):
- `search --regex --files` → encuentra por nombre (OK nativo).
- `list --pattern "\d{8}"` → **0** (el patrón se trataba como glob literal, no regex).
- `sys rm --path "...*.png"` → **error** (trataba la ruta literal; no expandía glob).
- `sys rm --path X --pattern ".*" --regex` → **borraba X ignorando el patrón**.
- `sys mv --path "...\*.jpg" --dest ...` → **error** (glob literal).
- `exec` + PowerShell: rename regex y delete glob en 1 llamada → **OK** (paliativo; ya no es necesario).

---

## 3. Hallazgos

> **Estado global: corregido.** Las ubicaciones y la evidencia de esta sección
> describen el estado **anterior**; la corrección está en §4 y la verificación en §8.

### H1 — No hay borrado múltiple por regex/glob (Severidad: **Alta**)
- **Estado**: **corregido** — `sys rm` acepta `path`=carpeta + `pattern`/`glob` (+`regex`), `max` y `dry_run`; borra N entradas en 1 llamada con `checkRmSafe` por archivo.
- **Evidencia**:
  - `sys --sys rm --path "C:\...\zzz-nope-*.png"` → `Error: Error del sistema…` (glob tratado literal).
  - `sys --sys rm --path X --pattern ".*" --regex` → `Error: No existe esa ruta` (extras ignorados).
- **Impacto**: coste O(N) en llamadas/procesos; riesgo de errores de tipeo ruta por ruta.
- **Esperado**: `rm` con `path`=dir + `glob`/`regex` (y `max`/`dry_run`) borrando los que casan en 1 llamada.
- **Ubicación**: `src/mcp/tool_sys.zig:95` (op `rm`), `src/cli/cli_cmd.zig:631` (op `rm`), `src/fs/fsdir.zig:346` (`borrarTodo`).

### H2 — No hay renombrado múltiple por regex/glob (Severidad: **Alta**)
- **Estado**: **corregido** — `sys mv` acepta `path`=carpeta + `pattern`/`glob` (+`regex`) + `subst` (`$1..$N`) y/o `dest` (carpeta), `max`, `dry_run` y `force`.
- **Evidencia**: `sys --sys mv --path "C:\...\sb\*.jpg" --dest "C:\...\sb\x.jpg"` → `Error: Error del sistema…`.
- **Nota**: `mv` **sí** renombra 1 archivo y **1 carpeta** (dir) correctamente.
- **Impacto**: normalizar nombres en lote (fechas, prefijos, quitar ` (n)`) obliga a bucle externo.
- **Esperado**: `mv` con `path`=dir + `glob`/`regex` + patrón de reemplazo (`subst`, grupos `$1..$N`) + `dry_run`.
- **Ubicación**: `src/mcp/tool_sys.zig:105` (op `mv`), `src/cli/cli_cmd.zig:644` (op `mv`), `src/fs/fsdir.zig:352` (`mover`).

### H3 — `--mode` aceptado pero **ignorado** en `search` por CLI (Severidad: **Media**)
- **Estado**: **corregido** — `--mode files|content` es alias de `--files`/contenido; un valor distinto da error.
- **Detalle**: en CLI `--mode` se consume (asignado a `mode_s`, usado por `write`/`edit`), pero `search` usa el boolean `--files`. Pasar `--mode files` a `search` **no da error** y **cae a modo `content`**.
- **Evidencia**: `sys --search "^[0-9a-f]{8}-[0-9a-f]{4}" --regex --mode files` devolvió **matches de contenido** (formato `line/col/text`) en lugar de `entries` por nombre.
- **Impacto**: el usuario cree estar filtrando por nombre y **no lo hace**; resultados engañosos y coste de tokens.
- **Esperado (elige una)**: (a) rechazar `--mode` cuando la operación es `search` con el error corto habitual, o (b) **unificar** `--mode files|content` como alias de `--files`.
- **Ubicación**: `src/cli/cli.zig:108` (`--mode`) y `:136` (`--files`); `src/cli/cli_cmd.zig:302,317` (`doSearch` usa solo `files_b`).

### H4 — Asimetría de filtrado de nombres: `list` es glob, `search` es regex (Severidad: **Media**)
- **Estado**: **corregido** — `list` acepta `regex:true` (MCP) / `--regex` (CLI); `pattern`+`regex` son consistentes con `search`.
- **Detalle**: `list.pattern` documenta `*`/`?` (glob). No acepta `regex`. `search` sí (`regex:true`).
- **Evidencia**: `sys --list <dir> --pattern "\d{8}"` → `total:0`.
- **Impacto**: el usuario intenta regex en `list` y obtiene 0 sin aviso.
- **Esperado**: `pattern`+`regex` consistentes entre `list` y `search` (o documentar/validar explícitamente "glob").
- **Ubicación**: `src/registro.zig:33` (`JSON_LIST`), `src/fs/fsdir.zig` (`globMatch` en listado).

### H5 — Operaciones destructivas sin `dry_run` (Severidad: **Media**)
- **Estado**: **corregido** — `dry_run:true` (MCP) / `--dry-run` (CLI) en `rm`/`mv`, tanto en modo 1 ruta como en lote; devuelve las acciones sin ejecutarlas.
- **Detalle**: `rm`/`mv` (y el `exec` del paliativo) aplican cambios sin simulación previa.
- **Impacto**: alto riesgo en lotes; obliga a previsualizar con `search` (otra llamada) o "ensayo con patrón inexistente".
- **Esperado**: flag `dry_run:true` que devuelva la lista de acciones sin ejecutarlas.

### H6 — `exec` en Windows = `cmd.exe` (Severidad: **Baja**, documentación)
- **Estado**: **corregido** — `sys_help(exec)` advierte que en Windows es `cmd.exe` (no PowerShell) y cómo invocar `powershell -Command/-File`.
- **Detalle**: la doc no enfatiza que `exec` **no** es PowerShell; `Remove-Item` falla como "no se reconoce".
- **Evidencia**: `exec "Remove-Item '<p>' -Force"` → `exit 49`, `stderr: "Remove-Item" no se reconoce…`.
- **Esperado**: documentar en `sys_help(exec)` que en Windows hay que invocar `powershell -Command/-File` (y en Unix `sh -c`).

### H7 — `mv` sobrescribe el destino sin aviso ni `force` (Severidad: **Baja**)
- **Estado**: **corregido** — sin `force:true` (MCP) / `--force` (CLI), si el destino existe se aborta con `Ya existe el destino`; en lote la colisión se detecta **antes** de mover nada.
- **Detalle**: `mover` usa `rename` (reemplaza) sin confirmación.
- **Impacto**: colisiones en renombrado por lotes pierden datos silenciosamente.
- **Esperado**: `force`/`overwrite` explícito o abortar si el destino existe (excepto en modo lote con política declarada).
- **Ubicación**: `src/fs/fsdir.zig:352` (`mover`).

### H8 — El paliativo `exec` evade `checkRmSafe` (Severidad: **Informativo / riesgo**)
- **Estado**: **corregido** — el lote nativo de `rm` llama `borrarTodo` por cada coincidencia, que aplica `checkRmSafe` **por archivo**; raíces y `..` siguen rechazadas.
- **Detalle**: `rm` valida ruta con `checkRmSafe` (`src/fs/fspath.zig:50`); un `exec` con `Remove-Item` **no** pasa por ese guard.
- **Impacto**: la única vía "1 llamada" para lotes es justamente la menos protegida.
- **Esperado**: al implementar H1/H2, el lote pasa por `checkRmSafe` **por archivo**.

### H9 — Denylist correcta, pero incompleta para el flujo de lotes (Severidad: **Informativo**)
- **Bien**: `Remove-Item -Recurse` se bloquea y exige `force:true`.
- **Falta**: `Remove-Item` sin `-Recurse` pasa (se usó como paliativo), y no hay un op nativo de "papelera/cuarentena".

---

## 4. Corrección implementada (feature nativa)

**Estado**: implementado en `mcp-sys` (fuente y binario ReleaseFast). El binario
registrado en `emcp/mcps/mcp-sys/` se re-firmó con la clave del creador y
se re-registró; `emcp --verificar` da **6/6** (§8).

### 4.1 Parámetros nuevos

| Ámbito | `rm` | `mv` |
|---|---|---|
| MCP (`sys`) | `path`, `pattern` o `glob`, `regex`, `max`, `dry_run` | + `dest`, `subst`, `force` |
| CLI (`--sys`) | `--path`, `--pattern` o `--glob`, `--regex`, `--max`, `--dry-run` | + `--dest`, `--subst`, `--force` |

- `pattern` es glob por defecto; `regex:true` lo interpreta como regex (CI por defecto).
- `pattern` y `glob` son excluyentes; `glob` + `regex:true` también (error claro).
- Sin `pattern`/`glob`/`subst`, `rm`/`mv` conservan el comportamiento de 1 ruta.
- En lote, `path` debe ser una carpeta y hace falta un filtro.
- `mv` en lote: `dest` debe ser una carpeta existente; `subst` exige `regex:true`;
  sin `dest`, renombra en la misma carpeta.
- `force` permite pisar el destino; sin él, colisión = error **antes** de mover.
- `dry_run` valida y lista acciones sin tocar el disco (también en modo 1 ruta).

### 4.2 Implementación

1. `src/fs/fsdir.zig`
   - `listDir`/`listTree` aceptan `regex_b` y comparten `pasaPatron` (glob o regex).
   - `borrarCoincidentes(gpa, io, LoteOpts)` — enumera y, por cada match, llama
     `borrarTodo` (que aplica `checkRmSafe` por archivo).
   - `renombrarCoincidentes(...)` — calcula el nombre con `regex.replaceAll`
     (`$0..$N`), pre-valida colisiones y ejecuta `mover`.
   - `LoteOpts = { raiz, patron, regex, max, dry_run, force, destino, subst }`.
   - `verificarMover(...)` + `mover(..., force)` — aborta con `YaExiste` sin `force`.
2. `src/mcp/tool_sys.zig` y `src/cli/cli_cmd.zig`: parseo de parámetros, ramas de
   lote y respuesta JSON.
3. `src/mcp/tool_fs.zig`: `list` acepta `regex`.
4. `src/registro.zig`: esquemas `JSON_SYS` y `JSON_LIST` actualizados.
5. `src/cli/ayuda.zig`: `HELP_SYS`, `HELP_FS`, `HELP_EXEC` y `USAGE_CLI`
   actualizados (incluye `exec` = `cmd.exe` en Windows y ejemplos de lote).
6. **Respuesta en lote**:
   `{"op","dir","matched","done","skipped","dry_run","truncated","items":[{"name","action","to"?}]}`
   con tope de ~9 KB de items y `truncated` si se recorta.
7. **Paridad CLI↔MCP**: `--mode files|content` alias de `--files`; `--glob`
   + `--regex` se rechaza; flags desconocidos siguen siendo error.

### 4.3 Criterios de aceptación

- [x] `rm`/`mv` con `glob` y con `regex` actúan sobre N entradas en 1 llamada.
- [x] `dry_run:true` no modifica nada y lista lo que haría.
- [x] `checkRmSafe` por archivo; raíces y `..` siguen rechazadas.
- [x] `list`/`search` coherentes; `--mode` en `search` no cae silenciosamente a `content`.
- [x] Tests: unitarios (`fsdir.zig`) + CLI (`usecases.ps1` UC8) + e2e; ver §8.

---

## 5. Paliativo histórico (ya no necesario)

`exec` (recordar: Windows = `cmd.exe`; Unix = `sh -c`) sigue disponible para lo
que el MCP no cubre, pero **para lotes usa `rm`/`mv` nativos**: aplican
`checkRmSafe` por archivo y no dependen del shell. Se conserva como referencia.

**Borrar múltiple por regex (Windows)**
```json
{"name":"exec","arguments":{"cmd":"powershell -NoProfile -Command \"Get-ChildItem -LiteralPath 'C:\\ruta' -File | Where-Object { $_.Name -match '^[0-9a-f]{8}-' } | Remove-Item -Force\""}}
```
**Renombrar múltiple por regex con captura (Windows)**
```json
{"name":"exec","arguments":{"cmd":"powershell -NoProfile -Command \"Get-ChildItem -LiteralPath 'C:\\ruta' -File | Where-Object { $_.Name -match '^img_(\\d+)\\.jpg$' } | Rename-Item -NewName { $_.Name -replace '^img_(\\d+)\\.jpg$','$1-photo.jpg' }\""}}
```
**Unix**
```sh
find /ruta -maxdepth 1 -type f -regextype posix-extended -regex '.*/img_[0-9]+\.jpg' -delete
```
Preview = misma línea cambiando `Remove-Item -Force`/`Rename-Item …` por `Select-Object Name`.

---

## 6. Checklist para el desarrollador

- [x] `rm` nativo: `glob` + `regex` + `max` + `dry_run` (1 llamada, N archivos).
- [x] `mv` nativo: `glob` + `regex` + `subst` + `dry_run` + política de colisión (1 llamada, N archivos).
- [x] `checkRmSafe` aplicado **por archivo** en el lote (vía `borrarTodo`).
- [x] Unificar/validar `--mode` en `search` (fin de H3): no ignorar flags.
- [x] Alinear `list`/`search` (glob vs regex) y documentarlo.
- [x] Actualizar esquemas en `src/registro.zig` y ayuda en `src/cli/ayuda.zig`.
- [x] `dry_run` en la respuesta y tope/truncado de items.
- [x] Tests: `zig build test` + `e2e` (19/0) + `usecases` (99/0) + `unix` (134/0, WSL Alpine).
- [x] Documentar `exec` = `cmd.exe` (Windows) en `sys_help(exec)`.

---

## 7. Anexo — Evidencia reproducible (ANTES de la corrección)

Entorno: Windows (win32), binario `mcp-sys/zig-out/bin/sys.exe` **v1.16.0**.
Esta sección conserva la evidencia original de los defectos; la verificación
del estado corregido está en §8.

```text
# lectura por regex de nombres (NATIVO, OK)
sys --search "^[0-9a-f]{8}-[0-9a-f]{4}" --regex --files --path <DIR>
→ {"mode":"files","regex":true,"total":2,"entries":[…]}          # 2 resultados

# list: pattern es GLOB (no regex)
sys --list <DIR> --pattern "* (1)*"   → 1 entrada
sys --list <DIR> --pattern "\d{8}"    → 0 entradas (glob literal)

# search CLI: --mode es ignorado (cae a content)  ← H3
sys --search "^[0-9a-f]{8}-" --regex --mode files --path <DIR>
→ devuelve matches de CONTENIDO (line/col/text), no "entries"

# rm: ruta única, sin glob/regex
sys --sys rm --path "<DIR>\zzz-nope-*.png"                 → Error (glob literal)
sys --sys rm --path "<DIR>\zzz-nope-file.png" --pattern ".*" --regex
                                                           → Error (extras ignorados)

# mv: par único, sin glob/regex; sí renombra 1 archivo y 1 carpeta
sys --sys mv --path "<SB>\a.txt" --dest "<SB>\a-renombrado.txt"   → OK
sys --sys mv --path "<SB>\carpeta" --dest "<SB>\carpeta2"          → OK (dir)
sys --sys mv --path "<SB>\*.jpg" --dest "<SB>\x.jpg"               → Error (glob literal)

# paliativo exec (1 llamada): rename por regex + delete por glob  → OK
exec → powershell … | Rename-Item { $_.Name -replace '…','$1-photo.jpg' }
exec → powershell … | Remove-Item -Force
exec "Remove-Item '<p>' -Force"  → exit 49 (cmd.exe no conoce Remove-Item) ← H6
```

(Resultados obtenidos en sandbox `…\Temp\opencode\sb`; no se tocó `Downloads` ni el código.)

---

## 8. Verificación de la corrección (DESPUÉS)

### 8.1 Build y tests

```text
mcp-sys> zig build test
→ exit 0   (incluye 2 tests nuevos en src/fs/fsdir.zig: rm/mv por glob/regex,
            dry_run, colisión y force)

mcp-sys> powershell -File tests/e2e.ps1
→ PASS=19  FAIL=0

mcp-sys> powershell -File tests/usecases.ps1
→ PASS=99  FAIL=0   (UC8: casos de lote)

mcp-sys> zig build unix        # WSL Alpine, binario musl
→ PASS=134 FAIL=0
```

### 8.2 CLI (Windows, ReleaseFast)

```text
# borrado por glob: dry-run primero
sys --sys rm --path <SB> --glob "*.tmp" --dry-run
→ {"op":"rm","dir":"<SB>","matched":2,"done":0,"skipped":0,
   "dry_run":true,"truncated":false,
   "items":[{"name":"a.tmp","action":"delete"},{"name":"b.tmp","action":"delete"}]}
sys --sys rm --path <SB> --glob "*.tmp"
→ {"op":"rm","matched":2,"done":2,...}

# renombrado por regex con captura
sys --sys mv --path <SB> --pattern "^img_(\d+)\.jpg$" --regex --subst '$1-photo.jpg' --dry-run
→ {"op":"mv","matched":2,"done":0,"dry_run":true,
   "items":[{"name":"img_01.jpg","action":"rename","to":"<SB>\01-photo.jpg"}, ...]}
sys --sys mv ... --subst '$1-photo.jpg'
→ {"op":"mv","done":2,...}   # 01-photo.jpg / 02-photo.jpg

# colisión: aborta ANTES de mover; --force es explícito
sys --sys mv ... (02-photo.jpg ya existe)
→ Error: Ya existe el destino (usa force=true para sobrescribir).  [exit 2]
sys --sys mv ... --force
→ {"op":"mv","done":1,...}   [exit 0]

# list y search coherentes
sys --list <SB> --pattern "^img_\d+" --regex        → total=2
sys --search "^img_" --regex --mode files --path <SB>
→ {"mode":"files","regex":true,"total":2,"entries":[...]}

# errores que antes eran borrados silenciosos
sys --sys rm --path <SB>\single.txt --pattern ".*" --regex
→ Error: ... [exit 2]   # single.txt intacto
sys --sys rm --path <SB> --glob "*.txt" --regex
→ Error: --glob no se combina con --regex; usa --pattern  [exit 2]
```

### 8.3 MCP (JSON-RPC)

```text
sys.exe <- initialize, tools/list
→ 9 tools
  sys props:    dest, dry_run, filter, force, glob, max, name, op, path,
                pattern, regex, subst
  list props:   depth, exclude, max, path, pattern, recursive, regex
  search props: case, context, exclude, glob, max, mode, path, pattern,
                recursive, regex, word

sys.exe <- tools/call sys {op:"rm", path:"<SB>", glob:"*.tmp", dry_run:true}
→ {"matched":2,"done":0,"items":[{"name":"a.tmp","action":"delete"},...]}
  (los .tmp siguen en disco)

emcp (pool persistente) <- tools/call sys {op:"rm",...,dry_run:true}
→ mismo resultado; confirma que el binario registrado es el nuevo.
emcp <- tools/call search {pattern:".*", regex:true, mode:"files"}
→ {"mode":"files","total":3,"entries":[...]}
```

### 8.4 Registro firmado

El binario se reconstruyó, se firmó con la clave del creador
(`%LOCALAPPDATA%\e-mcp\creador.key`, pub `02ac3925…cf9ff`) y se re-registró:

```text
emcp --generar-registro ...\mcp-sys\zig-out\bin\sys.exe --clave <creador.key>
→ firma: firmada

emcp --registrar ...\sys.exe
→ Actualizado 'mcp-sys' v1.16.0 (9 herramientas); Firma: verificada

emcp --verificar
→ 6/6 disponibles (mcp-sys: bin=ok, sha256=ok, firma=verificada)
```

`sha256` del binario de `zig-out` == `sha256` de `mcps/mcp-sys/sys.exe`
(`6f77bb1d…9f33`). La clave privada **no** se guarda en el repo.

### 8.5 Archivos modificados

- `src/fs/fsdir.zig` — regex en `listDir`/`listTree`, lotes, colisión segura.
- `src/fs/fstool.zig` — re-exports + mensajes (`YaExiste`, `DestNoExiste`, …).
- `src/mcp/tool_sys.zig` — parseo MCP de `rm`/`mv`, `escribirLote`.
- `src/mcp/tool_fs.zig` — `list` con `regex`.
- `src/cli/cli_cmd.zig`, `src/cli/cli.zig` — flags y ramas CLI.
- `src/registro.zig`, `src/ayuda.zig` — esquemas y ayuda.
- `tests/usecases.ps1` (UC8), `tests/unix.sh` (lote), `AUDITORIA.md`.
- `emcp/mcps/index.json` — hash/firma de `mcp-sys` actualizados.
