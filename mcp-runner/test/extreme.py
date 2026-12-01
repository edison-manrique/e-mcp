import json, subprocess, sys, time, os, threading

EXE = str(__import__("pathlib").Path(__file__).resolve().parent.parent / "zig-out" / "bin" / "mcp-runner.exe")
PASS = 0
FAIL = 0

def run_raw(data_bytes, timeout=120):
    p = subprocess.run([EXE], input=data_bytes, stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=timeout)
    return p.stdout, p.stderr

def reqs(*jsons):
    return ("\n".join(jsons) + "\n").encode("utf-8")

def call(name, args, timeout=120, id=1):
    r = {"jsonrpc":"2.0","id":id,"method":"tools/call","params":{"name":name,"arguments":args}}
    out, err = run_raw((json.dumps(r, ensure_ascii=True)+"\n").encode("utf-8"), timeout)
    return out

def parses(out):
    lines = [l for l in out.decode("utf-8", "replace").split("\n") if l.strip()]
    return [json.loads(l) for l in lines]

def inner(out, idx=0):
    o = parses(out)[idx]
    return json.loads(o["result"]["content"][0]["text"])

def check(name, cond, detail=""):
    global PASS, FAIL
    if cond:
        PASS += 1
        print(f"  [PASS] {name}")
    else:
        FAIL += 1
        print(f"  [FAIL] {name}  {detail}")

print("=== A. payload grande (code ~80KB) ===")
big = "// " + ("x"*80000) + "\nfn main(){ println!(\"bigok\"); }"
out = call("run_code", {"code": big, "lang": "rust"})
try:
    j = inner(out); check("80KB code ejecuta", "bigok" in j["stdout"], j)
except Exception as e:
    check("80KB code ejecuta", False, f"{e} :: {out[:120]}")

print("=== B. payload ~200KB ===")
big2 = "// " + ("y"*200000) + "\nfn main(){ println!(\"hugeok\"); }"
out = call("run_code", {"code": big2, "lang": "rust"})
try:
    j = inner(out); check("200KB code ejecuta", "hugeok" in j["stdout"], str(j)[:80])
except Exception as e:
    check("200KB code ejecuta", False, f"{e} :: {out[:120]}")

print("=== C. salida masiva ~900KB (< cap 1MB) ===")
code = 'fn main(){ for _ in 0..90000 { println!("0123456789"); } }'
out = call("run_code", {"code": code, "lang": "rust"}, timeout=180)
try:
    j = inner(out)
    n = len(j["stdout"])
    check("salida ~990KB completa", n >= 900000, n)
except Exception as e:
    check("salida ~990KB completa", False, f"{e}")

print("=== D. salida > cap 1MB (debe acotar, no OOM) ===")
code = 'fn main(){ for _ in 0..400000 { println!("0123456789"); } }'
out = call("run_code", {"code": code, "lang": "rust"}, timeout=180)
try:
    j = inner(out)
    check(">1MB se acota", len(j["stdout"]) <= 1000000 and j["stderr"] != "", j["stderr"][:60])
except Exception as e:
    check(">1MB se acota", False, f"{e}")

print("=== E. max_bytes con multibyte ===")
code = 'fn main(){ for _ in 0..1000 { print!("\\u{00e9}"); } }'
out = call("run_code", {"code": code, "lang": "rust", "max_bytes": 5})
try:
    j = inner(out)
    check("max_bytes en frontera UTF-8", j["stdout"] == "\u00e9\u00e9", repr(j["stdout"]))
except Exception as e:
    check("max_bytes en frontera UTF-8", False, f"{e}")

print("=== F. code vacio ===")
out = call("run_code", {"code": "", "lang": "rust"})
try:
    o = parses(out)[0]
    check("code vacio -> isError", o["result"].get("isError") is True, o)
except Exception as e:
    check("code vacio -> isError", False, f"{e} :: {out[:120]}")

print("=== G. lang con mayusculas (Rust) ===")
out = call("run_code", {"code": 'fn main(){println!("x");}', "lang": "Rust"})
try:
    j = inner(out)
    check("lang 'Rust' tolerante", "x" in j["stdout"], j)
except Exception as e:
    check("lang 'Rust' tolerante", False, f"{e} :: {out[:160]}")

