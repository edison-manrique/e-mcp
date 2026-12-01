# Corre tests/unix.sh dentro de WSL (p.ej. Alpine/musl) usando el binario
# indicado. Sin ficheros temporales intermedios:
#   - El binario se ejecuta DIRECTO desde /mnt/c (no se copia a /tmp).
#   - La salida se lee por el pipe de wsl.exe (el harness captura la salida
#     de `sys` en variables, asi que el tool nunca escribe al pipe; sin
#     truncamiento). Probado: 3/3 corridas completas.
#   - El harness es LF (ver .gitattributes), asi que no hace falta `sed`.
#   - El propio harness pone sus temporales en RAM (/dev/shm, tmpfs).
#
# Uso:
#   powershell -File tests/unix-wsl.ps1 -Bin <ruta windows al sys(musl)> [-Distro Alpine]
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$Bin,
    [string]$Distro = "Alpine"
)

$ErrorActionPreference = "Stop"

function To-Wsl([string]$p) {
    $full = [IO.Path]::GetFullPath($p)
    $drive = $full.Substring(0, 1).ToLower()
    $rest = $full.Substring(2).Replace('\', '/')
    return "/mnt/$drive$rest"
}

if (-not (Test-Path -LiteralPath $Bin)) { Write-Error "No existe el binario: $Bin" }

$binWsl = To-Wsl $Bin
$shWsl = To-Wsl (Join-Path $PSScriptRoot 'unix.sh')

# Distros disponibles (la salida de wsl puede venir UTF-16: se limpia).
$distros = @((wsl.exe -l -q 2>$null) -replace "`0", "") |
    ForEach-Object { ($_ -replace '[^\w\.\-]', '').Trim() } |
    Where-Object { $_ }
if ($distros -notcontains $Distro) {
    Write-Error "Distro WSL '$Distro' no encontrada. Disponibles: $($distros -join ', ')"
}

Write-Host "=== WSL($Distro) con $binWsl ==="
# sh <harness> <binario>: sin `sh -c` (evita comillas) y sin copiar nada.
$out = & wsl.exe -d $Distro -e sh $shWsl $binWsl 2>&1
$text = ($out | ForEach-Object { "$_" }) -join "`n"
Write-Host $text

$fails = ([regex]::Matches($text, '(?m)^FAIL')).Count
$pass = ([regex]::Matches($text, '(?m)^PASS')).Count
Write-Host "=== WSL($Distro): PASS=$pass FAIL=$fails ==="
if ($fails -gt 0) { exit 1 } else { exit 0 }
