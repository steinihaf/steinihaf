#!/usr/bin/env python3
"""Execute the arithmetic core of MQL5/Experts/SRBreak60_EA.mq5 and compare it with the
Python study (scanner/goldscalp).

MetaTrader cannot run here, but the EA keeps all of its arithmetic - the ZigZag, the line
selection, the touch test and the grouping of lines - between "CORE BEGIN" and "CORE END"
in a subset of MQL5 that is also valid C++ once array parameters are turned into pointers.
This script compiles exactly that block with g++ and checks:

  1. ZigZag and line selection against goldscalp.srtrend on random bars (must be identical);
  2. the per-candle decision (sell / buy counts) against the touches the study found on
     real one-minute bars, if the study's cache is present.

What it cannot check is the EA's use of the terminal: reading bars, sending and closing
orders. That part needs MetaEditor and the Strategy Tester.

    python3 tools/ea_core_test/run.py            # exit status 0 = all comparisons passed
"""
from __future__ import annotations

import re
import struct
import subprocess
import sys
import tempfile
from pathlib import Path

import numpy as np

ROOT = Path(__file__).resolve().parents[2]
EA = ROOT / "MQL5" / "Experts" / "SRBreak60_EA.mq5"
sys.path.insert(0, str(ROOT / "scanner"))

MAIN = r"""
#include <cstdio>
#include <cstdint>
#include <vector>
%s
static std::vector<double> rd(FILE *f, int n) { std::vector<double> v(n > 0 ? n : 1); if(n > 0 && fread(v.data(), 8, n, f) != (size_t)n) return v; return v; }
static std::vector<int> ri(FILE *f, int n) { std::vector<int32_t> v(n > 0 ? n : 1); if(n > 0 && fread(v.data(), 4, n, f) != (size_t)n) return std::vector<int>(v.begin(), v.end()); return std::vector<int>(v.begin(), v.end()); }
int main(int argc, char **argv)
  {
   FILE *f = fopen(argv[1], "rb"), *o = fopen(argv[2], "wb");
   int32_t mode = 0, n = 0;
   if(fread(&mode, 4, 1, f) != 1 || fread(&n, 4, 1, f) != 1) return 2;
   if(mode == 1)
     {
      static double zz[B60_ZBUF];
      for(int k = 0; k < n; k++)
        {
         int32_t hdr[4]; double dev;
         if(fread(hdr, 4, 4, f) != 4 || fread(&dev, 8, 1, f) != 1) return 2;
         std::vector<double> hi = rd(f, hdr[0]), lo = rd(f, hdr[0]);
         B60_ZigZag(hi.data(), lo.data(), hdr[0], hdr[1], dev, hdr[2], zz);
         double prices[B60_MAXLINES];
         int32_t c = B60_SRLines(zz, hdr[3], prices);
         fwrite(&c, 4, 1, o); fwrite(prices, 8, c, o); fwrite(zz, 8, B60_ZBUF, o);
        }
     }
   else
     {
      int32_t size_bars, fresh_bars, need; double zone_a;
      if(fread(&size_bars, 4, 1, f) != 1 || fread(&fresh_bars, 4, 1, f) != 1 || fread(&need, 4, 1, f) != 1 || fread(&zone_a, 8, 1, f) != 1) return 2;
      for(int k = 0; k < n; k++)
        {
         int32_t nl;
         if(fread(&nl, 4, 1, f) != 1) return 2;
         std::vector<double> h = rd(f, need), l = rd(f, need), c = rd(f, need), lines = rd(f, nl);
         std::vector<int> tf = ri(f, nl);
         std::vector<double> wd(nl + 1), wu(nl + 1);
         int sells, buys, td, tu; double a_now;
         int32_t ok = B60_Evaluate(h.data(), l.data(), c.data(), size_bars, fresh_bars, zone_a, lines.data(), tf.data(), nl,
                                   wd.data(), wu.data(), sells, buys, td, tu, a_now) ? 1 : 0;
         int32_t out[5] = {ok, sells, buys, td, tu};
         fwrite(out, 4, 5, o); fwrite(&a_now, 8, 1, o);
        }
     }
   fclose(o);
   return 0;
  }
"""


def build(workdir: Path) -> Path:
    text = EA.read_text(encoding="utf-8")
    core = text[text.index("//--- CORE BEGIN"):text.index("//--- CORE END")]
    core = re.sub(r"(const\s+)?(double|int)\s*&\s*(\w+)\[\]", lambda m: f"{m.group(1) or ''}{m.group(2)} *{m.group(3)}", core)
    src = workdir / "core.cpp"
    src.write_text(MAIN % core)
    exe = workdir / "core"
    subprocess.run(["g++", "-std=c++17", "-O2", "-Wall", "-Wno-unused-result", "-o", str(exe), str(src)], check=True)
    return exe


def run(exe: Path, workdir: Path, payload: bytes) -> bytes:
    (workdir / "in.bin").write_bytes(payload)
    subprocess.run([str(exe), str(workdir / "in.bin"), str(workdir / "out.bin")], check=True)
    return (workdir / "out.bin").read_bytes()


