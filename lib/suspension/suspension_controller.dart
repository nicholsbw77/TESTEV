import 'dart:async';

import '../bms/isotp_channel.dart';
import '../can/slcan_adapter.dart';

/// Tesla air-suspension ride heights, with the RoutineControl option byte
/// that selects each one.
///
/// Derived from Tesla Toolbox captures (see
/// docs/reference/suspension-uds-handshake.md): the ride-height routine is
/// `0x0305`, started with `31 01 03 05 <option>`. The option is an ordinal
/// level — the CH-bus DBC defines TargetLevel as a 3-bit field [0..7].
///
///   * `0x03` (Low) and `0x06` (Very High) were **captured** directly.
///   * `0x04` (Standard) and `0x05` (High) are the two contiguous middle
///     levels between them — inferred, confirmable on the car by watching
///     the live CurrentLevel / TargetLevel the CH bus reports back.
enum RideHeight {
  low('Low', 0x03, captured: true),
  standard('Standard', 0x04, captured: false),
  high('High', 0x05, captured: false),
  veryHigh('Very High', 0x06, captured: true);

  final String label;
  final int option;

  /// True if this option byte was captured directly from Toolbox (vs the
  /// two middle levels inferred by contiguity).
  final bool captured;

  const RideHeight(this.label, this.option, {required this.captured});
}

/// Outcome of a ride-height command.
class SuspensionResult {
  final bool accepted; // ECU echoed 71 01 03 05
  final int? statusByte; // first status byte of the positive response
  final String? error; // NRC / timeout / unexpected (null on success)

  const SuspensionResult({
    required this.accepted,
    this.statusByte,
    this.error,
  });

  String get label {
    if (!accepted) return 'REJECTED: ${error ?? 'no positive response'}';
    if (statusByte != null) {
      return 'accepted (status '
          '0x${statusByte!.toRadixString(16).toUpperCase().padLeft(2, '0')})';
    }
    return 'accepted';
  }
}

/// A diagnostic trouble code read from the chassis ECU (service 0x19).
class ChassisDtc {
  /// 3-byte DTC (ISO 14229 high-mid-low).
  final int code;

  /// DTC status byte (bit0 = testFailed, bit3 = confirmed, …).
  final int status;

  const ChassisDtc(this.code, this.status);

  String get hex => code.toRadixString(16).toUpperCase().padLeft(6, '0');
  String get statusHex =>
      status.toRadixString(16).toUpperCase().padLeft(2, '0');
}

/// Drives the Tesla air-suspension ECU over UDS RoutineControl, on top of a
/// raw-CAN [SlcanAdapter] (MeatPi WiCAN). Reuses the generic [IsoTpChannel].
///
/// Confirmed addressing (from captures): request 0x64B, response 0x65B.
/// Unlike the BMS, this ECU needs **no SecurityAccess** — only an extended
/// diagnostic session (`10 03`).
///
/// Transmitting requires the adapter in **active** (non-listen-only) mode;
/// the caller arms that with [SlcanAdapter.setListenOnly]`(false)` and should
/// return it to listen-only afterwards.
class SuspensionController {
  final SlcanAdapter adapter;
  final int txId;
  final int rxId;
  final void Function(String line)? onLog;

  /// RoutineControl identifier for ride-height actuation (`0x0305`).
  static const int kRideHeightRoutine = 0x0305;

  IsoTpChannel? _ch;
  bool _sessionOpen = false;

  SuspensionController(
    this.adapter, {
    this.txId = 0x64B,
    this.rxId = 0x65B,
    this.onLog,
  });

  bool get sessionOpen => _sessionOpen;

  void open() {
    _ch = IsoTpChannel(adapter, txId: txId, rxId: rxId)..open();
  }

  Future<void> close() async {
    await _ch?.close();
    _ch = null;
    _sessionOpen = false;
  }

  // ── UDS steps ──────────────────────────────────────────────────────────

