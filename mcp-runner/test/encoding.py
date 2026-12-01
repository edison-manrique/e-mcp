import json, subprocess, sys

EXE = str(__import__("pathlib").Path(__file__).resolve().parent.parent / "zig-out" / "bin" / "mcp-runner.exe")

def call(name, args, timeout=90):
    req = {"jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": {"name": name, "arguments": args}}
    data = (json.dumps(req, ensure_ascii=True) + "\n").encode("ascii")
    p = subprocess.run([EXE], input=data, stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=timeout)
    return p.stdout

def inner(out):
    outer = json.loads(out.decode("utf-8"))
    return json.loads(outer["result"]["content"][0]["text"])

def show(label, val):
    sys.stdout.buffer.write((label + ": " + ascii(val) + "\n").encode("ascii", "backslashreplace"))

print("=== 1. control chars ===")
code = 'fn main(){ for c in [1u8,2,7,8,11,12,27,31] { print!("{}", c as char); } print!("END"); }'
out = call("run_code", {"code": code, "lang": "rust"})
sys.stdout.buffer.write(b"  raw: " + out[-160:] + b"\n")
try:
    j = inner(out)
    show("  PARSED stdout", j["stdout"])
except Exception as e:
    print("  PARSE FAIL:", e)

print("=== 2. unicode ===")
code = 'fn main(){ println!("\\u{00f1} \\u{4e2d}\\u{6587} \\u{1F600}"); }'
out = call("run_code", {"code": code, "lang": "rust"})
try:
    j = inner(out)
    show("  PARSED stdout", j["stdout"])
except Exception as e:
    print("  PARSE FAIL:", e)

print("=== 3. invalid utf-8 (0xFF) ===")
code = 'fn main(){ use std::io::Write; std::io::stdout().write_all(&[0xFF,0xFE,0x41]).unwrap(); }'
out = call("run_code", {"code": code, "lang": "rust"})
try:
    j = inner(out)
    show("  PARSED stdout", j["stdout"])
except Exception as e:
    print("  PARSE FAIL:", e)

print("=== 4. newline/tab/quote/backslash ===")
code = 'fn main(){ println!("a\\tb\\"c\\\\d\\ne"); }'
out = call("run_code", {"code": code, "lang": "rust"})
try:
    j = inner(out)
    show("  PARSED stdout", j["stdout"])
except Exception as e:
    print("  PARSE FAIL:", e)

print("=== 5. nulo (0x00) ===")
code = 'fn main(){ use std::io::Write; std::io::stdout().write_all(&[0x00,0x41]).unwrap(); }'
out = call("run_code", {"code": code, "lang": "rust"})
try:
    j = inner(out)
    show("  PARSED stdout", j["stdout"])
except Exception as e:
    print("  PARSE FAIL:", e)

print("=== 6. ceros y emoji mezclados ===")
code = 'fn main(){ use std::io::Write; std::io::stdout().write_all("ok\\u{1F600}fin".as_bytes()).unwrap(); std::io::stdout().write_all(&[0x01]).unwrap(); std::io::stdout().write_all("z".as_bytes()).unwrap(); }'
out = call("run_code", {"code": code, "lang": "rust"})
try:
    j = inner(out)
    show("  PARSED stdout", j["stdout"])
except Exception as e:
    print("  PARSE FAIL:", e)
