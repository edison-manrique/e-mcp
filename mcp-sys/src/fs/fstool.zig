// Operaciones de archivos y carpetas (sin JSON: devuelven datos
// puros; main.zig los serializa). Topes sanos: lectura 8KB por
// llamada, escritura 100KB, piezas de edit 20KB.
//
// Fase 3 (modularizacion): este archivo es solo el NUCLEO (constantes +
// msgDe) y la FACADE. Las rutas/glob viven en fspath.zig, la IO en fsio.zig,
// la edicion en fsedit.zig, la busqueda en fssearch.zig y el listado en
// fsdir.zig; se re-exportan abajo para que `fstool.X` siga siendo la puerta unica.

const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;
const regex = @import("../regex/regex.zig");

pub const MAX_PATH_LEN: usize = 2000;
pub const MAX_READ_BYTES: usize = 8192;
pub const MAX_WRITE_BYTES: usize = 102400;
pub const MAX_PIECE: usize = 20000;
pub const MAX_LIST: usize = 1000;

pub const WriteMode = enum { create, overwrite, append };

// Mensaje corto y accionable por cada fallo (lo usa main para isError).
pub fn msgDe(err: anyerror) []const u8 {
    return switch (err) {
        error.PathVacio => "Invalid params: path vacío.",
        error.MuyLargo => "Invalid params: path demasiado largo (max 2000).",
        error.PathInvalido => "Invalid params: path con NUL.",
        error.CwdNoExiste => "Invalid params: cwd no existe o no es carpeta.",
        error.RutaPeligrosa => "Ruta peligrosa: rm rechaza raíces (/ C:\\) y '..'.",
        error.FileNotFound => "No existe esa ruta. Tip: usa list para ver la carpeta.",
        error.PathAlreadyExists => "Ya existe (usa mode=overwrite o append).",
        error.AccessDenied, error.PermissionDenied => "Sin permiso para esa ruta.",
        error.IsDir => "Es una carpeta, no un archivo. Tip: usa list.",
        error.NotDir => "No es una carpeta. Tip: usa stat para ver qué es.",
        error.DirNotEmpty => "Carpeta no vacía.",
        error.StreamTooLong => "Demasiado grande (read: sube max_bytes o pagina; edit/write: máx 100KB).",
        error.NoCoincide => "Sin coincidencias de old en el archivo. Tip: lee con read y copia el texto exacto.",
        error.NoUnico => "old no es único (varias coincidencias). Tip: usa occ=N o replace_all=true.",
        error.FuzzyMultiple => "coincide en varias líneas ignorando espacios.",
        error.OldVacio => "Invalid params: old vacío (nada que buscar).",
        error.OccFueraRango => "occ fuera de rango.",
        error.LineaFueraDeRango => "línea fuera de rango. Tip: lee con read para ver el total.",
        error.PatronVacio => "Invalid params: falta pattern.",
        error.PatronLargo => "Invalid params: pattern demasiado largo (max 500).",
        error.RegexGrupo => "regex: '(' sin cerrar.",
        error.RegexClase => "regex: '[' sin cerrar (clase sin cerrar).",
        error.RegexCuant => "regex: cuantificador (* + ? {}) sin nada antes.",
        error.RegexProfundo => "regex: anidamiento demasiado profundo.",
        error.RegexGrande => "regex: patrón demasiado complejo (acorta repeticiones).",
        error.RegexLookbehind => "regex: lookbehind debe tener longitud acotada ((?<=ab), (?<=a{1,3}); no (?<=a+)).",
        error.RegexInvalido => "regex: patrón inválido (¿paréntesis/corchete suelto o rango al revés?).",
        error.FormatoRango => "Invalid params: del debe ser N o A-B (ej. 5, 2-8).",
        error.InsertVacio => "Invalid params: nada que insertar (new vacío).",
        error.EsBinario => "Archivo binario (contiene NUL); read solo lee texto.",
        error.NoUtf8 => "No es UTF-8 válido (¿Latin-1?). Tip: conviértelo a UTF-8.",
        error.LineaMuyLarga => "Línea excede 64KB; el archivo no se pagina por líneas.",
        error.ReadFailed => "Error al leer el archivo.",
        error.MuyGrande => "Invalid params: content excede 100KB.",
        error.NameTooLong => "Nombre demasiado largo.",
        error.SymLinkLoop => "Enlace simbólico circular.",
        error.ReadOnlyFileSystem => "Sistema de archivos de solo lectura.",
        error.OperationUnsupported => "El sistema de archivos no soporta rename atómico sin reemplazo.",
        error.AppendInestable => "El archivo cambió mientras se anexaba (reintentos agotados). Tip: reintenta.",
        error.NoSpaceLeft => "Sin espacio en disco.",
        error.OutOfMemory => "Sin memoria.",
        error.MezclaAbsoluta => "Invalid params: path y dest deben ser ambas absolutas o ambas relativas.",
        error.EsCarpeta => "cp solo copia archivos (para carpetas usa exec: xcopy o cp -r).",
        error.YaExiste => "Ya existe el destino (usa force=true para sobrescribir).",
        error.DestNoExiste => "La carpeta destino no existe.",
        error.DestNoEsCarpeta => "dest debe ser una carpeta existente en modo lote.",
        error.SubstSinRegex => "subst requiere regex=true (reemplazo con $1..$N).",
        error.FaltaDestino => "Falta dest (carpeta) o subst (patrón de renombrado).",
        else => "Error del sistema (no se pudo completar).",
    };
}

