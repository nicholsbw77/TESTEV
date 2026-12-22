import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../main.dart';
import '../dbc/signal_store.dart';
import '../can/slcan_adapter.dart';
import '../suspension/corner_calibration_controller.dart';

/// Per-corner ride-height calibration helper.
///
/// The measure-and-compare workflow works now: it shows each corner's live mm
/// (CH bus) next to a measurement you type in, and flags corners that differ.
/// The move / reset-reference controls stay disabled until the UDS calibration
/// routines are captured from Toolbox and wired into
/// [CornerCalibrationController].
class CornerCalibrationScreen extends StatefulWidget {
  const CornerCalibrationScreen({super.key});

  @override
  State<CornerCalibrationScreen> createState() =>
      _CornerCalibrationScreenState();
}

class _CornerCalibrationScreenState extends State<CornerCalibrationScreen> {
  /// A corner more than this far from your measurement is flagged.
  static const double _thresholdMm = 5;

  final Map<Corner, TextEditingController> _meas = {
    for (final c in Corner.values) c: TextEditingController(),
  };
  String _status = '';
  bool _busy = false;

  @override
  void dispose() {
    for (final c in _meas.values) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final model = context.watch<AppModel>();
    final store = model.signals;
    final adapter = model.slcanAdapter;
    final wired = CornerCalibrationController.routinesCaptured;

    return Scaffold(
      appBar: AppBar(
        leading: const BackButton(color: Color(0xFF90CAF9)),
        title: const Text(
          'CORNER CALIBRATION',
          style: TextStyle(
            color: Color(0xFF90CAF9),
            fontWeight: FontWeight.w900,
            fontSize: 15,
            letterSpacing: 1.5,
          ),
        ),
        toolbarHeight: 44,
      ),
      body: ListView(
        padding: const EdgeInsets.all(10),
        children: [
          _banner(wired, adapter != null),
          const SizedBox(height: 8),
          for (final c in Corner.values)
            _cornerCard(c, store, adapter, wired),
          const SizedBox(height: 10),
          _resetButton(adapter, wired),
          if (_status.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text('Status: $_status',
                  style: const TextStyle(
                      color: Color(0xFFCFD8DC), fontSize: 12)),
            ),
        ],
      ),
    );
  }

