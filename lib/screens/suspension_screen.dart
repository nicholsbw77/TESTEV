import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../main.dart';
import '../dbc/dbc_loader.dart';
import '../dbc/signal_store.dart';
import '../suspension/suspension_controller.dart';
import 'corner_calibration_screen.dart';

/// Air-suspension view. Pulls named signals from the generic [SignalStore],
/// so it shows whatever the currently-tapped bus provides:
///   - PT bus  -> pressures (TAS_pressure*), level, compressor, lean/twist
///   - CH bus  -> per-corner ride height in mm (FL/FR/RL/RR_Lvl)
///
/// On a MeatPi WiCAN connection it also exposes an **active ride-height
/// control** (UDS RoutineControl 0x0305 to ECU 0x64B). That transmits on the
/// live bus — the car physically moves — so it is armed per command behind a
/// confirmation, and the adapter is returned to listen-only afterwards.
class SuspensionScreen extends StatefulWidget {
  const SuspensionScreen({super.key});

  @override
  State<SuspensionScreen> createState() => _SuspensionScreenState();
}

class _SuspensionScreenState extends State<SuspensionScreen> {
  RideHeight? _selected;
  bool _busy = false;
  String _status = 'Idle';
  final List<String> _log = [];

  @override
  Widget build(BuildContext context) {
    final model = context.watch<AppModel>();
    final store = model.signals;

    return Scaffold(
      appBar: AppBar(
        leading: const BackButton(color: Color(0xFF90CAF9)),
        title: const Text(
          'AIR SUSPENSION',
          style: TextStyle(
            color: Color(0xFF90CAF9),
            fontWeight: FontWeight.w900,
            fontSize: 16,
            letterSpacing: 2,
          ),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.straighten, size: 20),
            color: const Color(0xFF90CAF9),
            tooltip: 'Corner calibration',
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => const CornerCalibrationScreen(),
              ),
            ),
          ),
        ],
        toolbarHeight: 44,
      ),
      body: ListView(
        padding: const EdgeInsets.all(10),
        children: [
          _busBanner(model.bus),
          const SizedBox(height: 8),
          _controlCard(model),
          const SizedBox(height: 8),
          if (store == null)
            const Padding(
              padding: EdgeInsets.all(24),
              child: Text('DBC not loaded — live values unavailable.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Color(0xFF78909C))),
            )
          else
            ..._signalChildren(model, store),
        ],
      ),
    );
  }

  // ── Active ride-height control ─────────────────────────────────────────

  Widget _controlCard(AppModel model) {
    final adapter = model.slcanAdapter;
    final enabled = adapter != null && !_busy;

    return Card(
      color: const Color(0xFF1A1030),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.height, color: Color(0xFFFFB74D), size: 18),
                const SizedBox(width: 6),
                const Text('RIDE HEIGHT CONTROL',
                    style: TextStyle(
                        color: Color(0xFFFFB74D),
                        fontSize: 12,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 1.5)),
                const Spacer(),
                if (_busy)
                  const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2)),
              ],
            ),
            const SizedBox(height: 6),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: const Color(0x33FF1744),
                borderRadius: BorderRadius.circular(6),
              ),
              child: const Text(
                '⚠ Transmits on the live CAN bus — the car will physically '
                'move. Requires MeatPi WiCAN on the CH bus. Make sure the car '
                'is safe to move (clear, in Park).',
                style: TextStyle(color: Color(0xFFFFCDD2), fontSize: 11),
              ),
            ),
            const SizedBox(height: 8),
            if (adapter == null)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  'Connect via MeatPi WiCAN to enable control. '
                  '(OBDLink cannot transmit raw UDS on this ECU.)',
                  style: TextStyle(color: Color(0xFFFFEB3B), fontSize: 11),
                ),
              )
            else ...[
              for (final h in RideHeight.values)
                RadioListTile<RideHeight>(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  value: h,
                  groupValue: _selected,
                  onChanged: enabled
                      ? (v) => setState(() => _selected = v)
                      : null,
                  activeColor: const Color(0xFFFFB74D),
                  title: Row(
                    children: [
                      Text(h.label,
                          style: const TextStyle(
                              color: Color(0xFFE0E0E0), fontSize: 14)),
                      const SizedBox(width: 8),
                      Text(
                        'opt 0x${h.option.toRadixString(16).toUpperCase().padLeft(2, '0')}'
                        '${h.captured ? '' : ' · inferred'}',
                        style: TextStyle(
                            color: h.captured
                                ? const Color(0xFF78909C)
                                : const Color(0xFFFFEB3B),
                            fontSize: 10,
                            fontFamily: 'RobotoMono'),
                      ),
                    ],
                  ),
                ),
              const SizedBox(height: 4),
              SizedBox(
                width: double.infinity,
                height: 44,
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFFFF6D00),
                  ),
                  onPressed: (enabled && _selected != null)
                      ? () => _sendHeight(model)
                      : null,
                  child: Text(
                    _selected == null
                        ? 'Select a height'
                        : 'ARM & SEND — ${_selected!.label}',
                    style: const TextStyle(
                        fontWeight: FontWeight.w900, letterSpacing: 1),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  const Text('Status: ',
                      style:
                          TextStyle(color: Color(0xFF78909C), fontSize: 11)),
                  Expanded(
                    child: Text(_status,
                        style: const TextStyle(
                            color: Color(0xFFCFD8DC), fontSize: 11)),
                  ),
                ],
              ),
              if (_log.isNotEmpty) ...[
                const SizedBox(height: 6),
                Container(
                  width: double.infinity,
                  height: 96,
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: const Color(0xFF0B1420),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: ListView(
                    reverse: true,
                    children: [
                      for (final line in _log.reversed)
                        Text(line,
                            style: TextStyle(
                                fontFamily: 'RobotoMono',
                                fontSize: 10,
                                color: line.startsWith('!!')
                                    ? const Color(0xFFFF8A80)
                                    : line.startsWith('---')
                                        ? const Color(0xFF00E676)
                                        : line.startsWith('>>>')
                                            ? const Color(0xFFFFEB3B)
                                            : const Color(0xFFCFD8DC))),
                    ],
                  ),
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }

  void _appendLog(String line) {
    if (!mounted) return;
    setState(() {
      _log.add(line);
      if (_log.length > 200) _log.removeRange(0, _log.length - 200);
    });
  }

  Future<void> _sendHeight(AppModel model) async {
    final adapter = model.slcanAdapter;
    final h = _selected;
    if (adapter == null || h == null) return;

    final confirm = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text('Command ${h.label}?'),
        content: Text(
          'Sends UDS routineControl 31 01 03 05 '
          '${h.option.toRadixString(16).toUpperCase().padLeft(2, '0')} to 0x64B '
          'on the live bus.\n\nThe car will physically move to ${h.label}. '
          'Make sure it is clear and in Park.'
          '${h.captured ? '' : '\n\nNote: this level is inferred, not captured '
              '— verify the car moves to the expected height.'}',
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel')),
          FilledButton(
              style:
                  FilledButton.styleFrom(backgroundColor: const Color(0xFFFF6D00)),
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Send')),
        ],
      ),
    );
    if (confirm != true) return;

    setState(() {
      _busy = true;
      _status = 'Arming active mode…';
    });
    final ctl = SuspensionController(adapter, onLog: _appendLog);
    try {
      await adapter.setListenOnly(false); // arm TX (normal SLCAN mode)
      ctl.open();
      _appendLog('--- Commanding ride height: ${h.label} '
          '(opt 0x${h.option.toRadixString(16).toUpperCase().padLeft(2, '0')}) ---');
      setState(() => _status = 'Sending…');
      // Drive the move to completion (sustained polling) so a raise has time
      // to run the compressor; the live CurrentLevel/TargetLevel below also
      // reflects the move as the ECU executes it.
      final res = await ctl.runHeight(
        h,
        onProgress: (s) {
          if (mounted) setState(() => _status = '${h.label}: $s');
        },
      );
      if (!mounted) return;
      setState(() => _status = '${h.label}: ${res.label}');
    } catch (e) {
      _appendLog('!! $e');
      if (mounted) setState(() => _status = 'Error: $e');
    } finally {
      try {
        await ctl.close();
      } catch (_) {}
      try {
        await adapter.setListenOnly(true); // return to safe read-only
        _appendLog('--- returned to listen-only ---');
      } catch (_) {}
      if (mounted) setState(() => _busy = false);
    }
  }

  // ── Read-only live signals (unchanged behaviour) ───────────────────────

  List<Widget> _signalChildren(AppModel model, SignalStore store) {
    final gallery = store.byName('TAS_pressureGallery');
    final reservoir = store.byName('TAS_pressureReservoir');
    final curLevel =
        store.byName('TAS_currentLevel') ?? store.byName('CurrentLevel');
    final tgtLevel =
        store.byName('TAS_targetLevel') ?? store.byName('TargetLevel');
    final comp = store.byName('TAS_compressorRun') ?? store.byName('CompRun');
    final lean = store.byName('TAS_leanDetected');
    final twist = store.byName('TAS_twistDetected');

    final fl = store.byName('FL_Lvl');
    final fr = store.byName('FR_Lvl');
    final rl = store.byName('RL_Lvl');
    final rr = store.byName('RR_Lvl');

    final anyData = [gallery, reservoir, curLevel, comp, fl, fr, rl, rr]
        .any((e) => e != null);

    return [
      if (!anyData) _noDataNote(model.bus),
      Row(
        children: [
          Expanded(
              child: _tile('GALLERY', _val(gallery), 'bar',
                  const Color(0xFF90CAF9))),
          Expanded(
              child: _tile('RESERVOIR', _val(reservoir), 'bar',
                  const Color(0xFF00E676))),
        ],
      ),
      const SizedBox(height: 4),
      Row(
        children: [
          Expanded(
              child: _tile('CURRENT LEVEL', _val(curLevel), '',
                  const Color(0xFFE0E0E0))),
          Expanded(
              child: _tile('TARGET LEVEL', _val(tgtLevel), '',
                  const Color(0xFF78909C))),
          Expanded(
              child: _tile('COMPRESSOR', _onOff(comp), '',
                  (comp != null && comp.value != 0)
                      ? const Color(0xFF00E676)
                      : const Color(0xFF546E7A))),
        ],
      ),
      const SizedBox(height: 10),
      _cornerHeights(fl, fr, rl, rr, store),
      if (lean != null || twist != null) ...[
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
                child: _tile('LEAN', _onOff(lean), '',
                    const Color(0xFFE0E0E0))),
            Expanded(
                child: _tile('TWIST', _onOff(twist), '',
                    const Color(0xFFE0E0E0))),
          ],
        ),
      ],
    ];
  }

  Widget _busBanner(TeslaBus bus) {
    final provides = bus == TeslaBus.pt
        ? 'PT provides pressures + level (TAS 0x22D). Per-corner mm height is on CH.'
        : 'CH provides per-corner ride height in mm. Pressures are on PT.';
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
          Text('READING FROM:  ${bus.code} · ${bus.label}',
              style: const TextStyle(
                  color: Color(0xFF00E676),
                  fontSize: 11,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 1)),
          const SizedBox(height: 4),
          Text(provides,
              style:
                  const TextStyle(color: Color(0xFF78909C), fontSize: 11)),
        ],
      ),
    );
  }

  Widget _noDataNote(TeslaBus bus) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text(
        'No suspension frames decoded yet on the ${bus.code} bus. With the '
        'MeatPi on this bus and the car awake, values appear as frames arrive.',
        style: const TextStyle(color: Color(0xFFFFEB3B), fontSize: 11),
      ),
    );
  }

  Widget _cornerHeights(LiveSignal? fl, LiveSignal? fr, LiveSignal? rl,
      LiveSignal? rr, SignalStore store) {
    final haveAny = [fl, fr, rl, rr].any((e) => e != null);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(
          children: [
            const Text('RIDE HEIGHT (mm)',
                style: TextStyle(
                    color: Color(0xFF90CAF9),
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 2)),
            const SizedBox(height: 10),
            if (!haveAny)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  'Per-corner mm height is on the CH bus — switch your MeatPi '
                  'to CH to read it.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Color(0xFF546E7A), fontSize: 11),
                ),
              )
            else
              Column(
                children: [
                  Row(children: [
                    Expanded(
                        child: _corner('FL', fl, store.byName('FL_Lvl_Adj'))),
                    const SizedBox(width: 24),
                    Expanded(
                        child: _corner('FR', fr, store.byName('FR_Lvl_Adj'))),
                  ]),
                  const SizedBox(height: 12),
                  Row(children: [
                    Expanded(
                        child: _corner('RL', rl, store.byName('RL_Lvl_Adj'))),
                    const SizedBox(width: 24),
                    Expanded(
                        child: _corner('RR', rr, store.byName('RR_Lvl_Adj'))),
                  ]),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget _corner(String label, LiveSignal? s, LiveSignal? adj) {
    final active = adj != null && adj.value != 0;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12),
      decoration: BoxDecoration(
        color: const Color(0xFF16213E),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: active ? const Color(0xFFFFEB3B) : const Color(0xFF1E3A5F),
          width: active ? 2 : 1,
        ),
      ),
      child: Column(
        children: [
          Text(label,
              style: const TextStyle(
                  color: Color(0xFF90CAF9),
                  fontSize: 11,
                  fontWeight: FontWeight.bold)),
          const SizedBox(height: 4),
          Text(s == null ? '—' : _fmt(s.value),
              style: const TextStyle(
                  color: Color(0xFFE0E0E0),
                  fontSize: 20,
                  fontWeight: FontWeight.w900,
                  fontFamily: 'RobotoMono')),
          Text(active ? 'leveling' : 'mm',
              style: TextStyle(
                  color: active
                      ? const Color(0xFFFFEB3B)
                      : const Color(0xFF78909C),
                  fontSize: 9)),
        ],
      ),
    );
  }

  Widget _tile(String label, String value, String unit, Color color) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
        child: Column(
          children: [
            Text(label,
                style: const TextStyle(
                    color: Color(0xFF78909C), fontSize: 9, letterSpacing: 1)),
            const SizedBox(height: 3),
            Text(value,
                textAlign: TextAlign.center,
                style: TextStyle(
                    color: color,
                    fontSize: 18,
                    fontWeight: FontWeight.w900,
                    fontFamily: 'RobotoMono')),
            if (unit.isNotEmpty)
              Text(unit,
                  style: const TextStyle(
                      color: Color(0xFF78909C), fontSize: 9)),
          ],
        ),
      ),
    );
  }

  String _val(LiveSignal? s) => s == null ? '—' : (s.label ?? _fmt(s.value));

  String _onOff(LiveSignal? s) =>
      s == null ? '—' : (s.value != 0 ? 'ON' : 'OFF');

  String _fmt(double v) {
    if (v == v.roundToDouble() && v.abs() < 1e15) return v.toStringAsFixed(0);
    final a = v.abs();
    if (a >= 100) return v.toStringAsFixed(1);
    if (a >= 1) return v.toStringAsFixed(2);
    return v.toStringAsFixed(3);
  }
}
