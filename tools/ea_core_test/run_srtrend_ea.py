#!/usr/bin/env python3
"""Execute the arithmetic core of MQL5/Experts/SRTrend_EA.mq5 and compare it with Python.

Same idea as run.py: the EA keeps its arithmetic between "CORE BEGIN" and "CORE END" in a
subset of MQL5 that is also valid C++. This script compiles exactly that block and checks:

  1. ZigZag, support/resistance lines and the trend-line anchors against the Python port of
     the SRTrend_MT5_v2 indicator (scanner/goldscalp/srtrend.py) on random bars;
  2. the line value, the ATR, the break / touch rule, the RSI and the RSI-divergence test
     against small Python references written here from the EA's description.

What it cannot check is the EA's use of the terminal: reading bars of each timeframe,
placing a trend line in time, sending and closing orders. That needs MetaEditor and the
Strategy Tester.

    python3 tools/ea_core_test/run_srtrend_ea.py     # exit status 0 = all comparisons passed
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
EA = ROOT / "MQL5" / "Experts" / "SRTrend_EA.mq5"
sys.path.insert(0, str(ROOT / "scanner"))

MAIN = r"""
#include <cstdio>
#include <cstdint>
#include <vector>
%s
static std::vector<double> rd(FILE *f, int n) { std::vector<double> v(n > 0 ? n : 1); if(n > 0 && fread(v.data(), 8, n, f) != (size_t)n) return v; return v; }
int main(int argc, char **argv)
  {
   FILE *f = fopen(argv[1], "rb"), *o = fopen(argv[2], "wb");
   int32_t mode = 0, n = 0;
   if(fread(&mode, 4, 1, f) != 1 || fread(&n, 4, 1, f) != 1) return 2;
   static double zz[SRT_ZBUF];
   for(int k = 0; k < n; k++)
     {
      if(mode == 1)
        {
         int32_t hdr[4]; double dev;
         if(fread(hdr, 4, 4, f) != 4 || fread(&dev, 8, 1, f) != 1) return 2;
         std::vector<double> hi = rd(f, hdr[0]), lo = rd(f, hdr[0]);
         SRT_ZigZag(hi.data(), lo.data(), hdr[0], hdr[1], dev, hdr[2], zz);
         double prices[SRT_MAXLINES];
         int32_t c = SRT_SRLines(zz, hdr[3], prices);
         int a[4]; double p[4];
         int32_t res = SRT_TrendPair(zz, a[0], p[0], a[1], p[1], a[2], p[2], a[3], p[3]);
         int32_t a32[4] = {a[0], a[1], a[2], a[3]};
         fwrite(&c, 4, 1, o); fwrite(prices, 8, c, o); fwrite(zz, 8, SRT_ZBUF, o);
         fwrite(&res, 4, 1, o); fwrite(a32, 4, 4, o); fwrite(p, 8, 4, o);
        }
      else if(mode == 2)
        {
         double v[12]; int32_t sw[2];
         if(fread(v, 8, 12, f) != 12 || fread(sw, 4, 2, f) != 2) return 2;
         int32_t s = SRT_LineSignal(v[0], v[1], v[2], v[3], v[4], v[5], v[6], v[7], v[8], v[9], sw[0] != 0, sw[1] != 0);
         double lv = SRT_LineValue(v[0], 30.0 + v[10], v[1], v[10], v[11]);
         fwrite(&s, 4, 1, o); fwrite(&lv, 8, 1, o);
        }
      else if(mode == 5)
        {
         int32_t hdr[3];
         if(fread(hdr, 4, 3, f) != 3) return 2;
         std::vector<double> c = rd(f, hdr[0]), v = rd(f, hdr[0]);
         int32_t out[2] = {SRT_OBVState(c.data(), v.data(), hdr[0], hdr[1]), SRT_MAState(c.data(), hdr[0], hdr[2])};
         fwrite(out, 4, 2, o);
        }
      else if(mode == 6)
        {
         int32_t cnt; double pct;
         if(fread(&cnt, 4, 1, f) != 1 || fread(&pct, 8, 1, f) != 1) return 2;
         std::vector<double> h = rd(f, cnt), l = rd(f, cnt), v = rd(f, cnt);
         double out[3] = {0.0, 0.0, 0.0};
         int32_t ok = SRT_ValueArea(h.data(), l.data(), v.data(), cnt, pct, out[0], out[1], out[2]) ? 1 : 0;
         fwrite(&ok, 4, 1, o); fwrite(out, 8, 3, o);
        }
      else if(mode == 7)
        {
         int32_t hdr[3]; double min_price;
         if(fread(hdr, 4, 3, f) != 3 || fread(&min_price, 8, 1, f) != 1) return 2;
         std::vector<double> h = rd(f, hdr[0]), l = rd(f, hdr[0]);
         double out = SRT_SwingTarget(h.data(), l.data(), hdr[0], hdr[1], hdr[2], min_price);
         fwrite(&out, 8, 1, o);
        }
      else if(mode == 8)
        {
         int32_t hdr[2]; double v[15];
         if(fread(hdr, 4, 2, f) != 2 || fread(v, 8, 15, f) != 15) return 2;
         double out[2];
         out[0] = SRT_StopPrice(hdr[0], hdr[1], v[0], v[1], v[2], v[3], v[4], v[5], v[6]);
         out[1] = SRT_NewStop(hdr[1], v[0], v[7], v[8], v[9], v[10], v[11], v[12], v[13], v[14], v[6]);
         fwrite(out, 8, 2, o);
        }
      else if(mode == 4)
        {
         int32_t hdr[6]; double min_rsi;
         if(fread(hdr, 4, 6, f) != 6 || fread(&min_rsi, 8, 1, f) != 1) return 2;
         std::vector<double> h = rd(f, hdr[0]), l = rd(f, hdr[0]), c = rd(f, hdr[0]), rsi(hdr[0], 0.0);
         int32_t nv = SRT_RSI(c.data(), hdr[0], hdr[1], rsi.data());
         int32_t usable = nv - hdr[5];
         int32_t bear = SRT_Divergence(h.data(), l.data(), rsi.data(), usable, -1, hdr[2], hdr[3], hdr[4], min_rsi);
         int32_t bull = SRT_Divergence(h.data(), l.data(), rsi.data(), usable, +1, hdr[2], hdr[3], hdr[4], min_rsi);
         fwrite(&nv, 4, 1, o); fwrite(rsi.data(), 8, hdr[0], o); fwrite(&bear, 4, 1, o); fwrite(&bull, 4, 1, o);
        }
      else
        {
         int32_t hdr[3];
         if(fread(hdr, 4, 3, f) != 3) return 2;
         std::vector<double> h = rd(f, hdr[0]), l = rd(f, hdr[0]), c = rd(f, hdr[0]);
         double atr = SRT_ATR(h.data(), l.data(), c.data(), hdr[1], hdr[2]);
         fwrite(&atr, 8, 1, o);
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


def check_lines(exe: Path, workdir: Path, cases: int = 600) -> int:
    from goldscalp.srtrend import ZBUF, ZigZag, sr_lines, trend_pair
    rng = np.random.default_rng(1207)
    parts, expect = [struct.pack("<ii", 1, cases)], []
    zz = ZigZag()
    with_dn = with_up = 0
    for k in range(cases):
        n = int(rng.choice([5, 14, 40, 120, 300, 1500, 1996, 2003, 2040, 2600]))
        depth, dev, back = [(12, 0.06, 3), (9, 0.0, 3), (5, 0.3, 2)][k % 3]
        max_lines = [2, 8, 1, 4][k % 4]
        step = [1.0, 0.2, 3.0][(k // 3) % 3]
        tick = [0.01, 0.5][(k // 9) % 2]                   # coarse prices give equal highs / lows
        c = 3000 + np.cumsum(rng.normal(0, step, n))
        o = np.concatenate(([c[0]], c[:-1]))
        hi = (np.round((np.maximum(o, c) + rng.exponential(0.4 * step, n)) / tick) * tick)[::-1].copy()
        lo = (np.round((np.minimum(o, c) - rng.exponential(0.4 * step, n)) / tick) * tick)[::-1].copy()
        parts += [struct.pack("<iiiid", n, depth, back, max_lines, dev), hi.tobytes(), lo.tobytes()]
        z = zz.run(hi, lo, depth, dev, back).copy()
        dn, up = trend_pair(z)
        with_dn += dn is not None
        with_up += up is not None
        expect.append((z, [p for _, p in sr_lines(z, max_lines)], dn, up))
    out = run(exe, workdir, b"".join(parts))
    pos, bad = 0, 0
    for z, lines, dn, up in expect:
        (cnt,) = struct.unpack_from("<i", out, pos); pos += 4
        got = np.frombuffer(out, dtype="<f8", count=cnt, offset=pos); pos += 8 * cnt
        got_zz = np.frombuffer(out, dtype="<f8", count=ZBUF, offset=pos); pos += 8 * ZBUF
        res, a0, a1, a2, a3 = struct.unpack_from("<5i", out, pos); pos += 20
        p = struct.unpack_from("<4d", out, pos); pos += 32
        ok = cnt == len(lines) and got.tolist() == lines and np.array_equal(got_zz, z)
        ok = ok and bool(res & 1) == (dn is not None) and bool(res & 2) == (up is not None)
        if ok and dn is not None:
            ok = ((a0, p[0]), (a1, p[1])) == dn
        if ok and up is not None:
            ok = ((a2, p[2]), (a3, p[3])) == up
        bad += not ok
    print(f"ZigZag, S/R lines and trend-line anchors: {cases - bad} of {cases} random cases identical to the "
          f"Python port of the indicator ({with_dn} with a falling line, {with_up} with a rising line)")
    return bad


def ref_signal(lp, ln, ph, pl, pc, h, l, c, zone, buf, touch, brk) -> int:
    """The rule as the EA's header describes it, written independently of the MQL5 code."""
    if pc > lp:                                            # price was above: the line is support
        if c < ln - buf:
            return -2 if brk else 0
        return 1 if (touch and l <= ln + zone and c > ln and pl > lp + zone) else 0
    if pc < lp:                                            # price was below: the line is resistance
        if c > ln + buf:
            return 2 if brk else 0
        return -1 if (touch and h >= ln - zone and c < ln and ph < lp - zone) else 0
    return 0


def check_signal(exe: Path, workdir: Path, cases: int = 200000) -> int:
    rng = np.random.default_rng(77)
    parts, expect = [struct.pack("<ii", 2, cases)], []
    counts = {-2: 0, -1: 0, 0: 0, 1: 0, 2: 0}
    for _ in range(cases):
        lp = 100.0 + rng.normal(0, 0.2)
        ln = lp + rng.choice([0.0, rng.normal(0, 0.3)])
        pc = lp + rng.normal(0, 1.0)
        ph = pc + abs(rng.normal(0, 0.6)); pl = pc - abs(rng.normal(0, 0.6))
        c = pc + rng.normal(0, 1.0)
        h = max(c, pc) + abs(rng.normal(0, 0.6)); l = min(c, pc) - abs(rng.normal(0, 0.6))
        zone, buf = float(rng.choice([0.0, 0.15, 0.4])), float(rng.choice([0.0, 0.1, 0.5]))
        touch, brk = int(rng.integers(0, 2)), int(rng.integers(0, 2))
        s_new, pos = float(rng.integers(1, 50)), float(rng.uniform(-20, 0.99))
        parts.append(struct.pack("<12d2i", lp, ln, ph, pl, pc, h, l, c, zone, buf, s_new, pos, touch, brk))
        sig = ref_signal(lp, ln, ph, pl, pc, h, l, c, zone, buf, touch, brk)
        counts[sig] += 1
        # straight line through (s_new + 30, lp) and (s_new, ln), read at bar position pos
        expect.append((sig, ln + (ln - lp) / 30.0 * (s_new - pos)))
    out = np.frombuffer(run(exe, workdir, b"".join(parts)), dtype=np.dtype([("s", "<i4"), ("v", "<f8")]))
    bad = sum(1 for (sig, val), rec in zip(expect, out)
              if int(rec["s"]) != sig or abs(float(rec["v"]) - val) > 1e-9)
    print(f"Break / touch rule and line value: {cases - bad} of {cases} random cases match the reference "
          f"(breaks down {counts[-2]}, breaks up {counts[2]}, touch-buys {counts[1]}, touch-sells {counts[-1]})")
    return bad


def check_atr(exe: Path, workdir: Path, cases: int = 2000) -> int:
    rng = np.random.default_rng(5)
    parts, expect = [struct.pack("<ii", 3, cases)], []
    for _ in range(cases):
        n, first = int(rng.integers(2, 30)), int(rng.integers(0, 3))
        size = first + n + 1
        c = 100 + np.cumsum(rng.normal(0, 1.0, size))
        h = c + rng.exponential(0.5, size); l = c - rng.exponential(0.5, size)
        parts += [struct.pack("<3i", size, first, n), h.tobytes(), l.tobytes(), c.tobytes()]
        tr = [max(h[i] - l[i], h[i] - c[i + 1], c[i + 1] - l[i]) for i in range(first, first + n)]
        expect.append(sum(tr) / n)
    out = np.frombuffer(run(exe, workdir, b"".join(parts)), dtype="<f8")
    bad = sum(1 for e, g in zip(expect, out) if abs(e - g) > 1e-9)
    print(f"ATR: {cases - bad} of {cases} random cases match")
    return bad


def ref_rsi(close_old_first: np.ndarray, period: int) -> np.ndarray:
    """MetaTrader's RSI in chronological order; NaN until `period` changes are available."""
    out = np.full(len(close_old_first), np.nan)
    diff = np.diff(close_old_first)
    up, dn = np.clip(diff, 0, None), np.clip(-diff, 0, None)
    if len(diff) < period:
        return out
    g, l = up[:period].mean(), dn[:period].mean()
    for t in range(period, len(close_old_first)):
        if t > period:
            g = (g * (period - 1) + up[t - 1]) / period
            l = (l * (period - 1) + dn[t - 1]) / period
        out[t] = 100 - 100 / (1 + g / l) if l != 0 else (100.0 if g != 0 else 50.0)
    return out


def ref_divergence(price, rsi, usable, recent, lookback, swing, min_rsi) -> int:
    """Bearish form on `price` = highs (newest first). The bullish form is this on negated
    lows and negated RSI. Returns the index of the earlier swing or -1."""
    if usable < recent + 2 * swing + 1:
        return -1
    top, rsi_top = price[:recent].max(), rsi[:recent].max()
    for b in range(recent + swing, min(lookback, usable - 1 - swing) + 1):
        if price[recent:b + 1].max() > top:                # price was higher on the way back
            return -1
        window = slice(b - swing, b + swing + 1)
        if price[b] >= price[window].max() and rsi[window].max() - rsi_top >= min_rsi:
            return b
    return -1


def check_divergence(exe: Path, workdir: Path, cases: int = 30000) -> int:
    rng = np.random.default_rng(314)
    parts, expect = [struct.pack("<ii", 4, cases)], []
    found = {"bear": 0, "bull": 0}
    for k in range(cases):
        n = int(rng.choice([20, 60, 150, 320]))
        period = int(rng.choice([14, 7, 21]))
        recent, swing = int(rng.choice([1, 3, 5])), int(rng.choice([1, 3, 5]))
        lookback = int(rng.choice([recent + swing, 30, 60, 400]))
        min_rsi = float(rng.choice([0.0, 2.0, 6.0]))
        drop = int(rng.choice([0, 4 * period]))
        tick = float(rng.choice([0.01, 0.25]))             # coarse prices give equal highs / lows
        c = np.round((100 + np.cumsum(rng.normal(0, 0.5, n))) / tick) * tick
        if k % 50 == 0:
            c[:] = c[0]                                    # flat market: RSI 50 everywhere
        h = c + np.round(rng.exponential(0.3, n) / tick) * tick
        l = c - np.round(rng.exponential(0.3, n) / tick) * tick
        parts += [struct.pack("<6id", n, period, recent, lookback, swing, drop, min_rsi),
                  h.tobytes(), l.tobytes(), c.tobytes()]
        rsi = ref_rsi(c[::-1], period)[::-1]               # newest first, like the EA's arrays
        nv = max(n - period, 0)
        usable = nv - drop
        r = np.nan_to_num(rsi)
        bear = ref_divergence(h, r, usable, recent, lookback, swing, min_rsi)
        bull = ref_divergence(-l, -r, usable, recent, lookback, swing, min_rsi)
        found["bear"] += bear >= 0
        found["bull"] += bull >= 0
        expect.append((n, nv, rsi, bear, bull))
    out = run(exe, workdir, b"".join(parts))
    pos, bad_rsi, bad_div = 0, 0, 0
    for n, nv, rsi, bear, bull in expect:
        (got_nv,) = struct.unpack_from("<i", out, pos); pos += 4
        got = np.frombuffer(out, dtype="<f8", count=n, offset=pos); pos += 8 * n
        got_bear, got_bull = struct.unpack_from("<2i", out, pos); pos += 8
        if got_nv != nv or (nv > 0 and not np.allclose(got[:nv], rsi[:nv], rtol=0, atol=1e-9)):
            bad_rsi += 1
        if (got_bear, got_bull) != (bear, bull):
            bad_div += 1
    print(f"RSI: {cases - bad_rsi} of {cases} random series match the reference")
    print(f"RSI divergence: {cases - bad_div} of {cases} random cases match the reference "
          f"({found['bear']} bearish, {found['bull']} bullish among them)")
    return bad_rsi + bad_div


def check_volume_filters(exe: Path, workdir: Path, cases: int = 20000) -> int:
    rng = np.random.default_rng(99)
    parts, expect = [struct.pack("<ii", 5, cases)], []
    for k in range(cases):
        ma, period = int(rng.integers(2, 40)), int(rng.integers(2, 60))
        n = int(rng.integers(1, 80))
        c = np.round(100 + np.cumsum(rng.normal(0, 0.3, n)), 1)        # coarse: equal closes happen
        v = rng.integers(0, 500, n).astype(float)
        parts += [struct.pack("<3i", n, ma, period), c.tobytes(), v.tobytes()]
        obv_state = 0
        if n >= ma + 1:
            chrono_c, chrono_v = c[:ma + 1][::-1], v[:ma][::-1]         # oldest first
            obv = np.cumsum(np.sign(np.diff(chrono_c)) * chrono_v)
            obv_state = int(np.sign(obv[-1] - obv.sum() / ma))
        ma_state = 0
        if n >= period:
            total = 0.0
            for x in c[:period]:
                total += x
            ma_state = int(np.sign(c[0] - total / period))
        expect.append((obv_state, ma_state))
    out = np.frombuffer(run(exe, workdir, b"".join(parts)), dtype="<i4").reshape(-1, 2)
    bad = sum(1 for e, g in zip(expect, out) if e != (int(g[0]), int(g[1])))
    ups = sum(1 for e in expect if e[0] > 0)
    print(f"OBV and moving-average state: {cases - bad} of {cases} random cases match the reference "
          f"({ups} with OBV above its average)")
    return bad


def ref_value_area(h, l, v, pct, bins=120):
    lo, hi = l.min(), h.max()
    if not hi > lo:
        return None
    step = (hi - lo) / bins
    rows = np.zeros(bins)
    for a, b, vol in zip(l, h, v):
        first = min(max(int((a - lo) / step), 0), bins - 1)
        last = min(int((b - lo) / step), bins - 1)
        first = min(first, last)
        rows[first:last + 1] += vol / (last - first + 1)
    total = 0.0
    for vol in v:
        total += vol
    if total <= 0:
        return None
    poc = int(np.argmax(rows))
    top = bottom = poc
    inside = rows[poc]
    while inside < total * pct / 100.0:
        up = rows[top + 1] if top + 1 < bins else -1.0
        dn = rows[bottom - 1] if bottom >= 1 else -1.0
        if up < 0 and dn < 0:
            break
        if up >= dn:
            top += 1; inside += up
        else:
            bottom -= 1; inside += dn
    return lo + (top + 1) * step, lo + bottom * step, lo + (poc + 0.5) * step


def check_value_area(exe: Path, workdir: Path, cases: int = 5000) -> int:
    rng = np.random.default_rng(2718)
    parts, expect = [struct.pack("<ii", 6, cases)], []
    for k in range(cases):
        n = int(rng.choice([1, 3, 24, 96, 120]))
        pct = float(rng.choice([70.0, 50.0, 100.0, 5.0]))
        tick = float(rng.choice([0.01, 0.5]))
        c = 100 + np.cumsum(rng.normal(0, 0.4, n))
        h = np.round((c + rng.exponential(0.3, n)) / tick) * tick
        l = np.round((c - rng.exponential(0.3, n)) / tick) * tick
        v = rng.integers(0, 400, n).astype(float)
        if k % 40 == 0:
            l = h.copy(); l[:] = h[0]; h = l.copy()                     # no range at all
        if k % 41 == 0:
            v[:] = 0
        parts += [struct.pack("<id", n, pct), h.tobytes(), l.tobytes(), v.tobytes()]
        expect.append(ref_value_area(h, l, v, pct))
    out = np.frombuffer(run(exe, workdir, b"".join(parts)), dtype=np.dtype([("ok", "<i4"), ("v", "<f8", 3)]))
    bad, good = 0, 0
    for e, g in zip(expect, out):
        if e is None:
            bad += int(g["ok"]) != 0
        else:
            good += 1
            bad += int(g["ok"]) != 1 or not np.allclose(g["v"], e, rtol=0, atol=1e-9)
    print(f"Value area: {cases - bad} of {cases} random cases match the reference ({good} with a value area)")
    return bad


def check_swing_target(exe: Path, workdir: Path, cases: int = 20000) -> int:
    rng = np.random.default_rng(1618)
    parts, expect = [struct.pack("<ii", 7, cases)], []
    found = 0
    for _ in range(cases):
        n, swing = int(rng.integers(1, 120)), int(rng.integers(1, 7))
        dir_ = int(rng.choice([-1, 1]))
        c = 100 + np.cumsum(rng.normal(0, 0.5, n))
        h = np.round(c + rng.exponential(0.3, n), 1)
        l = np.round(c - rng.exponential(0.3, n), 1)
        min_price = float(np.round(c[0] + dir_ * rng.uniform(0, 3), 1))
        parts += [struct.pack("<3id", n, dir_, swing, min_price), h.tobytes(), l.tobytes()]
        want = 0.0
        series = h if dir_ > 0 else -l
        for b in range(swing, n - swing):
            if series[b] >= series[b - swing:b + swing + 1].max() and series[b] >= dir_ * min_price:
                want = float(h[b] if dir_ > 0 else l[b])
                break
        found += want != 0.0
        expect.append(want)
    out = np.frombuffer(run(exe, workdir, b"".join(parts)), dtype="<f8")
    bad = sum(1 for e, g in zip(expect, out) if e != g)
    print(f"Next higher high / lower low target: {cases - bad} of {cases} random cases match the reference ({found} with a target)")
    return bad


def ref_new_stop(d, entry, cur, price, be_trig, be_lock, tr_start, tr_dist, cstop, min_dist, step):
    profit = (price - entry) * d
    cands = []
    if be_trig > 0 and profit >= be_trig:
        cands.append(entry + d * be_lock)
    if tr_dist > 0 and profit >= tr_start:
        cands.append(price - d * tr_dist)
    if cstop > 0:
        cands.append(cstop)
    cands = [c for c in cands if (price - c) * d >= min_dist]
    if not cands:
        return 0.0
    best = max(cands) if d > 0 else min(cands)
    if cur > 0 and (best - cur) * d < step:
        return 0.0
    return best


def check_stops(exe: Path, workdir: Path, cases: int = 100000) -> int:
    rng = np.random.default_rng(4242)
    parts, expect = [struct.pack("<ii", 8, cases)], []
    moved = 0
    for _ in range(cases):
        mode, d = int(rng.integers(0, 3)), int(rng.choice([-1, 1]))
        entry = float(np.round(100 + rng.normal(0, 2), 2))
        line = entry + rng.normal(0, 0.5)
        atr_dist, pips_dist = float(rng.uniform(0.1, 2)), float(rng.uniform(0.1, 2))
        c_high, c_low = entry + abs(rng.normal(0, 1)), entry - abs(rng.normal(0, 1))
        step = float(rng.choice([0.0, 0.01, 0.2]))                       # doubles as the candle-stop buffer
        price = float(np.round(entry + rng.normal(0.3 * d, 1.5), 2))
        cur = float(rng.choice([0.0, np.round(entry - d * rng.uniform(-1, 2), 2)]))
        be_trig, be_lock = float(rng.choice([0.0, 0.5, 1.0])), float(rng.choice([0.0, 0.1]))
        tr_start, tr_dist = float(rng.choice([0.0, 0.5, 1.5])), float(rng.choice([0.0, 0.4, 1.0]))
        cstop = float(rng.choice([0.0, np.round(price - d * rng.uniform(-0.5, 2), 2)]))
        min_dist = float(rng.choice([0.01, 0.3]))
        parts.append(struct.pack("<2i15d", mode, d, entry, line, atr_dist, pips_dist, c_high, c_low, step,
                                 cur, price, be_trig, be_lock, tr_start, tr_dist, cstop, min_dist))
        stop = [line - d * atr_dist, entry - d * pips_dist, (c_low - step) if d > 0 else (c_high + step)][mode]
        ns = ref_new_stop(d, entry, cur, price, be_trig, be_lock, tr_start, tr_dist, cstop, min_dist, step)
        moved += ns != 0.0
        expect.append((stop, ns))
    out = np.frombuffer(run(exe, workdir, b"".join(parts)), dtype="<f8").reshape(-1, 2)
    bad = sum(1 for e, g in zip(expect, out) if abs(e[0] - g[0]) > 1e-9 or abs(e[1] - g[1]) > 1e-9)
    print(f"Stop placement, break-even and trailing: {cases - bad} of {cases} random cases match the reference "
          f"({moved} where the stop is moved)")
    return bad


def main() -> int:
    with tempfile.TemporaryDirectory() as d:
        workdir = Path(d)
        exe = build(workdir)
        bad = (check_lines(exe, workdir) + check_signal(exe, workdir) + check_atr(exe, workdir)
               + check_divergence(exe, workdir) + check_volume_filters(exe, workdir)
               + check_value_area(exe, workdir) + check_swing_target(exe, workdir) + check_stops(exe, workdir))
    print("PASS" if bad == 0 else f"FAIL: {bad} mismatches")
    return 0 if bad == 0 else 1


if __name__ == "__main__":
    raise SystemExit(main())
