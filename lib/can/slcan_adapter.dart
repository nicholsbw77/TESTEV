import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'can_frame.dart';
import 'adapter_base.dart';

/// SLCAN over WiFi TCP — for MeatPi WiCAN in **native SLCAN mode**
/// (NOT the ELM327 emulator).
///
/// Connects to [host]:[port] (default 192.168.80.1:3333 — MeatPi AP default),
/// sends the SLCAN open sequence, then continuously parses `t...\r` frames
/// into a **broadcast** [frameStream].
///
/// ## Listen-only vs active
///
/// The channel opens **listen-only** (`L`) by default. In listen-only the
/// controller never ACKs or emits error flags — it is truly read-only, which
/// is what the dashboard monitor and capture want, and avoids disturbing a
/// live UDS exchange (e.g. a suspension raise/lower on the CH bus).
///
/// Transmitting (UDS / suspension control / BMS clear) requires **active**
/// mode (`O`). That is a deliberate, user-armed action: call
/// [setListenOnly]`(false)` to reopen the channel in normal mode, which is
/// what enables [sendFrame]. [sendFrame] throws while listen-only, so nothing
/// can transmit by accident.
///
/// Because [frameStream] is a broadcast controller, the dashboard monitor
/// (via [startReceiving]) and a UDS/ISO-TP consumer (via [frameStream]
/// directly) can share the same frames without competing for the socket.
class SlcanAdapter extends CanAdapter {
  final String host;
  final int port;

  /// Mode the channel is opened in on [connect]. Default true (safe/read-only).
  final bool listenOnlyAtOpen;

  Socket? _socket;
  StreamSubscription<List<int>>? _socketSub;
  String _buffer = '';
  bool _listenOnly = true;
  final StreamController<CanFrame> _frameController =
      StreamController<CanFrame>.broadcast();

  SlcanAdapter({
    this.host = '192.168.80.1',
    this.port = 3333,
    bool listenOnly = true,
  })  : listenOnlyAtOpen = listenOnly,
        super(AdapterType.slcanWifi);

  /// True while the channel is read-only (cannot transmit).
  bool get listenOnly => _listenOnly;

  /// Broadcast stream of every parsed inbound CAN frame. Safe to listen from
  /// multiple places (dashboard monitor + ISO-TP transport) at once.
  Stream<CanFrame> get frameStream => _frameController.stream;

  @override
  Future<void> connect() async {
    _socket = await Socket.connect(host, port,
        timeout: const Duration(seconds: 5));
    connected = true;

    // Pump incoming bytes into parsed frames immediately, so a UDS consumer
    // can read replies without having to call startReceiving() first.
    _socketSub = _socket!.listen(
      _onSocketData,
      onError: (_) => connected = false,
      onDone: () => connected = false,
    );

    // SLCAN open sequence.
    _socket!.add(utf8.encode('\r'));
    await Future.delayed(const Duration(milliseconds: 100));
    _socket!.add(utf8.encode('C\r')); // close first
    await Future.delayed(const Duration(milliseconds: 100));
    _socket!.add(utf8.encode('S6\r')); // 500k bitrate
    await Future.delayed(const Duration(milliseconds: 100));
    await _openChannel(listenOnlyAtOpen);
  }

  Future<void> _openChannel(bool lo) async {
    // 'L' = listen-only (no ACK/TX), 'O' = normal (ACKs + can transmit).
    _socket!.add(utf8.encode(lo ? 'L\r' : 'O\r'));
    _listenOnly = lo;
    await Future.delayed(const Duration(milliseconds: 100));
  }

  /// Switch between listen-only and active (transmit) mode. Reopens the SLCAN
  /// channel (`C` then `L`/`O`). Safe to call mid-session. Arming active mode
  /// (`setListenOnly(false)`) is what allows [sendFrame] to transmit.
  Future<void> setListenOnly(bool lo) async {
    if (_socket == null) {
      throw StateError('SlcanAdapter is not connected');
    }
    if (lo == _listenOnly) return;
    _socket!.add(utf8.encode('C\r'));
    await Future.delayed(const Duration(milliseconds: 80));
    await _openChannel(lo);
  }

  @override
  Future<void> disconnect() async {
    connected = false;
    await _socketSub?.cancel();
    _socketSub = null;
    if (_socket != null) {
      try {
        _socket!.add(utf8.encode('C\r'));
        await _socket!.flush();
        await _socket!.close();
      } catch (_) {}
    }
    _socket = null;
  }

  @override
  Future<void> startReceiving(void Function(CanFrame frame) onFrame) async {
    _frameController.stream.listen((frame) {
      countFrame();
      onFrame(frame);
    });
  }

  /// Send a standard 11-bit CAN frame via the SLCAN protocol:
  ///     t{id:03X}{dlc:X}{hex}\r
  ///
  /// Throws while the channel is listen-only — arm active mode with
  /// [setListenOnly]`(false)` first.
  void sendFrame(int canId, List<int> data) {
    if (_socket == null) {
      throw StateError('SlcanAdapter is not connected');
    }
    if (_listenOnly) {
      throw StateError(
          'SLCAN is in listen-only mode; arm active mode before transmitting');
    }
    if (canId < 0 || canId > 0x7FF) {
      throw ArgumentError(
          '11-bit CAN IDs only (got 0x${canId.toRadixString(16)})');
    }
    if (data.length > 8) {
      throw ArgumentError('CAN payload > 8 bytes');
    }
    final idHex = canId.toRadixString(16).toUpperCase().padLeft(3, '0');
    final dlc = data.length.toRadixString(16).toUpperCase();
    final buf = StringBuffer('t')..write(idHex)..write(dlc);
    for (final b in data) {
      buf.write(b.toRadixString(16).toUpperCase().padLeft(2, '0'));
    }
    buf.write('\r');
    _socket!.add(utf8.encode(buf.toString()));
  }

  void _onSocketData(List<int> data) {
    _buffer += utf8.decode(data, allowMalformed: true);
    while (_buffer.contains('\r')) {
      final idx = _buffer.indexOf('\r');
      final line = _buffer.substring(0, idx).trim();
      _buffer = _buffer.substring(idx + 1);
      if (line.isEmpty) continue;
      final frame = _parseLine(line);
      if (frame != null) {
        _frameController.add(frame);
      }
    }
    // Guard against unbounded growth on partial frames.
    if (_buffer.length > 4096) {
      _buffer = _buffer.substring(_buffer.length - 1024);
    }
  }

  CanFrame? _parseLine(String line) {
    // SLCAN format: t1028DEADBEEF (standard) or T12345678... (extended).
    if (line.isEmpty) return null;
    try {
      if (line[0] == 't') {
        final canId = int.parse(line.substring(1, 4), radix: 16);
        final dlc = int.parse(line[4]);
        final hexData = line.substring(5, 5 + dlc * 2);
        final data = <int>[];
        for (int i = 0; i < hexData.length; i += 2) {
          data.add(int.parse(hexData.substring(i, i + 2), radix: 16));
        }
        return CanFrame(id: canId, data: data);
      } else if (line[0] == 'T') {
        final canId = int.parse(line.substring(1, 9), radix: 16);
        final dlc = int.parse(line[9]);
        final hexData = line.substring(10, 10 + dlc * 2);
        final data = <int>[];
        for (int i = 0; i < hexData.length; i += 2) {
          data.add(int.parse(hexData.substring(i, i + 2), radix: 16));
        }
        return CanFrame(id: canId, data: data);
      }
    } catch (_) {}
    return null;
  }
}
