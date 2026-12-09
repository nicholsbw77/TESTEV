import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../main.dart';
import '../dbc/dbc_loader.dart';
import '../dbc/signal_store.dart';

/// Air-suspension view. Pulls named signals from the generic [SignalStore],
/// so it shows whatever the currently-tapped bus provides:
///   - PT bus  -> pressures (TAS_pressure*), level, compressor, lean/twist
///   - CH bus  -> per-corner ride height in mm (FL/FR/RL/RR_Lvl)
class SuspensionScreen extends StatelessWidget {
  const SuspensionScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final model = context.watch<AppModel>();
    final store = model.signals;

    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'AIR SUSPENSION',
          style: TextStyle(
            color: Color(0xFF90CAF9),
            fontWeight: FontWeight.w900,
            fontSize: 16,
            letterSpacing: 2,
          ),
        ),
        toolbarHeight: 44,
      ),
      body: store == null
          ? const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text('DBC not loaded.',
                    style: TextStyle(color: Color(0xFF78909C))),
              ),
            )
          : _body(model, store),
    );
  }

  Widget _body(AppModel model, SignalStore store) {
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

    return ListView(
      padding: const EdgeInsets.all(10),
      children: [
        _busBanner(model.bus),
        const SizedBox(height: 8),
        if (!anyData) _noDataNote(model.bus),
        Row(
          children: [
            Expanded(child: _tile('GALLERY', _val(gallery), 'bar',
                const Color(0xFF90CAF9))),
            Expanded(child: _tile('RESERVOIR', _val(reservoir), 'bar',
                const Color(0xFF00E676))),
          ],
        ),
        const SizedBox(height: 4),
        Row(
          children: [
            Expanded(child: _tile('CURRENT LEVEL', _val(curLevel), '',
                const Color(0xFFE0E0E0))),
            Expanded(child: _tile('TARGET LEVEL', _val(tgtLevel), '',
                const Color(0xFF78909C))),
            Expanded(child: _tile('COMPRESSOR', _onOff(comp), '',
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
              Expanded(child: _tile('LEAN', _onOff(lean), '',
                  const Color(0xFFE0E0E0))),
              Expanded(child: _tile('TWIST', _onOff(twist), '',
                  const Color(0xFFE0E0E0))),
            ],
          ),
        ],
      ],
    );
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
