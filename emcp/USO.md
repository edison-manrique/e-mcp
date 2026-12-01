# Guía rápida: usar `emcp`

Me llamas por protocolo MCP (`tools/call`). Nunca por terminal.

`emcp` **no tiene herramientas propias** (salvo las de registro): expone
las herramientas de los MCPs que estén **registrados** en `mcps/index.json`.
Si `tools/list` no trae una herramienta, su MCP aún no está registrado.

## Herramientas de registro (siempre presentes)

### `registrados`

```json
{"name": "registrados", "arguments": {}}
```

Lista los MCPs registrados: nombre, versión, tipo, disponibilidad, integridad
(`sha256`) y estado de la firma. Úsala antes de llamar para saber qué hay.

### `registrar`

```json
{"name": "registrar", "arguments": {"origen": "../mcp-time/zig-out/bin/world-time.exe"}}
{"name": "registrar", "arguments": {"origen": "https://ejemplo/mi-mcp.exe"}}
```

- `origen` (obligatorio): ruta local (`file://` incluido) o URL `https://`.
- `nombre`, `tipo` (`auto`|`mcp`), `sha256`, `forzar` (opcionales). Registrar un
  `origen` cuyo nombre ya existe **actualiza** el MCP; `forzar` ya no es necesario.
- Requiere el **`<bin>.registro.json`** hermano del binario. Se valida el
  `sha256` del binario y se **exige** la firma, que debe venir del **creador
  verificado** (Schnorr BIP-340). Sin firma válida → `isError` y **no** se instala.
- El binario debe hablar MCP (`initialize` + `tools/list`).

Genera el registro con `emcp --generar-registro <bin> --clave <hex>` (ver README).

### `desregistrar`

```json
{"name": "desregistrar", "arguments": {"nombre": "mcp-time"}}
```

Borra su carpeta en `mcps/` y su entrada del índice.

Tras registrar o desregistrar, **reconecta** el cliente MCP para ver la lista
nueva (en la sesión en curso ya queda activo).

## Herramientas de los MCPs registrados

Los esquemas y la ayuda viven en cada MCP. Documentación por proyecto:

| MCP | Herramientas (consulta su `*_help`) | Docs |
|-----|-----------------------------------|------|
| `mcp-time` | `time`, `fecha`, `dif`, `laborable`, `detalle`, `epoca`, `formato`, `get_lima_time`, `time_help` | `../mcp-time/README.md` |
| `mcp-math` | `calc`, `big`, `math_help` | `../mcp-math/README.md` |
| `mcp-sys` | `exec`, `job`, `read`, `write`, `edit`, `list`, `search`, `sys`, `sys_help` | `../mcp-sys/README.md` |
| `mcp-crypto` | `derivar`, `generar`, `mnemonico`, `firmar`, `verificar`, `vanity`, `puzzle`, `entropia`, `crypto_help` | `../mcp-crypto/README.md` |
| `mcp-ml` | `chaos_lorenz`, `sindy`, `svd`, `sequence`, `dmd`, `pinv`, `model_load`, `koopman`, `koopman_predict`, `koopman_load_predict`, `pdefind`, `ml_help` | `../mcp-ml/README.md` |
| `mcp-runner` | `run_code`, `runner_help` | `../mcp-runner/README.md` |

Dentro de cada MCP, la herramienta `*_help` explica parámetros y
ejemplos: pídela con `topic="all"` para el índice y con un `topic` concreto
para la rama.

## Recetas útiles

```json
{"name": "registrados", "arguments": {}}
{"name": "registrar", "arguments": {"origen": "..\\mcp-crypto\\zig-out\\bin\\mcp-crypto.exe"}}
{"name": "time", "arguments": {"zone": "Lima", "format": "iso"}}
{"name": "calc", "arguments": {"expr": "2^10 + sqrt(16)"}}
{"name": "time_help", "arguments": {"topic": "all"}}
```

> Registrar un `origen` cuyo nombre ya existe **actualiza** el MCP (no da error);
> `forzar` se acepta pero ya no es necesario.

## Si algo falla

- `"isError": true` = error explicado en `text` (mensaje corto y accionable).
- `Herramienta desconocida` = ese MCP no está registrado: usa `registrados`.
- Un MCP registrado que no aparece disponible: su binario ya no está en
  `mcps/<nombre>/`, o su `sha256`/firma no coinciden (fue sustituido). Vuelve a
  registrarlo; si persiste, diagnostica con `emcp --verificar` (CLI).
- `Invalid params: ...` (`-32602`): faltan `params`/`name` o `arguments` no es
  objeto; corrígelo y reintenta (no se ejecuta ningún MCP).
