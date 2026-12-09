# TESTEV capture tools

PC-side helpers to discover a Tesla diagnostic command (e.g. the air-suspension
raise/lower) by sniffing the CAN bus with a WiCAN / MeatPi over SLCAN-TCP.
Pure Python standard library — no installs, no venv.

## 1. Capture

Wire the MeatPi to the target bus (**CH** for suspension). On a PC on the same
network as the WiCAN:

```
python wican_capture.py --host 192.168.80.1 --port 3333 --out raise.csv
```

`--host` is wherever your WiCAN lives — its own soft-AP is `192.168.80.1`; on
your home LAN it may be e.g. `192.168.50.158`. While it records, perform a
**raise then a lower in Tesla Toolbox** (Toolbox uses the UDS diagnostic path
these tools look for; the car's own screen uses ordinary control messages).
Stop with Ctrl+C.

## 2. Analyze

```
python uds_analyze.py raise.csv
```

Prints diagnostic channels ranked by how diagnostic they look. The top
`confirmed` channel is the suspension ECU, e.g.:

```
TX 0x641 -> RX 0x651  [confirmed]
  services: DiagSessionControl, TesterPresent, RoutineControl
  routines: 0x1234
```

Those TX/RX ids and the routine are exactly what `lower_toggle.py` needs (it
ships with placeholders) and what the in-app raise/lower toggle will use. The
logic mirrors the app's analyzer in `lib/can/isotp_uds.dart`.

> Capturing from the phone instead? The in-app **UDS Capture** screen (radar
> icon on the dashboard) does the same thing on-device. A TesLAX log can also be
> analyzed once converted to the `t_us,id,len,data` CSV format above.
