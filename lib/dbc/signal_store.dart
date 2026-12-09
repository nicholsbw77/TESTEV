import '../can/can_frame.dart';
import 'dbc_database.dart';

/// Latest decoded value of one signal, updated in place as frames arrive.
class LiveSignal {
  final String messageName;
  final int messageId;
  final String signalName;
  final String unit;

  double value;
  int raw;
  String? label;
  DateTime updated;

  LiveSignal({
    required this.messageName,
    required this.messageId,
    required this.signalName,
    required this.unit,
    required this.value,
    required this.raw,
    required this.label,
    required this.updated,
  });
}

/// Generic, DBC-driven store of the most recent value of every signal seen.
///
/// Runs alongside the hand-rolled [PackState] decoders: every CAN frame is
/// also decoded through the [DbcDatabase], so the whole bus becomes browsable
/// without touching the existing battery dashboard.
class SignalStore {
  final DbcDatabase db;
  final Map<String, LiveSignal> _signals = {};

  int framesDecoded = 0;
  int framesUnknown = 0;

  SignalStore(this.db);

  /// Decode [frame] and update the latest value of each signal it carries.
  void feed(CanFrame frame) {
    final decoded = db.decode(frame.id, frame.data);
    if (decoded == null) {
      framesUnknown++;
      return;
    }
    framesDecoded++;
    final now = DateTime.now();
    decoded.signals.forEach((name, s) {
      final key = '${decoded.message.id}:$name';
      final existing = _signals[key];
      if (existing == null) {
        _signals[key] = LiveSignal(
          messageName: decoded.message.name,
          messageId: decoded.message.id,
          signalName: name,
          unit: s.signal.unit,
          value: s.value,
          raw: s.raw,
          label: s.label,
          updated: now,
        );
      } else {
        existing.value = s.value;
        existing.raw = s.raw;
        existing.label = s.label;
        existing.updated = now;
      }
    });
  }

  List<LiveSignal> all() => _signals.values.toList();

  /// First live signal with the given [name] (across all messages), or null.
  LiveSignal? byName(String name) {
    for (final s in _signals.values) {
      if (s.signalName == name) return s;
    }
    return null;
  }

  int get signalCount => _signals.length;

  int get messageCount =>
      _signals.values.map((e) => e.messageId).toSet().length;

  void clear() {
    _signals.clear();
    framesDecoded = 0;
    framesUnknown = 0;
  }
}