  /// `10 03` — DiagnosticSessionControl → extended. Returns true on `50 03`.
  Future<bool> startSession({int retries = 3}) async {
    final ch = _ch;
    if (ch == null) throw StateError('open() first');

    // Toolbox precedes the session with a ReadDataByID the ECU rejects; it
    // appears to wake the diagnostic stack. Mirror it (ignore the result).
    try {
      await ch.sendRecv([0x22, 0x01, 0x01]);
    } catch (_) {}

    for (var attempt = 1; attempt <= retries; attempt++) {
      _log('>>> 10 03   (extended session, try $attempt/$retries)');
      try {
        final reply = await ch.sendRecv([0x10, 0x03]);
        final ok = reply.isNotEmpty && reply[0] == 0x50;
        _log('<<< ${_hex(reply)}   ${ok ? '(session opened)' : '(unexpected)'}');
        if (ok) {
          _sessionOpen = true;
          return true;
        }
      } on IsoTpNegativeResponse catch (e) {
        // A negative response means the ECU heard us — retrying won't help.
        _log('!! ${e.message}');
        _sessionOpen = false;
        return false;
      } on IsoTpError catch (e) {
        _log('!! $e (retrying)');
      }
    }
    _sessionOpen = false;
    return false;
  }

  /// Start the ride-height routine for [h]:  `31 01 03 05 <option>`.
  /// Opens the session first if it isn't already. Returns a [SuspensionResult].
  Future<SuspensionResult> setHeight(RideHeight h) async {
    final ch = _ch;
    if (ch == null) throw StateError('open() first');
    if (!_sessionOpen) {
      final ok = await startSession();
      if (!ok) {
        return const SuspensionResult(
            accepted: false, error: 'extended session rejected');
      }
    }
    final hi = (kRideHeightRoutine >> 8) & 0xFF;
    final lo = kRideHeightRoutine & 0xFF;
    _log('>>> 31 01 ${_b(hi)} ${_b(lo)} ${_b(h.option)}   '
        '(startRoutine ride height → ${h.label})');
    try {
      final reply = await ch.sendRecv([0x31, 0x01, hi, lo, h.option]);
      _log('<<< ${_hex(reply)}');
      final ok = reply.length >= 4 &&
          reply[0] == 0x71 &&
          reply[1] == 0x01 &&
          reply[2] == hi &&
          reply[3] == lo;
      if (ok) {
        return SuspensionResult(
            accepted: true,
            statusByte: reply.length > 4 ? reply[4] : null);
      }
      return const SuspensionResult(
          accepted: false, error: 'unexpected reply');
    } on IsoTpNegativeResponse catch (e) {
      _log('!! ${e.message}');
      return SuspensionResult(accepted: false, error: e.message);
    } on IsoTpError catch (e) {
      _log('!! $e');
      return SuspensionResult(accepted: false, error: e.toString());
    }
  }

  /// `31 03 03 05` — requestRoutineResults. Returns the status byte (e.g.
  /// 0x01 running, 0xA4 complete) or null. Logs the raw reply.
  Future<int?> pollResult() async {
    final ch = _ch;
    if (ch == null) return null;
    final hi = (kRideHeightRoutine >> 8) & 0xFF;
    final lo = kRideHeightRoutine & 0xFF;
    try {
      final reply = await ch.sendRecv([0x31, 0x03, hi, lo]);
      _log('<<< ${_hex(reply)}   (results)');
      if (reply.length > 4 && reply[0] == 0x71) return reply[4];
    } on IsoTpError catch (e) {
      _log('!! poll: $e');
    }
    return null;
  }

  /// `31 02 03 05` — stopRoutine (best-effort; acknowledges completion).
  Future<void> stopRoutine() async {
    final ch = _ch;
    if (ch == null) return;
    final hi = (kRideHeightRoutine >> 8) & 0xFF;
    final lo = kRideHeightRoutine & 0xFF;
    _log('>>> 31 02 ${_b(hi)} ${_b(lo)}   (stopRoutine)');
    try {
      final reply = await ch.sendRecv([0x31, 0x02, hi, lo]);
      _log('<<< ${_hex(reply)}   (stopped)');
    } on IsoTpError catch (e) {
      _log('!! stop: $e');
    }
  }

  // ── Diagnostic trouble codes (chassis ECU) ─────────────────────────────