  Widget _banner(bool wired, bool haveAdapter) {
    final lines = <String>[
      'Type your measured height for each corner (e.g. from the fender lip) to '
          'see how it compares to what the car reports — corners off by more '
          'than ${_thresholdMm.toStringAsFixed(0)} mm are flagged.',
    ];
    if (!wired) {
      lines.add('The move and reset-reference controls are disabled: those UDS '
          'routines still need to be captured from a Toolbox ride-height '
          'calibration, then wired in.');
    } else if (!haveAdapter) {
      lines.add('Connect via MeatPi WiCAN (CH bus) to enable the move / reset '
          'controls.');
    }
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: const Color(0xFF16213E),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final l in lines) ...[
            Text(l,
                style: const TextStyle(
                    color: Color(0xFF90CAF9), fontSize: 11, height: 1.3)),
            const SizedBox(height: 4),
          ],
        ],
      ),
    );
  }

  Widget _cornerCard(
      Corner c, SignalStore? store, SlcanAdapter? adapter, bool wired) {
    final liveSig = store?.byName(c.signal);
    final live = liveSig?.value;
    final adj = store?.byName(c.adjSignal)?.value;
    final leveling = adj != null && adj != 0;

    final measured = double.tryParse(_meas[c]!.text.trim());
    final double? delta =
        (live != null && measured != null) ? measured - live : null;
    final needsAdj = delta != null && delta.abs() > _thresholdMm;

    final canMove = wired && adapter != null && !_busy;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(c.code,
                    style: const TextStyle(
                        color: Color(0xFF90CAF9),
                        fontSize: 16,
                        fontWeight: FontWeight.w900)),
                const SizedBox(width: 6),
                Text(c.label,
                    style: const TextStyle(
                        color: Color(0xFF78909C), fontSize: 11)),
                const Spacer(),
                if (leveling)
                  const Text('leveling',
                      style: TextStyle(
                          color: Color(0xFFFFEB3B), fontSize: 10)),
              ],
            ),
            const SizedBox(height: 6),
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                // Car-reported live height
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('CAR REPORTS',
                          style: TextStyle(
                              color: Color(0xFF78909C),
                              fontSize: 9,
                              letterSpacing: 1)),
                      Text(live == null ? '—' : '${_fmt(live)} mm',
                          style: const TextStyle(
                              color: Color(0xFFE0E0E0),
                              fontSize: 20,
                              fontWeight: FontWeight.w900,
                              fontFamily: 'RobotoMono')),
                    ],
                  ),
                ),
                // Your measurement
                SizedBox(
                  width: 110,
                  child: TextField(
                    controller: _meas[c],
                    keyboardType: const TextInputType.numberWithOptions(
                        decimal: true, signed: true),
                    onChanged: (_) => setState(() {}),
                    style: const TextStyle(
                        color: Colors.white,
                        fontFamily: 'RobotoMono',
                        fontSize: 14),
                    decoration: InputDecoration(
                      isDense: true,
                      labelText: 'measured',
                      labelStyle: const TextStyle(
                          color: Color(0xFF78909C), fontSize: 11),
                      suffixText: 'mm',
                      suffixStyle: const TextStyle(
                          color: Color(0xFF78909C), fontSize: 11),
                      filled: true,
                      fillColor: const Color(0xFF16213E),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(6),
                        borderSide:
                            const BorderSide(color: Color(0xFF1E3A5F)),
                      ),
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 8),
                    ),
                  ),
                ),
              ],
            ),
            if (delta != null) ...[
              const SizedBox(height: 6),
              Text(
                'Δ ${delta >= 0 ? '+' : ''}${_fmt(delta)} mm'
                '${needsAdj ? '  · needs adjustment' : '  · within tolerance'}',
                style: TextStyle(
                    color: needsAdj
                        ? const Color(0xFFFFB74D)
                        : const Color(0xFF00E676),
                    fontSize: 12,
                    fontWeight: FontWeight.bold),
              ),
            ],
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: canMove
                        ? () => _nudge(adapter, c, raise: false)
                        : null,
                    icon: const Icon(Icons.arrow_downward, size: 16),
                    label: const Text('Lower'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: canMove
                        ? () => _nudge(adapter, c, raise: true)
                        : null,
                    icon: const Icon(Icons.arrow_upward, size: 16),
                    label: const Text('Raise'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _resetButton(SlcanAdapter? adapter, bool wired) {
    final canReset = wired && adapter != null && !_busy;
    return SizedBox(
      width: double.infinity,
      height: 44,
      child: FilledButton.icon(
        style: FilledButton.styleFrom(
          backgroundColor:
              canReset ? const Color(0xFFFF6D00) : const Color(0xFF37474F),
        ),
        onPressed: canReset ? _reset : null,
        icon: const Icon(Icons.restart_alt),
        label: Text(wired
            ? 'ZERO / RESET REFERENCE'
            : 'ZERO / RESET REFERENCE (needs capture)'),
      ),
    );
  }

  Future<void> _nudge(SlcanAdapter adapter, Corner c,
      {required bool raise}) async {
    setState(() => _busy = true);
    final ctl = CornerCalibrationController(adapter);
    try {
      await adapter.setListenOnly(false);
      ctl.open();
      final res = await ctl.adjustCorner(c, raise: raise);
      if (mounted) {
        setState(() =>
            _status = '${c.code} ${raise ? 'raise' : 'lower'}: ${res.label}');
      }
    } catch (e) {
      if (mounted) setState(() => _status = '${c.code}: error $e');
    } finally {
      try {
        await ctl.close();
      } catch (_) {}
      try {
        await adapter.setListenOnly(true);
      } catch (_) {}
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _reset() async {
    final adapter = context.read<AppModel>().slcanAdapter;
    if (adapter == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Reset ride-height reference?'),
        content: const Text(
            'Zeros the stored calibration reference. Only do this as part of a '
            'ride-height calibration.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Reset')),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _busy = true);
    final ctl = CornerCalibrationController(adapter);
    try {
      await adapter.setListenOnly(false);
      ctl.open();
      final res = await ctl.resetReference();
      if (mounted) setState(() => _status = 'reset reference: ${res.label}');
    } catch (e) {
      if (mounted) setState(() => _status = 'reset error: $e');
    } finally {
      try {
        await ctl.close();
      } catch (_) {}
      try {
        await adapter.setListenOnly(true);
      } catch (_) {}
      if (mounted) setState(() => _busy = false);
    }
  }

  String _fmt(double v) {
    if (v == v.roundToDouble() && v.abs() < 1e9) return v.toStringAsFixed(0);
    return v.toStringAsFixed(1);
  }
}
