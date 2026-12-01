# e-mcp

Orquestador dinámico de servidores **MCP (Model Context Protocol)** por `stdio` y colección de servidores MCP de alto rendimiento escritos en **Zig 0.17.0**.

## Estructura del proyecto

| Módulo | Descripción |
| :--- | :--- |
| `emcp/` | Orquestador MCP dinámico con pool de workers persistentes, `emcp.search` y verificación de firmas Schnorr (BIP-340). Ver [emcp/README.md](emcp/README.md). |
| `mcp-crypto/` | Herramientas criptográficas y librería `secp256k1-fast` (Schnorr, ECDSA, BIP-32/39, direcciones, AEAD). Ver [mcp-crypto/README.md](mcp-crypto/README.md). |
| `mcp-math/` | Calculadora avanzada, enteros de precisión arbitraria, conteo/detección de primos (`prime_count` Cantor-Primorial Wheel-30, `prime_check` Miller-Rabin + Pollard's Rho) y curvas elípticas. Ver [mcp-math/README.md](mcp-math/README.md). |
| `mcp-ml/` | Descubrimiento simbólico (SINDy/STLSQ), Koopman/EDMD, DMD, SVD, SequenceAI y PDE-FIND. Ver [mcp-ml/README.md](mcp-ml/README.md). |
| `mcp-runner/` | Compilación y ejecución rápida de código (Rust, Zig, C, C++, Python, TS, JS) en disco RAM. Ver [mcp-runner/README.md](mcp-runner/README.md). |
| `mcp-sys/` | Herramientas de sistema, búsqueda en archivos y ejecución controlada de comandos. Ver [mcp-sys/README.md](mcp-sys/README.md). |
| `mcp-time/` | Zonas horarias, fechas en español, días laborables/feriados, épocas y formato `strftime`. Ver [mcp-time/README.md](mcp-time/README.md). |

## Requisitos

- **Zig 0.17.0**

## Compilación Release (sin `.pdb`) y registro

Los binarios compilados en modo `ReleaseFast` (con `strip = true` y sin `.pdb`) y sus manifiestos `.registro.json` firmados se generan en `release/bin/`:

```sh
zig build -Doptimize=ReleaseFast --prefix release
```

Para verificar o registrar los servidores en el orquestador `emcp`:

```bat
cd release\bin
emcp --registrar mcp-math.exe
emcp --registrar mcp-crypto.exe
emcp --registrar mcp-runner.exe
emcp --registrar mcp-sys.exe
emcp --registrar mcp-time.exe
emcp --registrar mcp-ml.exe
emcp --verificar
```

## Uso rápido con `emcp`

Configura `emcp` como servidor MCP local en tu cliente:

### Antigravity IDE (`~/.gemini/config/mcp_config.json`)

```json
{
  "mcpServers": {
    "emcp": {
      "command": "c:\\EMC\\GDRIVE\\app-center\\GITHUB\\e-mcp\\release\\bin\\emcp.exe",
      "args": []
    }
  }
}
```

### OpenCode (`~/.config/opencode/opencode.jsonc`)

```json
{
  "$schema": "https://opencode.ai/config.json",
  "mcp": {
    "emcp": {
      "type": "local",
      "command": ["C:\\EMC\\GDRIVE\\app-center\\GITHUB\\e-mcp\\release\\bin\\emcp.exe"],
      "environment": {
        "EMCP_TIMEOUT_MS": "300000"
      },
      "enabled": true
    }
  }
}
```

> Si agregas `release\bin` al `PATH` (`setx PATH "%PATH%;C:\EMC\GDRIVE\app-center\GITHUB\e-mcp\release\bin"`), también puedes usar `"command": ["emcp"]`.

## Licencia

Distribuido bajo la licencia **Apache 2.0**. Consulta el archivo [LICENSE](LICENSE) para más detalles.
