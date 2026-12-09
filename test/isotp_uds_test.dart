import 'package:flutter_test/flutter_test.dart';
import 'package:testev/can/can_frame.dart';
import 'package:testev/can/can_recorder.dart';
import 'package:testev/can/isotp_uds.dart';

RecordedFrame f(int id, List<int> data, int tMicros) =>
    RecordedFrame(id, data, tMicros);

void main() {
  group('ISO-TP reassembly', () {
    test('single frame yields its payload', () {
      final msgs = reassembleIsoTp([
        f(0x641, [0x02, 0x10, 0x03, 0, 0, 0, 0, 0], 0),
      ]);
      expect(msgs.length, 1);
      expect(msgs.first.canId, 0x641);
      expect(msgs.first.payload, [0x10, 0x03]);
    });

    test('SF with invalid length (0 or >7) is ignored', () {
      final msgs = reassembleIsoTp([
        f(0x200, [0x00, 0x11], 0), // len 0
        f(0x201, [0x08, 1, 2, 3, 4, 5, 6, 7], 1), // len 8 (classic CAN invalid)
      ]);
      expect(msgs, isEmpty);
    });

    test('multi-frame FF + CF reassembles to total length', () {
      final msgs = reassembleIsoTp([
        f(0x651, [0x10, 0x14, 0x62, 0xF1, 0x90, 0x01, 0x02, 0x03], 0), // FF, total 20
        f(0x651, [0x21, 0x04, 0x05, 0x06, 0x07, 0x08, 0x09, 0x0A], 1), // CF1
        f(0x651, [0x22, 0x0B, 0x0C, 0x0D, 0x0E, 0x0F, 0x10, 0x11], 2), // CF2
      ]);
      expect(msgs.length, 1);
      expect(msgs.first.payload.length, 20);
      expect(msgs.first.payload.sublist(0, 3), [0x62, 0xF1, 0x90]);
      expect(msgs.first.frameCount, 3);
    });

    test('flow-control frames produce no message', () {
      final msgs = reassembleIsoTp([
        f(0x651, [0x30, 0x00, 0x00, 0, 0, 0, 0, 0], 0),
      ]);
      expect(msgs, isEmpty);
    });
  });

  group('UDS classification', () {
    test('session control request and response', () {
      final req = classifyUds(const IsoTpMessage(0x641, [0x10, 0x03], 0, 1))!;
      expect(req.isResponse, false);
      expect(req.baseSid, 0x10);
      expect(req.serviceName, 'DiagSessionControl');
      expect(req.subFunction, 0x03);

      final resp = classifyUds(const IsoTpMessage(0x651, [0x50, 0x03], 0, 1))!;
      expect(resp.isResponse, true);
      expect(resp.baseSid, 0x10);
    });

    test('routine control extracts routine id', () {
      final m = classifyUds(
          const IsoTpMessage(0x641, [0x31, 0x01, 0x12, 0x34, 0x02], 0, 1))!;
      expect(m.baseSid, 0x31);
      expect(m.subFunction, 0x01);
      expect(m.routineId, 0x1234);
    });

    test('io control extracts DID', () {
      final m = classifyUds(
          const IsoTpMessage(0x641, [0x2F, 0xF0, 0x0D, 0x03, 0x01], 0, 1))!;
      expect(m.baseSid, 0x2F);
      expect(m.dataId, 0xF00D);
    });

    test('negative response decodes rejected service + NRC', () {
      final m = classifyUds(const IsoTpMessage(0x651, [0x7F, 0x31, 0x22], 0, 1))!;
      expect(m.isNegative, true);
      expect(m.requestedSid, 0x31);
      expect(m.nrc, 0x22);
    });

    test('non-UDS service id is rejected', () {
      expect(classifyUds(const IsoTpMessage(0x102, [0x55, 0x66], 0, 1)), isNull);
    });
  });

  group('analyzeCapture end-to-end (lower_toggle exchange)', () {
    test('recovers TX/RX ids and the routine from a Toolbox-style raise', () {
      final frames = <RecordedFrame>[
        // broadcast noise that is not diagnostic traffic
        f(0x132, [0x80, 1, 2, 3, 4, 5, 6, 7], 500000),
        f(0x3B6, [0xA0, 9, 9, 9, 9, 9, 9, 9], 700000),
        // diagnostic session on 0x641 -> 0x651
        f(0x641, [0x02, 0x10, 0x03, 0, 0, 0, 0, 0], 1000000),
        f(0x651, [0x06, 0x50, 0x03, 0x00, 0x32, 0x01, 0xF4, 0], 1050000),
        f(0x641, [0x02, 0x3E, 0x00, 0, 0, 0, 0, 0], 1200000),
        f(0x651, [0x02, 0x7E, 0x00, 0, 0, 0, 0, 0], 1250000),
        f(0x641, [0x05, 0x31, 0x01, 0x12, 0x34, 0x02, 0, 0], 1500000),
        f(0x651, [0x04, 0x71, 0x01, 0x12, 0x34, 0, 0, 0], 1600000),
      ];
      final a = analyzeCapture(frames);
      expect(a.channels, isNotEmpty);
      final ch = a.channels.first;
      expect(ch.requestId, 0x641);
      expect(ch.responseId, 0x651);
      expect(ch.confirmed, true);
      expect(ch.routinesSeen.contains(0x1234), true);
      expect(ch.servicesSeen.containsAll({0x10, 0x31}), true);
    });
  });

  group('CanRecorder', () {
    test('records only while recording and timestamps frames', () {
      final r = CanRecorder();
      r.add(CanFrame(id: 0x100, data: [1])); // ignored, not recording
      r.start();
      r.add(CanFrame(id: 0x101, data: [2]));
      r.mark('RAISE');
      r.add(CanFrame(id: 0x102, data: [3]));
      r.stop();
      r.add(CanFrame(id: 0x103, data: [4])); // ignored, stopped
      expect(r.frameCount, 2);
      expect(r.markers.length, 1);
      expect(r.frames.first.id, 0x101);
      expect(r.toCsv(), contains('t_us,id,len,data'));
    });
  });
}
