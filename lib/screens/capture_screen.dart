import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../main.dart';
import '../can/isotp_uds.dart';

/// Capture mode: record raw CAN traffic (read-only), then reassemble ISO-TP and
/// decode the UDS exchange to discover a diagnostic command — e.g. the real
/// air-suspension raise/lower request/response ids and routine. Perform the
/// raise/lower in Tesla Toolbox while recording, marking when you press.
class CaptureScreen extends StatefulWidget {
  const CaptureScreen({super.key});

  @override
  State<CaptureScreen> createState() => _CaptureScreenState();
}

class _CaptureScreenState extends State<CaptureScreen> {
  UdsAnalysis? _analysis;

  @override
  Widget build(BuildContext context) {
    final model = context.watch<AppModel>();
    final rec = model.recorder;

    return Scaffold(
      appBar: AppBar(
        leading: const BackButton(color: Color(0xFF90CAF9)),
        title: const Text(
          'CAPTURE · UDS DISCOVERY',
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
          _infoBanner(model),
          const SizedBox(height: 8),
          _controls(model, rec),
          if (rec.hasData && !rec.recording) ...[
            const SizedBox(height: 8),
            _afterCapture(context, model),
          ],
          if (_analysis != null) ...[
            const SizedBox(height: 12),
            _results(_analysis!, rec),
          ],
        ],
      ),
    );
  }

