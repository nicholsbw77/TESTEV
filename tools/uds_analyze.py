#!/usr/bin/env python3
"""Reassemble ISO-TP and decode the UDS exchange in a wican_capture.py CSV.

Pure standard library. Discovers diagnostic request/response CAN ids plus the
RoutineControl routine id / IOControl DID an ECU uses — e.g. the air-suspension
raise/lower command recorded during a Tesla Toolbox session.

    python uds_analyze.py raise.csv

Mirrors the in-app analyzer (lib/can/isotp_uds.dart). CSV columns expected:
t_us,id,len,data  (id/data hex).
"""
import argparse
import csv

UDS = {
    0x10: "DiagSessionControl", 0x11: "ECUReset", 0x14: "ClearDTC",
    0x19: "ReadDTC", 0x22: "ReadDataByID", 0x23: "ReadMemByAddr",
    0x27: "SecurityAccess", 0x28: "CommCtrl", 0x2A: "ReadDataPeriodic",
    0x2C: "DynDefineDataID", 0x2E: "WriteDataByID", 0x2F: "IOControlByID",
    0x31: "RoutineControl", 0x34: "RequestDownload", 0x35: "RequestUpload",
    0x36: "TransferData", 0x37: "ReqTransferExit", 0x3E: "TesterPresent",
    0x85: "ControlDTCSetting",
}


def load(path):
    frames = []
    with open(path, newline="") as f:
        r = csv.reader(f)
        next(r, None)  # header
        for row in r:
            if len(row) < 4:
                continue
            try:
                t = int(row[0])
                cid = int(row[1], 16)
                data = [int(x, 16) for x in row[3].split()] if row[3].strip() else []
            except ValueError:
                continue
            frames.append((t, cid, data))
    return frames


def reassemble(frames):
    """-> list of (canId, payload, tMicros, frameCount)."""
    out, pending = [], {}
    for t, cid, d in frames:
        if not d:
            continue
        pci = d[0] & 0xF0
        if pci == 0x00:  # single frame
            ln = d[0] & 0x0F
            if 1 <= ln <= 7 and len(d) >= 1 + ln:
                out.append((cid, d[1:1 + ln], t, 1))
            pending.pop(cid, None)
        elif pci == 0x10:  # first frame
            if len(d) >= 2:
                total = ((d[0] & 0x0F) << 8) | d[1]
                if total > 7:
                    pending[cid] = [total, list(d[2:]), t, 1]
        elif pci == 0x20:  # consecutive frame
            a = pending.get(cid)
            if a:
                a[3] += 1
                take = min(a[0] - len(a[1]), len(d) - 1)
                if take > 0:
                    a[1] += d[1:1 + take]
                if len(a[1]) >= a[0]:
                    out.append((cid, a[1][:a[0]], a[2], a[3]))
                    pending.pop(cid, None)
        # 0x30 flow control carries no UDS payload
    return out


def classify(cid, p, t):
    if not p:
        return None
    sid = p[0]
    if sid == 0x7F:  # negative response
        return dict(cid=cid, t=t, resp=True, neg=True,
                    base=p[1] if len(p) > 1 else 0,
                    reqsid=p[1] if len(p) > 1 else None,
                    nrc=p[2] if len(p) > 2 else None, routine=None, did=None)
    resp = bool(sid & 0x40)  # UDS positive responses set bit 6
    base = (sid & 0xBF) if resp else sid
    if base not in UDS:
        return None
    routine = did = None
    if base == 0x31 and len(p) >= 4:
        routine = (p[2] << 8) | p[3]
    elif base in (0x2F, 0x22, 0x2E) and len(p) >= 3:
        did = (p[1] << 8) | p[2]
    return dict(cid=cid, t=t, resp=resp, neg=False, base=base,
                reqsid=None, nrc=None, routine=routine, did=did)


def analyze(frames):
    msgs = [m for m in (classify(c, p, t) for c, p, t, _ in reassemble(frames)) if m]
    msgs.sort(key=lambda m: m["t"])
    reqs = [m for m in msgs if not m["resp"]]
    resps = [m for m in msgs if m["resp"]]

    chans, votes = {}, {}
    for q in reqs:
        chans.setdefault(q["cid"],
                         dict(req=q["cid"], resp=None, reqs=[], resps=[]))["reqs"].append(q)
        best = None
        for r in resps:
            if r["cid"] == q["cid"]:
                continue
            dt = r["t"] - q["t"]
            if dt < 0 or dt > 2_000_000:
                continue
            ok = (r["reqsid"] == q["base"]) if r["neg"] else (r["base"] == q["base"])
            if ok and (best is None or r["t"] < best["t"]):
                best = r
        if best:
            votes.setdefault(q["cid"], {})
            votes[q["cid"]][best["cid"]] = votes[q["cid"]].get(best["cid"], 0) + 1

    for cid, ch in chans.items():
        v = votes.get(cid)
        if v:
            rid = max(v, key=v.get)
            ch["resp"] = rid
            ch["resps"] = [r for r in resps if r["cid"] == rid]

    def score(ch):
        svc = {m["base"] for m in ch["reqs"] + ch["resps"]}
        s = 0
        s += 3 if 0x10 in svc else 0
        s += 4 if 0x31 in svc else 0
        s += 4 if 0x2F in svc else 0
        s += 2 if 0x2E in svc else 0
        s += 1 if 0x27 in svc else 0
        s += 3 if ch["resp"] is not None else 0
        s += min(len(ch["reqs"]) + len(ch["resps"]), 5)
        return s

    return sorted(chans.values(), key=score, reverse=True), msgs


def main():
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("csv")
    args = ap.parse_args()

    frames = load(args.csv)
    chans, msgs = analyze(frames)
    print(f"{len(frames)} frames, {len(msgs)} UDS messages, {len(chans)} channel(s)\n")
    if not chans:
        print("No UDS/ISO-TP diagnostic traffic found. Make sure you captured on "
              "the CH bus and performed a raise/lower in Toolbox during capture.")
        return
    for ch in chans[:8]:
        svc = sorted({m["base"] for m in ch["reqs"] + ch["resps"]})
        routines = sorted({m["routine"] for m in ch["reqs"] + ch["resps"]
                           if m["routine"] is not None})
        dids = sorted({m["did"] for m in ch["reqs"] + ch["resps"]
                       if m["did"] is not None})
        rx = f"0x{ch['resp']:X}" if ch["resp"] is not None else "(none)"
        tag = "confirmed" if ch["resp"] is not None else "unpaired"
        print(f"TX 0x{ch['req']:X} -> RX {rx}  [{tag}]")
        print("  services: " + ", ".join(UDS.get(s, f"0x{s:02X}") for s in svc))
        if routines:
            print("  routines: " + ", ".join(f"0x{r:04X}" for r in routines))
        if dids:
            print("  DIDs: " + ", ".join(f"0x{d:04X}" for d in dids))
        print(f"  {len(ch['reqs'])} req / {len(ch['resps'])} resp")
    print()


if __name__ == "__main__":
    main()
