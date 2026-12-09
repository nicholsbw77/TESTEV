import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:testev/dbc/dbc_database.dart';

/// Small hand-written DBC exercising every feature the parser must handle.
const sampleDbc = '''
BO_ 258 ID102BMS_hvBusStatus: 8 PT
 SG_ BMS_packVoltage : 0|16@1+ (0.01,0) [0|430] "V"  CHGSVI
 SG_ BMS_packCurrent : 16|16@1- (-0.1,0) [-3276.7|3276.7] "A"  CHGSVI
 SG_ BMS_ctrPowerOk : 50|1@1+ (1,0) [0|1] ""  GTW

BO_ 100 MotorolaTest: 2 ANY
 SG_ MotoByte : 7|8@0+ (1,0) [0|255] "" X
 SG_ MotoWord : 7|16@0+ (1,0) [0|65535] "" X

BO_ 200 MuxMsg: 8 ANY
 SG_ Mux M : 0|8@1+ (1,0) [0|255] "" X
 SG_ SigA m0 : 8|8@1+ (1,0) [0|255] "" X
 SG_ SigB m1 : 8|8@1+ (1,0) [0|255] "" X

VAL_ 258 BMS_ctrPowerOk 0 "OFF" 1 "OK" ;
''';

void main() {
  group('parse', () {
    final db = DbcDatabase.parse(sampleDbc);

    test('messages and signals', () {
      expect(db.messages.length, 3);
      expect(db.messages[258]!.name, 'ID102BMS_hvBusStatus');
      expect(db.messages[258]!.signals.length, 3);
      expect(db.messages[258]!.dlc, 8);
    });

    test('value table attached to signal', () {
      final sig =
          db.messages[258]!.signals.firstWhere((s) => s.name == 'BMS_ctrPowerOk');
      expect(sig.valueTable?[0], 'OFF');
      expect(sig.valueTable?[1], 'OK');
    });

    test('ignores header/other line types', () {
      // Only real BO_ lines should have produced messages.
      expect(db.messages.containsKey(0), false);
    });
  });

  group('Intel (little-endian) decode', () {
    final db = DbcDatabase.parse(sampleDbc);

    test('unsigned pack voltage', () {
      final d = db.decode(258, [0x10, 0x27, 0, 0, 0, 0, 0, 0])!;
      expect(d.signals['BMS_packVoltage']!.value, closeTo(100.0, 1e-6));
    });

    test('signed current, positive raw with negative factor', () {
      // bytes 2,3 LE = 100 -> *-0.1 = -10 A
      final d = db.decode(258, [0, 0, 0x64, 0x00, 0, 0, 0, 0])!;
      expect(d.signals['BMS_packCurrent']!.value, closeTo(-10.0, 1e-6));
    });

    test('signed current wraps negative', () {
      // bytes 2,3 LE = 0xFF9C = 65436 -> signed -100 -> *-0.1 = 10 A
      final d = db.decode(258, [0, 0, 0x9C, 0xFF, 0, 0, 0, 0])!;
      expect(d.signals['BMS_packCurrent']!.value, closeTo(10.0, 1e-6));
    });

    test('enum label resolves', () {
      // bit 50 -> byte 6, bit 2 -> set via data[6] = 0x04
      final d = db.decode(258, [0, 0, 0, 0, 0, 0, 0x04, 0])!;
      expect(d.signals['BMS_ctrPowerOk']!.raw, 1);
      expect(d.signals['BMS_ctrPowerOk']!.label, 'OK');
    });
  });

  group('Motorola (big-endian) decode', () {
    final db = DbcDatabase.parse(sampleDbc);

    test('single byte', () {
      final d = db.decode(100, [0xAB, 0x00])!;
      expect(d.signals['MotoByte']!.raw, 0xAB);
    });

    test('word spans byte boundary, MSB first', () {
      final d = db.decode(100, [0x12, 0x34])!;
      expect(d.signals['MotoWord']!.raw, 0x1234);
    });
  });

  group('multiplexing', () {
    final db = DbcDatabase.parse(sampleDbc);

    test('mux 0 includes only m0 signals', () {
      final d = db.decode(200, [0x00, 0x42, 0, 0, 0, 0, 0, 0])!;
      expect(d.signals.containsKey('SigA'), true);
      expect(d.signals.containsKey('SigB'), false);
      expect(d.signals['SigA']!.raw, 0x42);
    });

    test('mux 1 includes only m1 signals', () {
      final d = db.decode(200, [0x01, 0x42, 0, 0, 0, 0, 0, 0])!;
      expect(d.signals.containsKey('SigB'), true);
      expect(d.signals.containsKey('SigA'), false);
    });
  });

  group('real tes-LAX Model S pre-2021 PT DBC', () {
    final file = File('assets/dbc/tesLAX_ModelSX_pre2021_PT.dbc');

    test('asset is present', () {
      expect(file.existsSync(), true,
          reason: 'DBC must be copied to assets/dbc/');
    });

    test('parses many messages including BMS 0x102 and 0x6F2', () {
      final db = DbcDatabase.parse(file.readAsStringSync());
      expect(db.messages.length, greaterThan(250));
      expect(db.messages.containsKey(0x102), true); // 258
      expect(db.messages.containsKey(0x6F2), true); // 1778
      expect(db.messages[0x102]!.signals, isNotEmpty);
    });

    test('0x6F2 mux 0 exposes brick voltages 1-4', () {
      final db = DbcDatabase.parse(file.readAsStringSync());
      final d = db.decode(0x6F2, [0x00, 0x00, 0x20, 0x00, 0x00, 0x00, 0x00, 0x00]);
      expect(d, isNotNull);
      expect(d!.signals.containsKey('BMS_brick01_V_UI'), true);
    });
  });

  group('air suspension decode (real DBCs)', () {
    test('PT 0x22D exposes TAS pressures and level', () {
      final db = DbcDatabase.parse(
          File('assets/dbc/tesLAX_ModelSX_pre2021_PT.dbc').readAsStringSync());
      final d = db
          .decode(0x22D, [0x00, 0x64, 0x78, 0x00, 0x00, 0x02, 0x00, 0x00])!;
      expect(d.signals['TAS_pressureGallery']!.value, closeTo(10.0, 1e-6));
      expect(d.signals['TAS_pressureReservoir']!.value, closeTo(12.0, 1e-6));
      expect(d.signals['TAS_currentLevel']!.label, 'TAS_STANDARD');
    });

    test('CH 0x10B exposes per-corner ride heights in mm', () {
      final db = DbcDatabase.parse(
          File('assets/dbc/tesLAX_ModelSX_pre2021_CH.dbc').readAsStringSync());
      final d = db.decode(0x10B, [150, 140, 160, 145, 0])!;
      expect(d.signals['FL_Lvl']!.value, closeTo(50, 1e-9));
      expect(d.signals['FR_Lvl']!.value, closeTo(40, 1e-9));
      expect(d.signals['RL_Lvl']!.value, closeTo(60, 1e-9));
      expect(d.signals['RR_Lvl']!.value, closeTo(45, 1e-9));
    });
  });
}
