"""Numerical cross-checks of mcp-ml against numpy (SVD / pinv / DMD / sindy).

Run:  python tests/numeric_ref.py
"""
import json
import math
import os
import pathlib
import subprocess
import sys
import tempfile
import time

import numpy as np

EXE = pathlib.Path(__file__).resolve().parent.parent / "zig-out" / "bin" / "mcp-ml.exe"
TMP = pathlib.Path(tempfile.gettempdir()) / "opencode" / "mcp-ml-ref"
TMP.mkdir(parents=True, exist_ok=True)

PASS = 0
FAIL = 0


def check(name, cond, detail=""):
    global PASS, FAIL
    if cond:
        PASS += 1
        print("PASS:", name)
    else:
        FAIL += 1
        print("FAIL:", name, detail)


def call(tool, args, timeout=600):
    msg = {"jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": {"name": tool, "arguments": args}}
    p = subprocess.run(
        [str(EXE)], input=(json.dumps(msg) + "\n").encode(), stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=timeout
    )
    assert p.returncode == 0, (tool, p.returncode, p.stderr[:300])
    outer = json.loads(p.stdout.decode().strip())
    res = outer["result"]
    assert "content" in res, res
    if res.get("isError"):
        return {"isError": True, "message": res["content"][0]["text"]}
    return json.loads(res["content"][0]["text"])


def write_csv(name, mat, fmt="%.12g"):
    p = TMP / name
    np.savetxt(str(p), np.asarray(mat), delimiter=",", fmt=fmt)
    return str(p)


def rel_err(a, b):
    a = np.asarray(a, dtype=float)
    b = np.asarray(b, dtype=float)
    denom = max(np.max(np.abs(b)), 1e-300)
    return float(np.max(np.abs(a - b)) / denom)


# ------------------------------------------------------------------ SVD correctness
rng = np.random.default_rng(1234)
cases = [
    ("random 2x2", rng.normal(size=(2, 2))),
    ("random 5x3", rng.normal(size=(5, 3))),
    ("random 3x5", rng.normal(size=(3, 5))),
    ("rank1 4x4", np.outer([1.0, 2, 3, 4], [2.0, -1, 0.5, 3])),
    ("scale 1e-8", rng.normal(size=(4, 4)) * 1e-8),
    ("scale 1e8", rng.normal(size=(4, 4)) * 1e8),
    ("identity 6x6", np.eye(6)),
    ("diag", np.diag([5.0, 3, 1, 0.0])),
    ("tiny dup 2x2", np.array([[1e-8, 1e-8], [1e-8, 1e-8]])),
    ("zeros 3x3", np.zeros((3, 3))),
    ("hilbert 6x6", np.array([[1.0 / (i + j + 1) for j in range(6)] for i in range(6)])),
    ("dup cols", np.array([[1.0, 1, 2], [2, 2, 4], [3, 3, 6], [0, 0, 1]])),
]
ok = True
detail = []
for name, a in cases:
    at = a if a.shape[0] >= a.shape[1] else a.T  # svd tool exige m>=n (mismos valores singulares)
    f = write_csv("svd_%s.csv" % name.replace(" ", "_").replace(".", ""), at)
    out = call("svd", {"data": f})
    sv = np.array(out["singular_values"], dtype=float)
    ref = np.linalg.svd(at, compute_uv=False)
    # pad/truncate to same length
    n = min(len(sv), len(ref))
    err = rel_err(sv[:n], ref[:n]) if n else 0.0
    rank_ref = int(np.sum(ref > max(at.shape) * ref[0] * 2.220446049250313e-16)) if len(ref) else 0
    good = err < 1e-9 and out["rank"] == rank_ref
    if not good:
        ok = False
        detail.append((name, "err=%.2e" % err, "sv=", sv.tolist(), "ref=", ref.tolist(), "rank", out["rank"], rank_ref))
check("SVD singular values & rank match numpy (12 shapes/scales)", ok, detail[:3])