print("=== H. notificacion sin id (no debe responder) ===")
n1 = '{"jsonrpc":"2.0","method":"notifications/initialized"}'
n2 = '{"jsonrpc":"2.0","id":5,"method":"ping"}'
out, _ = run_raw(reqs(n1, n2))
lines = [l for l in out.decode().split("\n") if l.strip()]
check("notif ignorada, ping responde", len(lines) == 1 and '"id":5' in lines[0], lines)

print("=== I. tools/call sin id (no responde) ===")
c = json.dumps({"jsonrpc":"2.0","method":"tools/call","params":{"name":"run_code","arguments":{"code":'fn main(){println!("z");}',"lang":"rust"}}}, ensure_ascii=True)
out, _ = run_raw(reqs(c))
check("tools/call sin id -> silencio", out.strip() == b"", out[:120])

print("=== J. 20 llamadas secuenciales ===")
reqlist = []
for i in range(20):
    reqlist.append(json.dumps({"jsonrpc":"2.0","id":i,"method":"tools/call","params":{"name":"run_code","arguments":{"code":f'fn main(){{println!("n{i}");}}',"lang":"rust"}}}, ensure_ascii=True))
out, _ = run_raw(reqs(*reqlist), timeout=600)
ps = parses(out)
check("20 respuestas", len(ps) == 20, len(ps))
check("20 ids correctos", all(ps[i]["id"] == i for i in range(20)))

print("=== K. dos clientes concurrentes ===")
results = {}
def client(k):
    try:
        o = call("run_code", {"code": f'fn main(){{println!("c{k}");}}', "lang":"rust"}, timeout=180)
        results[k] = inner(o)["stdout"].strip()
    except Exception as e:
        results[k] = f"ERR {e}"
ths = [threading.Thread(target=client, args=(k,)) for k in range(4)]
[t.start() for t in ths]; [t.join() for t in ths]
check("4 clientes concurrentes OK", all(results.get(k) == f"c{k}" for k in range(4)), results)

print("=== L. sin salto de linea final ===")
code = 'fn main(){ print!("no-newline"); }'
out = call("run_code", {"code": code, "lang": "rust"})
try:
    j = inner(out); check("sin newline final", j["stdout"] == "no-newline", repr(j["stdout"]))
except Exception as e:
    check("sin newline final", False, f"{e}")

print("=== M. ramdisk inexistente (se crea) ===")
out = call("run_code", {"code": 'fn main(){println!("rd");}', "lang":"rust", "ramdisk": r"R:\runner_nuevo_dir"})
try:
    j = inner(out); check("ramdisk se crea", "rd" in j["stdout"], j)
except Exception as e:
    check("ramdisk se crea", False, f"{e}")

print("=== N. file que es un directorio ===")
out = call("run_code", {"file": r"C:\Windows"})
try:
    o = parses(out)[0]
    check("file dir -> isError", o["result"].get("isError") is True, o)
except Exception as e:
    check("file dir -> isError", False, f"{e} :: {out[:160]}")

print("=== O. initialize eco de protocolVersion ===")
init = '{"jsonrpc":"2.0","id":7,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"t","version":"1"}}}'
out, _ = run_raw(reqs(init))
try:
    o = parses(out)[0]
    check("initialize eco de version", o["result"]["protocolVersion"] == "2025-06-18", o["result"].get("protocolVersion"))
except Exception as e:
    check("initialize eco de version", False, f"{e} :: {out[:160]}")

print("=== P. timeout corto no rompe la compilacion (suelo de compilacion) ===")
code = 'const std=@import("std"); pub fn main() !void { std.debug.print("ok\\n", .{}); }'
out = call("run_code", {"code": code, "lang": "zig", "timeout_ms": 800}, timeout=120)
try:
    j = inner(out)
    check("zig timeout_ms=800 compila y corre", j["exit"] == 0 and "ok" in j["stderr"], str(j)[:140])
except Exception as e:
    check("zig timeout_ms=800 compila y corre", False, f"{e} :: {out[:160]}")

print("=== Q. path larguisimo no debe crashear (buffer fijo del std) ===")
# El std de Zig usa un buffer de pila de 32767 wchars; un path mayor desbordaba.
out = call("run_code", {"file": "x" * 70000}, timeout=60)
try:
    o = parses(out)[0]
    check("file path >32767 -> isError sin crash", o["result"].get("isError") is True, o)
except Exception as e:
    check("file path >32767 -> isError sin crash", False, f"{e} :: {out[:160]}")

print(f"\nRESUMEN: PASS={PASS} FAIL={FAIL}")