def check_zigzag(exe: Path, workdir: Path, cases: int = 400) -> int:
    from goldscalp.srtrend import ZBUF, ZigZag, sr_lines
    rng = np.random.default_rng(2026)
    parts, expect = [struct.pack("<ii", 1, cases)], []
    zz = ZigZag()
    for k in range(cases):
        n = int(rng.choice([5, 14, 40, 300, 1500, 1996, 2003, 2040, 2600]))
        depth, dev, back = [(12, 0.06, 3), (9, 0.0, 3), (5, 0.3, 2)][k % 3]
        max_lines = [2, 8, 1][k % 3]
        c = 3000 + np.cumsum(rng.normal(0, 1.0, n))
        o = np.concatenate(([c[0]], c[:-1]))
        hi = np.round(np.maximum(o, c) + rng.exponential(0.4, n), 2)[::-1].copy()
        lo = np.round(np.minimum(o, c) - rng.exponential(0.4, n), 2)[::-1].copy()
        parts += [struct.pack("<iiiid", n, depth, back, max_lines, dev), hi.tobytes(), lo.tobytes()]
        z = zz.run(hi, lo, depth, dev, back).copy()
        expect.append((z, [p for _, p in sr_lines(z, max_lines)]))
    out = run(exe, workdir, b"".join(parts))
    pos, bad = 0, 0
    for z, lines in expect:
        (cnt,) = struct.unpack_from("<i", out, pos); pos += 4
        got = np.frombuffer(out, dtype="<f8", count=cnt, offset=pos); pos += 8 * cnt
        got_zz = np.frombuffer(out, dtype="<f8", count=ZBUF, offset=pos); pos += 8 * ZBUF
        if cnt != len(lines) or got.tolist() != lines or not np.array_equal(got_zz, z):
            bad += 1
    print(f"ZigZag and line selection: {cases - bad} of {cases} random cases identical to the Python port")
    return bad


def check_decisions(exe: Path, workdir: Path) -> int:
    import pickle
    from goldscalp import bars as B, config as C, levels as L, study as S
    cache = S.CACHE / "stage1_sr2.pkl"
    if not cache.exists() or not (S.CACHE / "snaps.pkl").exists():
        print("Per-candle decisions: skipped (run `python -m goldscalp.study build sr2` in scanner/ first)")
        return 0
    data = S.load("sr2")
    snaps = S.load_snaps()
    m1 = B.load_m1(data["m1_path"])
    ev = data["real"]
    want = ev.groupby(["t", "side"]).size()
    need = max(C.FRESH_BARS + 1, C.ATR_BARS + 2)
    tfs = [(B.TF_ORDER.index(tf), np.asarray(snaps[tf].valid_from), snaps[tf].sr) for tf in L.SR_TFS]
    windows = [("2024-09-02", 40000), ("2025-06-02", 20000), ("2026-03-02", 40000)]
    times = m1.index
    parts, keys = [], []
    for start, count in windows:
        t0 = int(times.searchsorted(np.datetime64(start)))
        for t in range(max(t0, need + 5), min(t0 + count, len(m1) - 1)):
            lines, codes = [], []
            for code, vf, sr in tfs:
                k = int(np.searchsorted(vf, t, side="right")) - 1
                if k >= 0:
                    for _, price in sr[k][:2]:
                        lines.append(price); codes.append(code)
            sl = slice(t, t - need, -1)                    # index 0 = the candle that just closed
            parts += [struct.pack("<i", len(lines)), m1.h[sl].tobytes(), m1.l[sl].tobytes(), m1.c[sl].tobytes(),
                      np.asarray(lines, dtype="<f8").tobytes(), np.asarray(codes, dtype="<i4").tobytes()]
            keys.append(t)
    head = struct.pack("<iiiiid", 2, len(keys), C.ATR_BARS, C.FRESH_BARS, need, C.ZONE_ATR)
    out = np.frombuffer(run(exe, workdir, head + b"".join(parts)), dtype=np.dtype([("v", "<i4", 5), ("a", "<f8")]))
    bad, signals = 0, 0
    for t, rec in zip(keys, out):
        ok, sells, buys = int(rec["v"][0]), int(rec["v"][1]), int(rec["v"][2])
        exp_s, exp_b = int(want.get((t, 1), 0)), int(want.get((t, -1), 0))
        signals += exp_s + exp_b
        if not ok:
            sells = buys = 0
        if (sells, buys) != (exp_s, exp_b):
            bad += 1
    print(f"Per-candle decisions: {len(keys) - bad} of {len(keys)} real one-minute candles match the study "
          f"({signals} touches among them)")
    return bad


def main() -> int:
    with tempfile.TemporaryDirectory() as d:
        workdir = Path(d)
        exe = build(workdir)
        bad = check_zigzag(exe, workdir) + check_decisions(exe, workdir)
    print("PASS" if bad == 0 else f"FAIL: {bad} mismatches")
    return 0 if bad == 0 else 1


if __name__ == "__main__":
    raise SystemExit(main())