// ---------- Re-exports (facade) ----------
// fstool = nucleo (consts + guards) + fspath/fsio + fsedit + fssearch + fsdir.
const fspath = @import("fspath.zig");
const fsio = @import("fsio.zig");
const fsedit = @import("fsedit.zig");
const fssearch = @import("fssearch.zig");
const fsdir = @import("fsdir.zig");

pub const checkPath = fspath.checkPath;
pub const normPath = fspath.normPath;
pub const checkCwd = fspath.checkCwd;
pub const esUtf8 = fspath.esUtf8;
pub const checkRmSafe = fspath.checkRmSafe;
pub const globMatch = fspath.globMatch;
pub const baja = fspath.baja;

pub const openRO = fspath.openRO;
pub const statUno = fspath.statUno;
pub const readAll = fsio.readAll;
pub const Window = fsio.Window;
pub const readWindow = fsio.readWindow;
pub const parseMode = fsio.parseMode;
pub const writeWhole = fsio.writeWhole;
pub const writeWholeInfo = fsio.writeWholeInfo;
pub const WriteOut = fsio.WriteOut;
pub const Via = fsio.Via;
pub const writeAtomic = fsio.writeAtomic;

pub const EditOut = fsedit.EditOut;
pub const EditMode = fsedit.EditMode;
pub const parseEditMode = fsedit.parseEditMode;
pub const Rango = fsedit.Rango;
pub const parseRango = fsedit.parseRango;
pub const FuzzyHit = fsedit.FuzzyHit;
pub const fuzzyLinea = fsedit.fuzzyLinea;
pub const editReplace = fsedit.editReplace;
pub const editReplaceRegex = fsedit.editReplaceRegex;
pub const editSub = fsedit.editSub;
pub const contar = fsedit.contar;
pub const cuentaRegex = fsedit.cuentaRegex;
pub const countOcc = fsedit.countOcc;
pub const countFuzzy = fsedit.countFuzzy;
pub const editInsert = fsedit.editInsert;
pub const editDel = fsedit.editDel;
pub const editDelRegex = fsedit.editDelRegex;
pub const editInsertRegex = fsedit.editInsertRegex;

pub const MAX_PATRON = fssearch.MAX_PATRON;
pub const MAX_MATCH = fssearch.MAX_MATCH;
pub const MAX_SCAN_BYTES = fssearch.MAX_SCAN_BYTES;
pub const MAX_TEXTO_MATCH = fssearch.MAX_TEXTO_MATCH;
pub const MAX_PROF = fssearch.MAX_PROF;
pub const MAX_CTX = fssearch.MAX_CTX;
pub const Match = fssearch.Match;
pub const SearchOut = fssearch.SearchOut;
pub const BuscarOpts = fssearch.BuscarOpts;
pub const freeSearch = fssearch.freeSearch;
pub const buscar = fssearch.buscar;

pub const Entrada = fsdir.Entrada;
pub const ListOut = fsdir.ListOut;
pub const freeList = fsdir.freeList;
pub const listDir = fsdir.listDir;
pub const MAX_PROF_LIST = fsdir.MAX_PROF_LIST;
pub const TreeOut = fsdir.TreeOut;
pub const listTree = fsdir.listTree;
pub const freeTree = fsdir.freeTree;
pub const NombresOut = fsdir.NombresOut;
pub const freeNombres = fsdir.freeNombres;
pub const buscarNombres = fsdir.buscarNombres;
pub const mkdirTodo = fsdir.mkdirTodo;
pub const borrarTodo = fsdir.borrarTodo;
pub const mover = fsdir.mover;
pub const verificarMover = fsdir.verificarMover;
pub const copiar = fsdir.copiar;
pub const LoteOpts = fsdir.LoteOpts;
pub const ItemLote = fsdir.ItemLote;
pub const LoteOut = fsdir.LoteOut;
pub const freeLote = fsdir.freeLote;
pub const borrarCoincidentes = fsdir.borrarCoincidentes;
pub const renombrarCoincidentes = fsdir.renombrarCoincidentes;