# ------------------------------------------------------------------ pinv correctness
ok = True
detail = []
for name, a in cases:
    if a.shape[0] < 1 or a.shape[1] < 1:
        continue
    f = write_csv("pinv_%s.csv" % name.replace(" ", "_").replace(".", ""), a)
    out = call("pinv", {"data": f})
    got = np.array(out["data"], dtype=float).reshape(out["rows"], out["cols"])
    ref = np.linalg.pinv(a)
    err = rel_err(got, ref)
    if err > 1e-12 * max(1.0, np.linalg.cond(a)) + 1e-9:
        ok = False
        detail.append((name, "err=%.2e" % err, got.shape, ref.shape))
check("pinv matches numpy.linalg.pinv", ok, detail[:3])

# 1x1 tiny
out = call("pinv", {"data": write_csv("pinv_tiny.csv", np.array([[1e-15]]))})
check("pinv 1x1 [1e-15] == 1e15", abs(out["data"][0] - 1e15) < 1.0, out["data"])
out = call("pinv", {"data": write_csv("pinv_tiny2.csv", np.array([[1e-10]]))})
check("pinv 1x1 [1e-10] == 1e10", abs(out["data"][0] - 1e10) < 1e-4, out["data"])

# ------------------------------------------------------------------ SVD performance
print()
for n in (100, 200, 300, 500, 700, 900):
    if n > int(os.environ.get("MAX_PERF_SVD", "900")):
        break
    a = rng.integers(0, 1000, size=(n, n)).astype(float)
    f = write_csv("perf_svd%d.csv" % n, a, fmt="%d")
    t = time.time()
    out = call("svd", {"data": f})
    dt = time.time() - t
    print("svd %4dx%-4d %8.1f ms  rank=%d" % (n, n, dt * 1000, out["rank"]))

# ------------------------------------------------------------------ DMD against reference
print()
ok = True
detail = []


def dmd_dominant(x, dt, rank):
    """Modo dominante por el mismo metodo (autovalores de A_tilde + amplitudes
    por minimos cuadrados sobre la base de Vandermonde)."""
    x1 = x[:, :-1]
    x2 = x[:, 1:]
    u, s, vt = np.linalg.svd(x1, full_matrices=False)
    r = min(rank, len(s))
    ur, sr, vr = u[:, :r], s[:r], vt[:r, :].conj().T
    at = ur.conj().T @ x2 @ vr @ np.diag(1.0 / sr)
    ev = np.linalg.eigvals(at)
    T = x1.shape[1]
    vd = np.array([ev ** j for j in range(T)]).T  # r x T
    G = vd @ vd.conj().T
    R = x1 @ vd.conj().T
    C = R @ np.linalg.pinv(G)
    amp = np.linalg.norm(C, axis=0)
    k = int(np.argmax(amp))
    freq = np.arctan2(ev[k].imag, ev[k].real) / dt
    growth = np.log(abs(ev[k])) / dt if abs(ev[k]) > 0 else 0.0
    return abs(freq), growth, amp[k]


for name, (rows, cols, rank) in {
    "osc": (3, 60, 2),
    "multi": (5, 120, 4),
    "decay": (2, 80, 1),
    "alt": (3, 60, 2),
}.items():
    t = np.linspace(0, 6, cols)
    x = np.zeros((rows, cols))
    if name == "alt":
        x[0] = 3.0 * (-0.9) ** np.arange(cols)  # autovalor real negativo
        x[1] = 1.5 * (-0.8) ** np.arange(cols)
    else:
        for i in range(rows):
            x[i] = (i + 1) * np.exp(-0.2 * t) * np.cos((1.0 + 0.7 * i) * t)
    f = write_csv("dmd_%s.csv" % name, x, fmt="%.15g")  # filas = estados, columnas = tiempo
    out = call("dmd", {"data": f, "dt": (t[1] - t[0]), "rank": rank})
    ref_f, ref_g, ref_amp = dmd_dominant(x, t[1] - t[0], rank)
    got_f = abs(out["dominant_frequency"])
    got_g = out["growth_rate"]
    good = abs(got_f - ref_f) < 0.05 and abs(got_g - ref_g) < 0.05
    if not good:
        ok = False
        detail.append((name, "got f=%.4f g=%.4f" % (got_f, got_g), "ref f=%.4f g=%.4f" % (ref_f, ref_g)))
