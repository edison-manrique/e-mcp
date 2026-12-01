#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Prueba de procesos huérfanos / nietos.

Un programa que lanza un proceso descendiente de larga duracion puede dejar
el pipe de stdout heredado abierto. Entonces, aunque el runner mate al hijo
directo, la lectura del pipe nunca ve EOF y el runner se CUELGA.

Se comparan dos variantes:
  A) nieto con stdio heredado  -> historicamente colgaba el runner
  B) nieto con stdio = null    -> no hereda el pipe
"""
import json, os, subprocess, sys, threading, time, uuid

EXE = str(__import__("pathlib").Path(__file__).resolve().parent.parent / "zig-out" / "bin" / "mcp-runner.exe")

MARK_A = "MCPRUNNER_ORPH_" + uuid.uuid4().hex[:12]


def send_and_read(payload, overall=25.0):
    """Lanza el runner, envia payload y lee lineas hasta la respuesta id=1."""
    p = subprocess.Popen([EXE], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                         stderr=subprocess.PIPE)
    lines = []
    done = threading.Event()

    def reader():
        for raw in p.stdout:
            lines.append(raw.decode("utf-8", "replace"))
            if '"id":2' in lines[-1]:
                done.set()

    t = threading.Thread(target=reader, daemon=True)
    t.start()
    p.stdin.write(payload.encode("utf-8"))
    p.stdin.flush()
    got = done.wait(overall)
    elapsed = None
    if got:
        try:
            p.stdin.close()
        except Exception:
            pass
        p.wait(timeout=5)
    else:
        # el runner sigue colgado: matamos todo su arbol
        subprocess.run(["taskkill", "/PID", str(p.pid), "/T", "/F"],
                       capture_output=True)
    return got, lines, p.pid


def survivors(marker):
    ps = ("Get-CimInstance Win32_Process -Filter \"Name='cmd.exe'\" | "
          "Where-Object { $_.CommandLine -like '*%s*' } | "
          "Select-Object -ExpandProperty ProcessId" % marker)
    r = subprocess.run(["powershell", "-NoProfile", "-Command", ps],
                       capture_output=True, text=True)
    return [x for x in r.stdout.split() if x.strip()]


def init_msg():
    return json.dumps({"jsonrpc": "2.0", "id": 1, "method": "initialize",
                       "params": {"protocolVersion": "2024-11-05",
                                  "capabilities": {},
                                  "clientInfo": {"name": "t", "version": "1"}}}) + "\n"


def call_msg(code, timeout_ms):
    body = {"jsonrpc": "2.0", "id": 2, "method": "tools/call",
            "params": {"name": "run_code",
                       "arguments": {"code": code, "lang": "rust",
                                     "timeout_ms": timeout_ms}}}
    return json.dumps(body, separators=(",", ":")) + "\n"


def main():
    fails = 0

    # Variante A: el nieto hereda stdout/stderr (default de Rust).
    code_a = (
        "use std::process::Command;\n"
        "fn main(){\n"
        "    Command::new(\"cmd\").args([\"/c\",\"set %s=1 & ping -n 90 127.0.0.1 > NUL\"]).spawn().unwrap();\n"
        "    loop {}\n"
        "}\n" % MARK_A
    )
    t0 = time.time()
    got, lines, pid = send_and_read(init_msg() + call_msg(code_a, 2000))
    el = time.time() - t0
    print("A) nieto hereda stdio: respondio=%s en %.1fs" % (got, el))
    if got:
        print("   respuesta:", (lines[-1].strip()[:200] if lines else "(vacia)"))
    else:
        print("   [FAIL] el runner se colgo (nieto mantiene el pipe abierto)")
        fails += 1
    time.sleep(0.5)
    s = survivors(MARK_A)
    print("   procesos cmd con marca A que sobreviven:", s)
    for x in s:
        subprocess.run(["taskkill", "/PID", x, "/T", "/F"], capture_output=True)
    if s:
        print("   [FAIL] quedaron procesos huerfanos")
        fails += 1

    print()
    # Variante B: el nieto NO hereda el pipe.
    code_b = (
        "use std::process::Command;\n"
        "use std::process::Stdio;\n"
        "fn main(){\n"
        "    Command::new(\"cmd\").args([\"/c\",\"ping -n 90 127.0.0.1 > NUL\"])\n"
        "        .stdout(Stdio::null()).stderr(Stdio::null()).spawn().unwrap();\n"
        "    loop {}\n"
        "}\n"
    )
    t0 = time.time()
    got, lines, pid = send_and_read(init_msg() + call_msg(code_b, 2000))
    el = time.time() - t0
    print("B) nieto sin heredar stdio: respondio=%s en %.1fs" % (got, el))
    if got:
        print("   respuesta:", (lines[-1].strip()[:200] if lines else "(vacia)"))
    else:
        print("   [FAIL] el runner se colgo")
        fails += 1

    print()
    print("RESUMEN: FAIL=%d" % fails)
    return 1 if fails else 0


if __name__ == "__main__":
    sys.exit(main())
