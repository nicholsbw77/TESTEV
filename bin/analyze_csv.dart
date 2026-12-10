// Dev tool: run the app's own analyzeCapture() over an exported capture CSV.
//   dart run bin/analyze_csv.dart <capture.csv> [more.csv ...]
import 'dart:io';
import 'package:testev/can/can_recorder.dart';
import 'package:testev/can/isotp_uds.dart';

List<RecordedFrame> loadCsv(String path) {
  final out = <RecordedFrame>[];
  final lines = File(path).readAsLinesSync();
  for (final line in lines) {
    if (line.isEmpty || line.startsWith('t_us')) continue;
    final parts = line.split(',');
    if (parts.length < 4) continue;
    final t = int.tryParse(parts[0]) ?? 0;
    final id = int.parse(parts[1], radix: 16);
    final data = parts[3].trim().isEmpty
        ? <int>[]
        : parts[3].trim().split(' ').map((h) => int.parse(h, radix: 16)).toList();
    out.add(RecordedFrame(id, data, t));
  }
  return out;
}

String hx(int v) => '0x${v.toRadixString(16).toUpperCase()}';
String bytes(List<int> b) =>
    b.map((x) => x.toRadixString(16).toUpperCase().padLeft(2, '0')).join(' ');

void main(List<String> args) {
  for (final path in args) {
    final frames = loadCsv(path);
    final a = analyzeCapture(frames);
    print('\n═══ ${path.split('/').last} ═══');
    print('frames=${frames.length}  UDS messages=${a.messages.length}  '
        'channels=${a.channels.length}');

    // Security-access handshakes (seed/key) anywhere in the capture.
    final sec = a.messages.where((m) => m.baseSid == 0x27).toList();
    if (sec.isNotEmpty) {
      print('\n  SecurityAccess (handshake) messages:');
      for (final m in sec.take(12)) {
        print('    t=${(m.tMicros / 1e6).toStringAsFixed(2)}s  ${hx(m.canId)}  '
            '${m.isResponse ? "resp" : "REQ "} sub=${m.subFunction} '
            '[${bytes(m.payload)}]');
      }
    }

    print('\n  Top diagnostic channels (richest first):');
    for (final c in a.channels.take(6)) {
      if (c.servicesSeen.length == 1 &&
          c.servicesSeen.contains(0x3E) &&
          !c.confirmed) {
        continue; // skip bare TesterPresent noise
      }
      final svc = c.servicesSeen
          .map((s) => kUdsServices[s] ?? hx(s))
          .join(', ');
      final rid = c.responseId == null ? '(none)' : hx(c.responseId!);
      print('   • TX ${hx(c.requestId)} -> RX $rid'
          '${c.confirmed ? " [confirmed]" : ""}  score=${c.score}');
      print('       services: $svc');
      if (c.routinesSeen.isNotEmpty) {
        print('       routines: ${c.routinesSeen.map((r) => hx(r)).join(', ')}');
      }
      if (c.didsSeen.isNotEmpty) {
        print('       DIDs: ${c.didsSeen.map((d) => hx(d)).join(', ')}');
      }
      print('       ${c.requests.length} req / ${c.responses.length} resp');
      // Show the actual command exchange for the richest channel.
      final sample = <UdsMessage>[...c.requests, ...c.responses]
        ..sort((x, y) => x.tMicros.compareTo(y.tMicros));
      for (final m in sample.take(8)) {
        print('         ${(m.tMicros / 1e6).toStringAsFixed(2)}s '
            '${hx(m.canId)} ${m.describe()}  [${bytes(m.payload)}]');
      }
    }
  }
}
