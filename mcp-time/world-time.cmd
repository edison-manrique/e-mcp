@echo off
rem Lanzador del servidor MCP "world-time".
rem Llama al programa real dentro de su propia carpeta, sin rutas absolutas:
rem %~dp0 es la carpeta donde vive este archivo.
"%~dp0zig-out\bin\world-time.exe" %*
