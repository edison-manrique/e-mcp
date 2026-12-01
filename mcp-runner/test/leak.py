import json, subprocess, os, glob

EXE = str(__import__("pathlib").Path(__file__).resolve().parent.parent / "zig-out" / "bin" / "mcp-runner.exe")
RAM = r"R:\runner"

def call(name, args, timeout=120):
    r = {"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":name,"arguments":args}}
    p = subprocess.run([EXE], input=(json.dumps(r,ensure_ascii=True)+"\n").encode(), stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=timeout)
    return p.stdout

def files():
    return sorted(os.listdir(RAM)) if os.path.isdir(RAM) else []

def free():
    import ctypes
    ctypes.windll.kernel32.GetDiskFreeSpaceExW(RAM, None, None, ctypes.byref(ctypes.c_ulonglong()))
    # simpler: use shutil.disk_usage
    import shutil
    return shutil.disk_usage(RAM).free

print("antes:", free(), "archivos:", len(files()))

N = 30
ok = 0
for i in range(N):
    o = call("run_code", {"code": f'fn main(){{println!("leak{i}");}}', "lang": "rust"})
    j = json.loads(json.loads(o.decode())["result"]["content"][0]["text"])
    if f"leak{i}" in j["stdout"]:
        ok += 1

print(f"{ok}/{N} ejecuciones OK")
left = files()
print("archivos tras 30 runs:", len(left), left[:10])
print("despues:", free())

# tambien con timeouts (deja .rcgu.o si no se limpian)
for i in range(3):
    call("run_code", {"code": 'fn main(){ loop {} }', "lang": "rust", "timeout_ms": 1500})
print("archivos tras 3 timeouts:", len(files()), files()[:10])
print("despues de timeouts:", free())
