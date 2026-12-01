# Tests de `mcp-runner`

Batería de pruebas del worker MCP `mcp-runner` (protocolo JSON-RPC por stdio).
Todas las rutas del ejecutable son relativas a esta carpeta
(`../zig-out/bin/mcp-runner.exe`), así que no hace falta editar nada.

Requisitos: `mcp-runner.exe` compilado (`cd ..; zig build`; ya usa
ReleaseFast),
y los compiladores/runtimes que se quieran probar (`rustc`, `zig`, `gcc`/`g++`,
`python`, `bun`).

## Scripts

| Script | Qué verifica |
| --- | --- |
| `battery.ps1` | Batería principal (30 casos): los 7 lenguajes, stdout/stderr/exit, errores de compilación, **timeout que mata procesos colgados**, `max_bytes`, `file` + inferencia, validación, protocolo (ids, `-32600/-32701`), JSON multilínea, unicode y ramdisk. |
| `extreme.py` | Casos extremos: payloads de 80 KB/200 KB, salida ~1 MB y >1 MB, `max_bytes` en frontera UTF-8, `lang` con mayúsculas, notificaciones, 20 llamadas seguidas, 4 clientes concurrentes, ramdisk inexistente, `file` que es un directorio, eco de `protocolVersion` y suelo del timeout de compilación. |
| `orphan.py` | **Árbol de procesos**: un programa que lanza un descendiente de larga duración (que hereda los pipes). Verifica que el runner responde (no se cuelga) y que no quedan procesos huérfanos, gracias al Job Object. |
| `encoding.py` | Bytes crudos: caracteres de control, NUL, UTF-8 inválido, unicode y escapes. Comprueba que la respuesta JSON interna sigue siendo válida. |
| `leak.py` | **Fugas de disco**: tras 30 ejecuciones Rust y 3 timeouts, el ramdisk queda vacío (no deja `.pdb`/`.rcgu.o`) y el espacio libre no baja. |
| `timing.py` | Mide tiempos de compilación+ejecución por lenguaje (útil para calibrar el timeout). |
| `safe.ps1` / `safe2.ps1` | Pruebas de timeout con muerte forzada del árbol de procesos (para que el test nunca se cuelgue). |
| `timeout.ps1` | Prueba centrada en `timeout_ms` con procesos en bucle infinito. |

## Cómo ejecutarlos

```powershell
cd mcp-runner

# Batería principal (PowerShell)
powershell -NoProfile -ExecutionPolicy Bypass -File .\test\battery.ps1

# Pruebas extremas / árbol de procesos / fugas / encoding (Python)
$env:PYTHONIOENCODING="utf-8"
python .\test\extreme.py
python .\test\orphan.py
python .\test\encoding.py
python .\test\leak.py
python .\test\timing.py

# Timeout a prueba de cuelgues
powershell -NoProfile -ExecutionPolicy Bypass -File .\test\safe.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File .\test\safe2.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File .\test\timeout.ps1
```

## Notas

- Los tests usan el ramdisk por defecto `R:\runner`; crea el disco RAM o ajusta
  el parámetro `ramdisk` de las llamadas.
- `battery.ps1` escribe/lee UTF-8 explícitamente en `stdin`/`stdout` del proceso
  (si no, PowerShell 5.1 corrompe el unicode y da falsos negativos).
- Se ejecutan a través de **stdio MCP real**, no por CLI, porque en PowerShell el
  paso de `--code` se mangla con el quoting.
