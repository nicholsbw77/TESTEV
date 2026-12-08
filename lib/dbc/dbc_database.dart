/// Minimal, focused DBC (CAN database) parser and decoder.
///
/// Handles the dialect used by the tes•LAX DBCs (standard Vector DBC):
///   - `BO_` messages (decimal arbitration id)
///   - `SG_` signals: Intel (`@1`) / Motorola (`@0`) bit order, signed/unsigned,
///     factor/offset, unit
///   - simple multiplexing (`M` multiplexor + `m<N>` multiplexed signals)
///   - `VAL_` enumerations (raw value -> label)
///
/// DBC signal definitions (c) tes•LAX contributors, CC-BY-SA 4.0
/// (https://github.com/tesLAXApp/tesLAX-DBCs). This Dart code is an original,
/// independent implementation and is not a derivative of those data files.
library;

/// One signal within a [DbcMessage].
class DbcSignal {
  final String name;
  final int startBit;
  final int length;

  /// `@1` in the DBC (Intel). Motorola (`@0`) is big-endian.
  final bool littleEndian;

  /// `-` in the DBC (two's-complement signed).
  final bool isSigned;

  final double factor;
  final double offset;
  final double min;
  final double max;
  final String unit;
  final String receivers;

  /// `M` — this signal selects which multiplexed signals are present.
  final bool isMultiplexor;

  /// `m<N>` — this signal is only present when the multiplexor equals N.
  /// `null` for ordinary (always-present) signals.
  final int? multiplexerValue;

  /// Raw value -> label, from a `VAL_` line (null if none).
  Map<int, String>? valueTable;

  DbcSignal({
    required this.name,
    required this.startBit,
    required this.length,
    required this.littleEndian,
    required this.isSigned,
    required this.factor,
    required this.offset,
    required this.min,
    required this.max,
    required this.unit,
    required this.receivers,
    this.isMultiplexor = false,
    this.multiplexerValue,
  });
}

/// One CAN message definition (`BO_`).
class DbcMessage {
  /// Normalized arbitration id (29-bit value masked; extended flag separate).
  final int id;
  final bool isExtended;
  final String name;
  final int dlc;
  final String transmitter;
  final List<DbcSignal> signals = [];

  DbcMessage({
    required this.id,
    required this.isExtended,
    required this.name,
    required this.dlc,
    required this.transmitter,
  });

  /// The multiplexor signal, if this message has one.
  DbcSignal? get multiplexor {
    for (final s in signals) {
      if (s.isMultiplexor) return s;
    }
    return null;
  }
}

/// A single decoded signal value.
class DecodedSignal {
  final DbcSignal signal;

  /// Raw integer after bit extraction and sign handling (before scaling).
  final int raw;

  /// Physical value: `raw * factor + offset`.
  final double value;

  /// Enum label from the signal's value table, if the raw value maps to one.
  final String? label;

  const DecodedSignal(this.signal, this.raw, this.value, this.label);

  String get name => signal.name;
  String get unit => signal.unit;
}

/// All signals decoded from one CAN frame.
class DecodedFrame {
  final DbcMessage message;
  final Map<String, DecodedSignal> signals;
  const DecodedFrame(this.message, this.signals);
}

/// A parsed CAN database with frame decoding.
class DbcDatabase {
  /// Messages keyed by normalized arbitration id.
  final Map<int, DbcMessage> messages;

  DbcDatabase(this.messages);

  /// Merge messages from [other] into this database. By default only adds ids
  /// not already present (this database wins on conflicts); set [overwrite] to
  /// let [other] replace them.
  void addFrom(DbcDatabase other, {bool overwrite = false}) {
    other.messages.forEach((id, msg) {
      if (overwrite || !messages.containsKey(id)) {
        messages[id] = msg;
      }
    });
  }

  static final RegExp _boRe =
      RegExp(r'^BO_\s+(\d+)\s+(\w+)\s*:\s*(\d+)\s+(\S+)');
  static final RegExp _sgRe = RegExp(
      r'^\s*SG_\s+(\w+)\s*(M|m\d+)?\s*:\s*(\d+)\|(\d+)@([01])([+-])\s*'
      r'\(([^,]+),([^)]+)\)\s*\[([^|]*)\|([^\]]*)\]\s*"([^"]*)"\s*(.*)$');
  static final RegExp _valRe = RegExp(r'^VAL_\s+(\d+)\s+(\w+)\s+(.*?);\s*$');
  static final RegExp _valPairRe = RegExp(r'(-?\d+)\s+"([^"]*)"');

