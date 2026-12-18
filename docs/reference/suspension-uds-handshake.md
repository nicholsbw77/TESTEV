# Suspension / chassis ECU UDS handshake (captured from Tesla Toolbox)

Captured 2026-12-12 with TESTEV in read-only capture mode while Tesla Toolbox
drove the car. Five captures, all consistent. This is the real diagnostic
exchange — not the periodic broadcast that earlier captures mistook for UDS.

## Addressing

| Direction | CAN ID | Notes |
|-----------|--------|-------|
| Request (tester → ECU) | `0x64B` | ISO-TP, 8-byte frames, `55` padding |
| Response (ECU → tester) | `0x65B` | request ID + 0x10 |

Bus: 500 kbps. All messages fit in a single ISO-TP frame (first byte =
`0x0L` where L is the payload length), so no multi-frame / flow-control was
needed in the captured session.

## The sequence Toolbox uses

Every actuation followed the same pattern:

| # | Request `0x64B` | Response `0x65B` | Meaning |
|---|-----------------|------------------|---------|
| 1 | `22 01 01` | `7F 22 31` | ReadDataByID 0x0101 → **rejected**, NRC 0x31 (requestOutOfRange) |
| 2 | `10 03` | `50 03 00 19 00 C8` | **DiagnosticSessionControl → Extended** (P2=25 ms, P2\*=2000 ms) |
| 3 | `31 01 03 05 03` | `71 01 03 05 00` | **RoutineControl: start** routine `0x0305`, option `03` |
| 4 | `31 03 03 05` | `71 03 03 05 01` | RoutineControl: requestResults `0x0305` → running (`01`) |
| … | `31 03 03 05` | `71 03 03 05 A4` | …polled ~every 2 s until result `A4` (complete) |
| 5 | `31 02 03 05` | `71 02 03 05 A4` | **RoutineControl: stop** routine `0x0305` |

### Key findings

- **No SecurityAccess (0x27) is required.** The only "unlock" is the session
  change `10 03`. This is unlike the BMS clear (0x602/0x612), which needs a
  seed→key exchange. Suspension routines ran on the extended session alone.
- The `22 01 01` read stays rejected (NRC 0x31) even in the extended session —
  that particular DID needs something more, but the routines do not.
- Byte 5 of the start request is a **routine option/parameter** (`03` or `06`
  observed) — the likely height/target selector.

## Routine catalog observed

| Routine | Start request | Seen options | Notes |
|---------|---------------|--------------|-------|
| `0x0305` | `31 01 03 05 <opt>` | `03`, `06` | start→poll→stop; result code `A4` on completion |
| `0x0309` | `31 01 03 09` | (none) | separate routine; poll result `02` |

Request `0x0305` option `0x03` vs `0x06` are two distinct actuations. The full
Low / Standard / High / Very-High mapping is **not yet confirmed** — only two
`0x0305` options plus `0x0309` were captured. To build a reliable ride-height
control, capture one labeled session per height and extract the start byte.

## Per-capture breakdown

| File (ms epoch) | Routines exercised |
|-----------------|--------------------|
| `1797109749131` | `0305` opt `03`, then `0309` |
| `1797109789519` | `0305` opt `06` |
| `1797109813139` | `0305` opt `03` |
| `1797109835547` | `0305` poll-only (captured mid-routine) |
| `1797109860451` | `0305` opt `06` |

## Replaying this (what the app would need)

TESTEV is currently **listen-only / silent** on both adapters, so it can see
this exchange but cannot send it. To issue these commands the app must:

1. Open the adapter in an **active (transmitting) mode** — SLCAN `O` (normal)
   instead of `L` (listen-only), or the ELM327 active path.
2. Send ISO-TP single frames to `0x64B`:
   - `10 03` (enter extended session)
   - `31 01 03 05 <opt>` (start routine)
   - optionally poll `31 03 03 05` and stop `31 02 03 05`
3. Parse `0x65B` responses to confirm positive (`71 …`) vs negative (`7F …`).

> ⚠️ **Safety:** transmitting on a live vehicle bus actuates real hardware
> (the car physically raises/lowers). This is why the default is listen-only.
> Any transmit path must be explicit and deliberate, and should only start a
> routine the user has selected.