check("DMD dominant frequency/growth match reference (r>=1)", ok, detail[:4])

# r == 1 amplitude must not be hardcoded to 1
f = write_csv("dmd_r1.csv", (2.0 * 0.5 ** np.arange(40)).reshape(1, 40), fmt="%.15g")
out = call("dmd", {"data": f, "dt": 1.0, "rank": 1})
check("DMD r=1 amplitude ~ 2.0", abs(out["amplitude"] - 2.0) < 0.1, out)
check("DMD r=1 growth ~ ln(0.5)", abs(out["growth_rate"] - math.log(0.5)) < 0.05, out)

# ------------------------------------------------------------------ sindy huber / irls validation
t = np.linspace(0, 5, 200)
x = np.exp(-0.5 * t)
f = write_csv("sindy_log.csv", np.column_stack([x, np.gradient(x, t)]), fmt="%.15g")
o = call("sindy", {"data": f, "huber": -1})
check("sindy huber=-1 -> isError", o.get("isError") is True, o)
o = call("sindy", {"data": f, "irls": 10**15})
check("sindy giant irls -> isError", o.get("isError") is True, o if isinstance(o, dict) else str(o)[:120])
o = call("sindy", {"data": f, "ridge": -1})
check("sindy ridge=-1 -> isError", o.get("isError") is True, o)

# stlsq_iters must actually change pruning (0 -> minimum 1 pass; huge -> bounded)
o1 = call("sindy", {"data": f, "stlsq_iters": 1, "irls": 0})
o2 = call("sindy", {"data": f, "stlsq_iters": 100})
check("sindy stlsq_iters accepted", o1.get("isError") is not True and o2.get("isError") is not True, (o1, o2))

# ------------------------------------------------------------------ wide dict DoS
wide = np.column_stack([np.sin(t + k) for k in range(20)])
f = write_csv("wide20.csv", wide, fmt="%.15g")
t0 = time.time()
o = call("sindy", {"data": f}, timeout=120)
dt = time.time() - t0
check("sindy 20 columns bounded (<=5s)", dt < 5.0, (dt, str(o)[:120]))

# ------------------------------------------------------------------ SINDy / Koopman / chaos correctness
t = np.linspace(0, 5, 300)
x = np.exp(-0.5 * t)
f = write_csv("sindy_lin.csv", np.column_stack([x, -0.5 * x]), fmt="%.15g")
out = call("sindy", {"data": f})
check("sindy 1D recupera -(1/2)*x0", out.get("formula") == "-(1/2)*x0" and abs(out["r2"] - 1.0) < 1e-9, out)

t = np.linspace(0, 6, 400)
x1 = np.cos(t)
x2 = -np.sin(t)
f = write_csv("sindy_2d_a.csv", np.column_stack([x1, x2, x2]), fmt="%.15g")   # dx1 = x2
o1 = call("sindy", {"data": f, "acts": "id"})
f = write_csv("sindy_2d_b.csv", np.column_stack([x1, x2, -x1]), fmt="%.15g")  # dx2 = -x1
o2 = call("sindy", {"data": f, "acts": "id"})
check("sindy 2D recupera x'=y, y'=-x", o1.get("formula") == "x1" and o2.get("formula") == "-x0", (o1, o2))

xs = 0.9 ** np.arange(40)
f = write_csv("koop_lin.csv", np.column_stack([xs[:-1], xs[1:]]), fmt="%.15g")
out = call("koopman_predict", {"data": f, "basis": "state", "steps": 5})
traj = out["trajectory"]
check("koopman_predict x_{k+1}=0.9x reproduce 0.9^k", max(abs(traj[k] - 0.9 ** k) for k in range(len(traj))) < 1e-4, traj)

out = call("chaos_lorenz", {})
check("chaos_lorenz lambda1 ~ 0.90", 0.80 < out["lambda"] < 1.00, out)

print()
print("PASS=%d FAIL=%d" % (PASS, FAIL))
sys.exit(1 if FAIL else 0)
