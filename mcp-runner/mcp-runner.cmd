@echo off
rem Lanzador del servidor MCP "mcp-runner".
rem Llama al programa real dentro de su propia carpeta, sin rutas absolutas:
rem %~dp0 es la carpeta donde vive este archivo.
"%~dp0zig-out\bin\mcp-runner.exe" %*