  /// Send [req]; if the ECU answers with a negative response, open an extended
  /// session (`10 03`) and retry once. DTC services usually work in the default
  /// session, but some ECUs gate them behind the extended session.
  Future<List<int>> _sendWithSessionFallback(
      List<int> req, String label) async {
    final ch = _ch;
    if (ch == null) throw StateError('open() first');
    _log('>>> ${_hex(req)}   ($label)');
    try {
      final reply = await ch.sendRecv(req);
      _log('<<< ${_hex(reply)}');
      return reply;
    } on IsoTpNegativeResponse catch (e) {
      _log('!! ${e.message} — retrying after 10 03');
      if (await startSession()) {
        final reply = await ch.sendRecv(req);
        _log('<<< ${_hex(reply)}');
        return reply;
      }
      rethrow;
    }
  }

  /// `19 02 <mask>` — reportDTCByStatusMask. Returns the stored DTCs (possibly
  /// empty). Throws on an unexpected reply.
  Future<List<ChassisDtc>> readDtcs({int statusMask = 0xFF}) async {
    final reply = await _sendWithSessionFallback(
        [0x19, 0x02, statusMask], 'readDTCByStatusMask');
    // Positive: 59 02 <availabilityMask> then N × (DTC hi, mid, lo, status).
    if (reply.length < 3 || reply[0] != 0x59 || reply[1] != 0x02) {
      throw IsoTpError('unexpected readDTC reply (${_hex(reply)})');
    }
    final out = <ChassisDtc>[];
    for (var i = 3; i + 3 < reply.length; i += 4) {
      final code = (reply[i] << 16) | (reply[i + 1] << 8) | reply[i + 2];
      out.add(ChassisDtc(code, reply[i + 3]));
    }
    return out;
  }

  /// `14 FF FF FF` — ClearDiagnosticInformation (all groups). Returns a result
  /// that is accepted on a `54` positive response. This is the UDS equivalent
  /// of the fault clearing itself once the car drives off and re-evaluates.
  Future<SuspensionResult> clearDtcs() async {
    try {
      final reply = await _sendWithSessionFallback(
          [0x14, 0xFF, 0xFF, 0xFF], 'clearDiagnosticInformation (all)');
      final ok = reply.isNotEmpty && reply[0] == 0x54;
      return SuspensionResult(
          accepted: ok,
          error: ok ? null : 'unexpected clear reply (${_hex(reply)})');
    } on IsoTpNegativeResponse catch (e) {
      return SuspensionResult(accepted: false, error: e.message);
    } on IsoTpError catch (e) {
      return SuspensionResult(accepted: false, error: e.toString());
    }
  }

  /// Full move: open the session (with retry), start the ride-height routine,
  /// then **poll results until the ECU reports it is no longer running**
  /// (status != 0x01) or [timeout] elapses. This sustains the move — a lower
  /// vents fast, but a raise needs the compressor to run for several seconds —
  /// mirroring how Tesla Toolbox holds the routine open. Polling also keeps the
  /// diagnostic session alive. Stops the routine at the end.
  Future<SuspensionResult> runHeight(
    RideHeight h, {
    Duration pollInterval = const Duration(milliseconds: 1500),
    Duration timeout = const Duration(seconds: 45),
    void Function(String status)? onProgress,
  }) async {
    final start = await setHeight(h);
    if (!start.accepted) return start;
    onProgress?.call('moving to ${h.label}…');

    final deadline = DateTime.now().add(timeout);
    int? last = start.statusByte;
    while (DateTime.now().isBefore(deadline)) {
      await Future.delayed(pollInterval);
      final st = await pollResult(); // 31 03 03 05 — also keeps session alive
      if (st == null) continue; // transient miss — keep polling
      last = st;
      if (st == 0x01) {
        onProgress?.call('moving… (running)');
        continue;
      }
      onProgress?.call('settled (status 0x${_b(st)})');
      break;
    }
    await stopRoutine();
    return SuspensionResult(accepted: true, statusByte: last);
  }

  // ── helpers ──────────────────────────────────────────────────────────

  void _log(String s) => onLog?.call(s);
  static String _b(int v) =>
      v.toRadixString(16).toUpperCase().padLeft(2, '0');
  static String _hex(List<int> b) => b.map(_b).join(' ');
}