  /// Parse DBC text into a [DbcDatabase]. Unknown line types are ignored.
  static DbcDatabase parse(String text) {
    final messages = <int, DbcMessage>{};
    DbcMessage? current;

    for (final rawLine in text.split('\n')) {
      final line = rawLine.replaceAll('\r', '');

      final bo = _boRe.firstMatch(line);
      if (bo != null) {
        final rawId = int.parse(bo.group(1)!);
        final id = rawId & 0x1FFFFFFF;
        current = DbcMessage(
          id: id,
          isExtended: (rawId & 0x80000000) != 0,
          name: bo.group(2)!,
          dlc: int.parse(bo.group(3)!),
          transmitter: bo.group(4)!,
        );
        messages[id] = current;
        continue;
      }

      final sg = _sgRe.firstMatch(line);
      if (sg != null && current != null) {
        final mux = sg.group(2);
        current.signals.add(DbcSignal(
          name: sg.group(1)!,
          startBit: int.parse(sg.group(3)!),
          length: int.parse(sg.group(4)!),
          littleEndian: sg.group(5) == '1',
          isSigned: sg.group(6) == '-',
          factor: double.parse(sg.group(7)!.trim()),
          offset: double.parse(sg.group(8)!.trim()),
          min: double.tryParse(sg.group(9)!.trim()) ?? 0,
          max: double.tryParse(sg.group(10)!.trim()) ?? 0,
          unit: sg.group(11)!,
          receivers: sg.group(12)!.trim(),
          isMultiplexor: mux == 'M',
          multiplexerValue: (mux != null && mux.startsWith('m'))
              ? int.parse(mux.substring(1))
              : null,
        ));
        continue;
      }

      final val = _valRe.firstMatch(line);
      if (val != null) {
        final msgId = int.parse(val.group(1)!) & 0x1FFFFFFF;
        final sigName = val.group(2)!;
        final msg = messages[msgId];
        if (msg != null) {
          final table = <int, String>{};
          for (final m in _valPairRe.allMatches(val.group(3)!)) {
            table[int.parse(m.group(1)!)] = m.group(2)!;
          }
          for (final s in msg.signals) {
            if (s.name == sigName) {
              s.valueTable = table;
              break;
            }
          }
        }
      }
    }

    return DbcDatabase(messages);
  }

  /// Read one bit at absolute position [pos] (byte = pos>>3, bit = pos&7).
  /// Out-of-range positions read as 0 so short frames don't throw.
  static int _bit(List<int> d, int pos) {
    final byte = pos >> 3;
    if (byte < 0 || byte >= d.length) return 0;
    return (d[byte] >> (pos & 7)) & 1;
  }

  /// Extract a signal's raw integer value from [data], applying bit order
  /// and two's-complement sign.
  static int _extractRaw(DbcSignal s, List<int> data) {
    int raw = 0;
    if (s.littleEndian) {
      // Intel: little-endian bit array, LSB first.
      for (int i = 0; i < s.length; i++) {
        raw |= _bit(data, s.startBit + i) << i;
      }
    } else {
      // Motorola: start bit is the MSB; walk the sawtooth toward the LSB,
      // jumping to the next byte's bit 7 when a byte is exhausted.
      int pos = s.startBit;
      for (int i = 0; i < s.length; i++) {
        raw = (raw << 1) | _bit(data, pos);
        if ((pos & 7) == 0) {
          pos += 15;
        } else {
          pos -= 1;
        }
      }
    }
    if (s.isSigned && s.length < 64 && (raw & (1 << (s.length - 1))) != 0) {
      raw -= (1 << s.length);
    }
    return raw;
  }

  DecodedSignal _decodeSignal(DbcSignal s, List<int> data) {
    final raw = _extractRaw(s, data);
    final value = raw * s.factor + s.offset;
    return DecodedSignal(s, raw, value, s.valueTable?[raw]);
  }

  /// Decode a frame by arbitration id. Returns null for unknown ids.
  /// Multiplexed signals are included only when they match the frame's
  /// current multiplexor value.
  DecodedFrame? decode(int id, List<int> data) {
    final msg = messages[id & 0x1FFFFFFF];
    if (msg == null) return null;

    int? muxVal;
    final mux = msg.multiplexor;
    if (mux != null) {
      muxVal = _extractRaw(mux, data);
    }

    final out = <String, DecodedSignal>{};
    for (final s in msg.signals) {
      if (s.multiplexerValue != null && s.multiplexerValue != muxVal) continue;
      out[s.name] = _decodeSignal(s, data);
    }
    return DecodedFrame(msg, out);
  }
}
