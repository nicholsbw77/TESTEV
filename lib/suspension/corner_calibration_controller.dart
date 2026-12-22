import 'dart:async';

import '../bms/isotp_channel.dart';
import '../can/slcan_adapter.dart';
import 'suspension_controller.dart' show SuspensionResult;

/// The four air-suspension corners, with the CH-bus DBC signal names that
/// report each corner's live ride height (mm) and its "actively leveling" flag.
enum Corner {
  fl('FL', 'Front Left', 'FL_Lvl', 'FL_Lvl_Adj'),
  fr('FR', 'Front Right', 'FR_Lvl', 'FR_Lvl_Adj'),
  rl('RL', 'Rear Left', 'RL_Lvl', 'RL_Lvl_Adj'),
  rr('RR', 'Rear Right', 'RR_Lvl', 'RR_Lvl_Adj');

  final String code;
  final String label;
  final String signal;
  final String adjSignal;
  const Corner(this.code, this.label, this.signal, this.adjSignal);
}

/// Per-corner ride-height **calibration** over UDS (request 0x64B / resp 0x65B).
///
/// SCAFFOLD — the per-corner adjust and reset-reference routines have **not
/// been captured yet**. [cornerAdjustRoutine] / [resetReferenceRoutine] stay
/// null until they're decoded from a Tesla Toolbox ride-height calibration
/// capture; while null, [routinesCaptured] is false and the UI keeps the
/// move/reset controls disabled.
///
/// Wiring later is small: set the two routine IDs (and [cornerOption] per
/// corner / direction) from the capture, then fill the two `TODO(capture)`
/// sends below — the ISO-TP session plumbing here already matches
/// [SuspensionController].
class CornerCalibrationController {
  final SlcanAdapter adapter;
  final int txId;
  final int rxId;

  /// routineControl id for a per-corner adjust/move. Null until captured.
  static int? cornerAdjustRoutine;

  /// routineControl id to zero/reset the ride-height reference. Null until
  /// captured.
  static int? resetReferenceRoutine;

  /// Option byte selecting a corner (and/or direction) for
  /// [cornerAdjustRoutine]. Filled from the capture.
  static Map<Corner, int> cornerOption = {};

  /// True once the calibration routines have been captured and wired.
  static bool get routinesCaptured =>
      cornerAdjustRoutine != null && resetReferenceRoutine != null;

  IsoTpChannel? _ch;

  CornerCalibrationController(this.adapter,
      {this.txId = 0x64B, this.rxId = 0x65B});

  void open() => _ch = IsoTpChannel(adapter, txId: txId, rxId: rxId)..open();

  Future<void> close() async {
    await _ch?.close();
    _ch = null;
  }

  /// Nudge one corner up or down. Returns a pending result until the routine
  /// is captured.
  Future<SuspensionResult> adjustCorner(Corner c, {required bool raise}) async {
    if (!routinesCaptured) {
      return const SuspensionResult(
          accepted: false, error: 'corner-adjust routine not captured yet');
    }
    // TODO(capture): ensure extended session (10 03), then send
    //   31 01 <cornerAdjustRoutine hi/lo> <cornerOption[c]> <direction> via _ch.
    return const SuspensionResult(accepted: false, error: 'not implemented');
  }

  /// Zero / reset the ride-height calibration reference. Pending until captured.
  Future<SuspensionResult> resetReference() async {
    if (!routinesCaptured) {
      return const SuspensionResult(
          accepted: false, error: 'reset-reference routine not captured yet');
    }
    // TODO(capture): ensure extended session, then send
    //   31 01 <resetReferenceRoutine hi/lo> via _ch.
    return const SuspensionResult(accepted: false, error: 'not implemented');
  }
}
