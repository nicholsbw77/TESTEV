#!/usr/bin/env python3
"""Capture raw CAN frames from a WiCAN / MeatPi over SLCAN-TCP to a CSV.

Pure standard library — no pip installs. Run it on a PC on the same network as
the WiCAN while you perform a raise/lower in Tesla Toolbox, then feed the CSV to
uds_analyze.py to recover the diagnostic ids + routine.

    python wican_capture.py --host 192.168.80.1 --port 3333 --out raise.csv

Stop with Ctrl+C. CSV columns: t_us,id,len,data  (id/data hex; matches the
format the in-app capture mode and uds_analyze.py expect).

Notes
-----
* --host: the WiCAN's address. 192.168.80.1 is its own soft-AP; if the WiCAN
  joined your LAN instead, use that address (e.g. 192.168.50.158).
* Opens the channel in normal mode ("O"). For a purely passive sniff that never
  ACKs the bus, pass --listen (sends "L" instead) if your WiCAN supports it.
* S6 = 500 kbit/s, which is the Model S PT/CH bus rate.
"""
import argparse
import socket
import time


def slcan_open(sock, bitrate, listen):
    for cmd in (b"C\r", bitrate.encode() + b"\r", (b"L\r" if listen else b"O\r")):
        sock.sendall(cmd)
        time.sleep(0.05)


def parse_line(line):
    """Parse an SLCAN 't'/'T' frame line -> (id, [bytes]) or None."""
    if not line:
        return None
    k = line[0]
    try:
        if k == "t":  # standard id: t III L DD..
            cid = int(line[1:4], 16)
            dlc = int(line[4], 16)
            d = line[5:5 + dlc * 2]
        elif k == "T":  # extended id: T IIIIIIII L DD..
            cid = int(line[1:9], 16)
            dlc = int(line[9], 16)
            d = line[10:10 + dlc * 2]
        else:
            return None  # r/R (RTR), z/Z (ack), bell (error), version, etc.
        if len(d) < dlc * 2:
            return None
        data = [int(d[i:i + 2], 16) for i in range(0, dlc * 2, 2)]
        return cid, data
    except (ValueError, IndexError):
        return None


def main():
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--host", default="192.168.80.1")
    ap.add_argument("--port", type=int, default=3333)
    ap.add_argument("--bitrate", default="S6", help="SLCAN bitrate code (S6=500k)")
    ap.add_argument("--listen", action="store_true",
                    help="open listen-only (passive sniff, no bus ACK)")
    ap.add_argument("--out", default="capture.csv")
    args = ap.parse_args()

    sock = socket.create_connection((args.host, args.port), timeout=5)
    sock.settimeout(1.0)
    slcan_open(sock, args.bitrate, args.listen)
    print(f"Capturing from {args.host}:{args.port} -> {args.out}   (Ctrl+C to stop)")

    t0 = time.perf_counter()
    n = 0
    buf = b""
    with open(args.out, "w", newline="") as f:
        f.write("t_us,id,len,data\n")
        try:
            while True:
                try:
                    chunk = sock.recv(4096)
                except socket.timeout:
                    continue
                if not chunk:
                    break
                buf += chunk
                while b"\r" in buf:
                    raw, buf = buf.split(b"\r", 1)
                    pr = parse_line(raw.decode("ascii", "ignore").strip())
                    if pr is None:
                        continue
                    cid, data = pr
                    t_us = int((time.perf_counter() - t0) * 1e6)
                    hexd = " ".join(f"{b:02X}" for b in data)
                    f.write(f"{t_us},{cid:X},{len(data)},{hexd}\n")
                    n += 1
                    if n % 500 == 0:
                        print(f"\r{n} frames", end="", flush=True)
        except KeyboardInterrupt:
            pass
        finally:
            try:
                sock.sendall(b"C\r")
            except OSError:
                pass
            sock.close()
    print(f"\nSaved {n} frames to {args.out}")


if __name__ == "__main__":
    main()