  Widget _infoBanner(AppModel model) {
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
          Text('BUS: ${model.bus.code} · ${model.bus.label}',
              style: const TextStyle(
                  color: Color(0xFF00E676),
                  fontSize: 11,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 1)),
          const SizedBox(height: 4),
          const Text(
            'Records raw frames read-only (never transmits). Start, then do the '
            'raise/lower in Tesla Toolbox and mark when you press. Stop, then '
            'Analyze to find the diagnostic request/response ids and routine.',
            style: TextStyle(color: Color(0xFF78909C), fontSize: 11),
          ),
          if (!model.isConnected)
            const Padding(
              padding: EdgeInsets.only(top: 6),
              child: Text('Not connected — connect on the CH bus first.',
                  style: TextStyle(color: Color(0xFFFFEB3B), fontSize: 11)),
            ),
        ],
      ),
    );
  }

  Widget _controls(AppModel model, rec) {
    final recording = rec.recording;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          children: [
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                onPressed: () {
                  if (recording) {
                    model.stopCapture();
                  } else {
                    setState(() => _analysis = null);
                    model.startCapture();
                  }
                },
                icon: Icon(recording ? Icons.stop : Icons.fiber_manual_record),
                style: ElevatedButton.styleFrom(
                  backgroundColor: recording
                      ? const Color(0xFFFF1744)
                      : const Color(0xFF00E676),
                  foregroundColor: const Color(0xFF0D1B2A),
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
                label: Text(recording ? 'STOP' : 'START RECORDING',
                    style: const TextStyle(fontWeight: FontWeight.w900)),
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed:
                        recording ? () => model.markCapture('RAISE') : null,
                    child: const Text('Mark ↑ RAISE'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton(
                    onPressed:
                        recording ? () => model.markCapture('LOWER') : null,
                    child: const Text('Mark ↓ LOWER'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: [
                _stat('FRAMES', '${rec.frameCount}'),
                _stat('SECONDS', rec.durationSec.toStringAsFixed(1)),
                _stat('MARKERS', '${rec.markers.length}'),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _afterCapture(BuildContext context, AppModel model) {
    final rec = model.recorder;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          children: [
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                onPressed: () {
                  final a = analyzeCapture(rec.frames);
                  setState(() => _analysis = a);
                },
                icon: const Icon(Icons.search),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF90CAF9),
                  foregroundColor: const Color(0xFF0D1B2A),
                ),
                label: const Text('ANALYZE FOR UDS',
                    style: TextStyle(fontWeight: FontWeight.w900)),
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => _exportCsv(context, model),
                    icon: const Icon(Icons.save_alt, size: 18),
                    label: const Text('Export CSV'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _analysis == null
                        ? null
                        : () => _copySummary(context),
                    icon: const Icon(Icons.copy, size: 18),
                    label: const Text('Copy summary'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            TextButton(
              onPressed: () {
                model.clearCapture();
                setState(() => _analysis = null);
              },
              child: const Text('Clear capture',
                  style: TextStyle(color: Color(0xFF78909C))),
            ),
          ],
        ),
      ),
    );
  }

  Widget _results(UdsAnalysis a, rec) {
    if (a.isEmpty || a.channels.isEmpty) {
      return Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: const Color(0xFF16213E),
          borderRadius: BorderRadius.circular(8),
        ),
        child: const Text(
          'No UDS/ISO-TP diagnostic traffic found in this capture. Make sure '
          'the MeatPi is on the CH bus and you performed a raise/lower in '
          'Toolbox while recording.',
          style: TextStyle(color: Color(0xFFFFEB3B), fontSize: 12),
        ),
      );
    }
    final top = a.channels.take(6).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('DIAGNOSTIC CHANNELS',
            style: TextStyle(
                color: Color(0xFF90CAF9),
                fontSize: 12,
                fontWeight: FontWeight.bold,
                letterSpacing: 2)),
        const SizedBox(height: 6),
        for (var i = 0; i < top.length; i++) _channelCard(top[i], i == 0),
        if (rec.markers.isNotEmpty) ...[
          const SizedBox(height: 10),
          _markerCorrelation(a, rec),
        ],
      ],
    );
  }

  Widget _channelCard(DiagChannel c, bool highlight) {
    final rx = c.responseId == null
        ? '(no response seen)'
        : '0x${c.responseId!.toRadixString(16).toUpperCase()}';
    final services = c.servicesSeen
        .map((s) => kUdsServices[s] ?? '0x${s.toRadixString(16).toUpperCase()}')
        .join(', ');
    final routines = c.routinesSeen
        .map((r) => '0x${r.toRadixString(16).toUpperCase().padLeft(3, '0')}')
        .join(', ');
    final dids = c.didsSeen
        .map((d) => '0x${d.toRadixString(16).toUpperCase().padLeft(3, '0')}')
        .join(', ');
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: const Color(0xFF16213E),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: highlight ? const Color(0xFF00E676) : const Color(0xFF1E3A5F),
          width: highlight ? 2 : 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                'TX 0x${c.requestId.toRadixString(16).toUpperCase()}  →  RX $rx',
                style: const TextStyle(
                    color: Color(0xFFE0E0E0),
                    fontSize: 14,
                    fontWeight: FontWeight.w900,
                    fontFamily: 'RobotoMono'),
              ),
              const Spacer(),
              if (c.confirmed)
                const Icon(Icons.check_circle,
                    color: Color(0xFF00E676), size: 16),
            ],
          ),
          const SizedBox(height: 4),
          Text('services: $services',
              style: const TextStyle(color: Color(0xFF90CAF9), fontSize: 11)),
          if (routines.isNotEmpty)
            Text('routines: $routines',
                style: const TextStyle(
                    color: Color(0xFF00E676),
                    fontSize: 12,
                    fontWeight: FontWeight.bold)),
          if (dids.isNotEmpty)
            Text('DIDs: $dids',
                style: const TextStyle(
                    color: Color(0xFF00E676),
                    fontSize: 12,
                    fontWeight: FontWeight.bold)),
          Text('${c.requests.length} req / ${c.responses.length} resp',
              style: const TextStyle(color: Color(0xFF546E7A), fontSize: 10)),
        ],
      ),
    );
  }

  Widget _markerCorrelation(UdsAnalysis a, rec) {
    final lines = <Widget>[];
    for (final m in rec.markers) {
      lines.add(Text('• ${m.label} @ ${(m.tMicros / 1e6).toStringAsFixed(2)}s',
          style: const TextStyle(
              color: Color(0xFFFFEB3B),
              fontSize: 11,
              fontWeight: FontWeight.bold)));
      // commands (routine/io write) within ±1.5s of the marker
      final near = a.messages.where((u) =>
          !u.isResponse &&
          (u.routineId != null || u.dataId != null || u.baseSid == 0x2E) &&
          (u.tMicros - m.tMicros).abs() <= 1500000);
      for (final u in near) {
        lines.add(Padding(
          padding: const EdgeInsets.only(left: 12),
          child: Text(
              'TX 0x${u.canId.toRadixString(16).toUpperCase()}  ${u.describe()}',
              style: const TextStyle(
                  color: Color(0xFFE0E0E0),
                  fontSize: 11,
                  fontFamily: 'RobotoMono')),
        ));
      }
    }
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: const Color(0xFF16213E),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('COMMANDS NEAR YOUR MARKERS',
              style: TextStyle(
                  color: Color(0xFF90CAF9),
                  fontSize: 11,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 1)),
          const SizedBox(height: 6),
          ...lines,
        ],
      ),
    );
  }

  Widget _stat(String label, String value) {
    return Column(
      children: [
        Text(value,
            style: const TextStyle(
                color: Color(0xFF00E676),
                fontSize: 20,
                fontWeight: FontWeight.w900,
                fontFamily: 'RobotoMono')),
        Text(label,
            style: const TextStyle(
                color: Color(0xFF78909C), fontSize: 9, letterSpacing: 1)),
      ],
    );
  }

  String _summaryText(UdsAnalysis a) {
    final b = StringBuffer('TESTEV UDS capture analysis\n');
    b.writeln('${a.channels.length} diagnostic channel(s), '
        '${a.messages.length} UDS messages\n');
    for (final c in a.channels.take(8)) {
      final rx = c.responseId == null
          ? '(none)'
          : '0x${c.responseId!.toRadixString(16).toUpperCase()}';
      b.writeln('TX 0x${c.requestId.toRadixString(16).toUpperCase()} -> RX $rx'
          '${c.confirmed ? ' [confirmed]' : ''}');
      b.writeln('  services: ${c.servicesSeen.map((s) => kUdsServices[s] ?? '0x${s.toRadixString(16).toUpperCase()}').join(', ')}');
      if (c.routinesSeen.isNotEmpty) {
        b.writeln('  routines: ${c.routinesSeen.map((r) => '0x${r.toRadixString(16).toUpperCase().padLeft(3, '0')}').join(', ')}');
      }
      if (c.didsSeen.isNotEmpty) {
        b.writeln('  DIDs: ${c.didsSeen.map((d) => '0x${d.toRadixString(16).toUpperCase().padLeft(3, '0')}').join(', ')}');
      }
    }
    return b.toString();
  }

  void _copySummary(BuildContext context) {
    if (_analysis == null) return;
    Clipboard.setData(ClipboardData(text: _summaryText(_analysis!)));
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Analysis summary copied')),
    );
  }

  Future<void> _exportCsv(BuildContext context, AppModel model) async {
    try {
      final dir = await getApplicationDocumentsDirectory();
      final ts = DateTime.now().millisecondsSinceEpoch;
      final name = 'testev_capture_$ts.csv';
      final path = '${dir.path}/$name';
      await File(path).writeAsString(model.recorder.toCsv());
      if (!context.mounted) return;
      // The file is written at this point. Confirm the save and where to find
      // it, so a flaky iOS share sheet can never hide the capture again.
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('Saved $name  •  Files ▸ On My iPhone ▸ Testev'),
        duration: const Duration(seconds: 6),
      ));
      // Sharing is best-effort — a share-sheet failure must not look like the
      // export failing, because the CSV is already saved above.
      try {
        await Share.shareXFiles([XFile(path)], text: 'TESTEV CAN capture');
      } catch (_) {}
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Export failed to save: $e')));
    }
  }
}
