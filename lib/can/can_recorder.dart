import 'can_frame.dart';

/// A single captured CAN frame with a capture-relative timestamp.
class RecordedFrame {
  final int id;
  final List<int> data;
  final int tMicros; // microseconds since capture start
  const RecordedFrame(this.id, this.data, this.tMicros);
}

/// A user-placed marker (e.g. "pressed raise") with a capture-relative time,
/// used to correlate a physical action with the diagnostic traffic around it.
class CaptureMarker {
  final String label;
  final int tMicros;
  const CaptureMarker(this.label, this.tMicros);
}

/// Records raw CAN frames (with capture-relative timestamps) plus user markers
/// so a session can be analysed or exported after the fact.
///
/// Strictly read-only — it never transmits. Memory is bounded to [maxFrames]
/// as a ring buffer; when full, the oldest ~10% is dropped.
class CanRecorder {
  CanRecorder({this.maxFrames = 200000});

  final int maxFrames;
  final List<RecordedFrame> _frames = [];
  final List<CaptureMarker> _markers = [];
  bool recording = false;
  Stopwatch? _sw;

  List<RecordedFrame> get frames => _frames;
  List<CaptureMarker> get markers => _markers;
  int get frameCount => _frames.length;
  bool get hasData => _frames.isNotEmpty;

  /// Capture duration so far, in seconds.
  double get durationSec =>
      (_sw?.elapsedMicroseconds ?? (_frames.isEmpty ? 0 : _frames.last.tMicros)) /
      1e6;

  void start() {
    _frames.clear();
    _markers.clear();
    _sw = Stopwatch()..start();
    recording = true;
  }

  void stop() {
    recording = false;
    _sw?.stop();
  }

  void clear() {
    _frames.clear();
    _markers.clear();
    _sw = null;
    recording = false;
  }

  void add(CanFrame frame) {
    if (!recording) return;
    final t = _sw?.elapsedMicroseconds ?? 0;
    if (_frames.length >= maxFrames) {
      _frames.removeRange(0, (maxFrames * 0.1).ceil());
    }
    _frames.add(RecordedFrame(frame.id, List<int>.from(frame.data), t));
  }

  CaptureMarker mark(String label) {
    final t = _sw?.elapsedMicroseconds ?? 0;
    final m = CaptureMarker(label, t);
    _markers.add(m);
    return m;
  }

  /// Raw CSV: `t_us,id,len,data` with id and data as hex.
  String toCsv() {
    final b = StringBuffer('t_us,id,len,data\n');
    for (final f in _frames) {
      final id = f.id.toRadixString(16).toUpperCase();
      final data = f.data
          .map((x) => x.toRadixString(16).toUpperCase().padLeft(2, '0'))
          .join(' ');
      b.writeln('${f.tMicros},$id,${f.data.length},$data');
    }
    return b.toString();
  }
}
