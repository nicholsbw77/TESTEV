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
  Future<bool> startSession() async {
    final ch = _ch;
    if (ch == null) throw StateError('open() first');
    _log('>>> 10 03   (extended session)');
    try {
      final reply = await ch.sendRecv([0x10, 0x03]);
      final ok = reply.isNotEmpty && reply[0] == 0x50;
      _log('<<< ${_hex(reply)}   ${ok ? '(session opened)' : '(unexpected)'}');
      _sessionOpen = ok;
      return ok;
    } on IsoTpError catch (e) {
      _log('!! $e');
      _sessionOpen = false;
      return false;
    }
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

  // ── helpers ──────────────────────────────────────────────────────────

  void _log(String s) => onLog?.call(s);
  static String _b(int v) =>
      v.toRadixString(16).toUpperCase().padLeft(2, '0');
  static String _hex(List<int> b) => b.map(_b).join(' ');
}
