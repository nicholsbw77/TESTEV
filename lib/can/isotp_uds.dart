import 'can_recorder.dart';

/// ISO-TP (ISO 15765-2) reassembly + UDS (ISO 14229) classification over a
/// recorded CAN capture. Used to discover which diagnostic request/response
/// CAN ids and which UDS service/routine a car's ECU uses — e.g. to learn the
/// real air-suspension raise/lower command by watching a Toolbox session.
///
/// Normal (11/29-bit) addressing only; no flow-control is sent (read-only).

/// A reassembled ISO-TP message carried over one CAN id.
class IsoTpMessage {
  final int canId;
  final List<int> payload; // UDS bytes, service id first
  final int tMicros; // time of the first CAN frame
  final int frameCount; // CAN frames that made it up
  const IsoTpMessage(this.canId, this.payload, this.tMicros, this.frameCount);
}

/// Known UDS request service ids -> short names.
const Map<int, String> kUdsServices = {
  0x10: 'DiagSessionControl',
  0x11: 'ECUReset',
  0x14: 'ClearDTC',
  0x19: 'ReadDTC',
  0x22: 'ReadDataByID',
  0x23: 'ReadMemoryByAddress',
  0x27: 'SecurityAccess',
  0x28: 'CommunicationControl',
  0x2A: 'ReadDataPeriodic',
  0x2C: 'DynamicallyDefineDataID',
  0x2E: 'WriteDataByID',
  0x2F: 'IOControlByID',
  0x31: 'RoutineControl',
  0x34: 'RequestDownload',
  0x35: 'RequestUpload',
  0x36: 'TransferData',
  0x37: 'RequestTransferExit',
  0x3E: 'TesterPresent',
  0x85: 'ControlDTCSetting',
};

/// A decoded UDS request or response.
class UdsMessage {
  final int canId;
  final int tMicros;
  final List<int> payload;
  final int sid; // raw first byte
  final int baseSid; // request service id (response bit stripped)
  final bool isResponse;
  final bool isNegative;
  final int? requestedSid; // negative responses: the rejected service
  final int? nrc; // negative response code
  final int? subFunction;
  final int? routineId; // RoutineControl (0x31)
  final int? dataId; // IOControlByID (0x2F) / Read/Write DataByID

  const UdsMessage({
    required this.canId,
    required this.tMicros,
    required this.payload,
    required this.sid,
    required this.baseSid,
    required this.isResponse,
    required this.isNegative,
    this.requestedSid,
    this.nrc,
    this.subFunction,
    this.routineId,
    this.dataId,
  });

  String get serviceName => kUdsServices[baseSid] ?? '0x${_h(baseSid)}';

  String describe() {
    if (isNegative) {
      final s = requestedSid == null
          ? '?'
          : (kUdsServices[requestedSid!] ?? '0x${_h(requestedSid!)}');
      return 'NEG resp to $s (NRC 0x${nrc == null ? '??' : _h(nrc!)})';
    }
    final dir = isResponse ? 'resp' : 'REQ ';
    final extra = StringBuffer();
    if (routineId != null) extra.write(' routine=0x${_h4(routineId!)}');
    if (dataId != null) extra.write(' did=0x${_h4(dataId!)}');
    if (subFunction != null) extra.write(' sub=0x${_h(subFunction!)}');
    return '$dir $serviceName$extra';
  }
}

/// One diagnostic channel: a request id and the response id that answers it.
class DiagChannel {
  final int requestId;
  int? responseId;
  final List<UdsMessage> requests = [];
  final List<UdsMessage> responses = [];

  DiagChannel(this.requestId);

  bool get confirmed => responseId != null;

  Set<int> get routinesSeen => {
        for (final m in [...requests, ...responses])
          if (m.routineId != null) m.routineId!
      };

  Set<int> get didsSeen => {
        for (final m in [...requests, ...responses])
          if (m.dataId != null) m.dataId!
      };

  Set<int> get servicesSeen => {
        for (final m in [...requests, ...responses]) m.baseSid
      };

  /// Richness score for ranking: session control + routine/io + pairing.
  int get score {
    var s = 0;
    final svc = servicesSeen;
    if (svc.contains(0x10)) s += 3; // session control
    if (svc.contains(0x31)) s += 4; // routine control (likely the command)
    if (svc.contains(0x2F)) s += 4; // io control
    if (svc.contains(0x2E)) s += 2; // write data
    if (svc.contains(0x27)) s += 1; // security access
    if (confirmed) s += 3;
    s += (requests.length + responses.length).clamp(0, 5);
    return s;
  }
}

/// Result of analysing a capture.
class UdsAnalysis {
  final List<UdsMessage> messages; // all, time-ordered
  final List<DiagChannel> channels; // ranked, richest first
  const UdsAnalysis(this.messages, this.channels);

  bool get isEmpty => messages.isEmpty;
}

class _Asm {
  final int total;
  final List<int> bytes;
  final int tMicros;
  int frameCount;
  _Asm(this.total, this.bytes, this.tMicros, this.frameCount);
}

/// Reassemble ISO-TP messages from a recorded capture. Single frames emit
/// immediately; first/consecutive frames are reassembled per CAN id.
List<IsoTpMessage> reassembleIsoTp(List<RecordedFrame> frames) {
  final out = <IsoTpMessage>[];
  final pending = <int, _Asm>{};
  for (final f in frames) {
    final d = f.data;
    if (d.isEmpty) continue;
    final pci = d[0] & 0xF0;
    switch (pci) {
      case 0x00: // Single Frame
        final len = d[0] & 0x0F;
        if (len >= 1 && len <= 7 && d.length >= 1 + len) {
          out.add(IsoTpMessage(f.id, d.sublist(1, 1 + len), f.tMicros, 1));
        }
        pending.remove(f.id);
        break;
      case 0x10: // First Frame
        if (d.length >= 2) {
          final total = ((d[0] & 0x0F) << 8) | d[1];
          if (total > 7) {
            pending[f.id] = _Asm(total, [...d.sublist(2)], f.tMicros, 1);
          }
        }
        break;
      case 0x20: // Consecutive Frame
        final asm = pending[f.id];
        if (asm != null) {
          asm.frameCount++;
          final remaining = asm.total - asm.bytes.length;
          final avail = d.length - 1;
          final take = remaining < avail ? remaining : avail;
          if (take > 0) asm.bytes.addAll(d.sublist(1, 1 + take));
          if (asm.bytes.length >= asm.total) {
            out.add(IsoTpMessage(
                f.id, asm.bytes.sublist(0, asm.total), asm.tMicros, asm.frameCount));
            pending.remove(f.id);
          }
        }
        break;
      case 0x30: // Flow Control — carries no UDS payload
        break;
    }
  }
  return out;
}

/// Classify one ISO-TP message as a UDS request/response, or null if its
/// service id is not a recognised UDS service (filters out non-diagnostic
/// traffic that happens to look like a single frame).
UdsMessage? classifyUds(IsoTpMessage m) {
  final p = m.payload;
  if (p.isEmpty) return null;
  final sid = p[0];

  if (sid == 0x7F) {
    // Negative response is 7F <service> <NRC>; anything shorter is noise.
    if (p.length < 3) return null;
    return UdsMessage(
      canId: m.canId,
      tMicros: m.tMicros,
      payload: p,
      sid: sid,
      baseSid: p.length > 1 ? p[1] : 0,
      isResponse: true,
      isNegative: true,
      requestedSid: p.length > 1 ? p[1] : null,
      nrc: p.length > 2 ? p[2] : null,
    );
  }

  final isResp = (sid & 0x40) != 0; // UDS positive responses set bit 6
  final baseSid = isResp ? (sid & 0xBF) : sid;
  if (!kUdsServices.containsKey(baseSid)) return null;

  // Plausibility filter. On a busy vehicle bus, periodic broadcast frames
  // routinely start with 0x0X and so look like a single-frame UDS message by
  // coincidence. Reject messages too short to be real: no valid UDS message is
  // a single byte, and a request must carry its mandatory operands. This is
  // what keeps the analyzer from reporting fake channels on a live-vehicle
  // capture that contains no actual diagnostic session.
  if (p.length < 2) return null;
  if (!isResp) {
    const minReqLen = <int, int>{
      0x31: 4, // RoutineControl: sub-function + 2-byte routine id
      0x2F: 3, // IOControlByID:  2-byte data id
      0x22: 3, // ReadDataByID:   2-byte data id
      0x2E: 3, // WriteDataByID:  2-byte data id
    };
    if (p.length < (minReqLen[baseSid] ?? 2)) return null;
  }

  int? subFn;
  int? routine;
  int? did;
  switch (baseSid) {
    case 0x10:
    case 0x11:
    case 0x3E:
    case 0x27:
    case 0x28:
    case 0x85:
      if (p.length > 1) subFn = p[1];
      break;
    case 0x31: // RoutineControl: sub, routineId(2)
      if (p.length > 1) subFn = p[1];
      if (p.length >= 4) routine = (p[2] << 8) | p[3];
      break;
    case 0x2F: // IOControlByID: did(2), controlParam...
    case 0x22: // ReadDataByID
    case 0x2E: // WriteDataByID
      if (p.length >= 3) did = (p[1] << 8) | p[2];
      break;
  }

  return UdsMessage(
    canId: m.canId,
    tMicros: m.tMicros,
    payload: p,
    sid: sid,
    baseSid: baseSid,
    isResponse: isResp,
    isNegative: false,
    subFunction: subFn,
    routineId: routine,
    dataId: did,
  );
}

/// Pair request ids with their response ids and group into channels.
/// A request is paired with the nearest later response (any id, within
/// [pairWindowMicros]) whose service matches.
List<DiagChannel> _buildChannels(List<UdsMessage> msgs,
    {int pairWindowMicros = 2000000}) {
  final requests = msgs.where((m) => !m.isResponse).toList();
  final responses = msgs.where((m) => m.isResponse).toList();

  // Vote on request-id -> response-id from matching req/resp timing+service.
  final channels = <int, DiagChannel>{};
  final votes = <int, Map<int, int>>{}; // reqId -> {respId: count}

  for (final req in requests) {
    channels.putIfAbsent(req.canId, () => DiagChannel(req.canId)).requests.add(req);
    UdsMessage? best;
    for (final resp in responses) {
      if (resp.canId == req.canId) continue;
      final dt = resp.tMicros - req.tMicros;
      if (dt < 0 || dt > pairWindowMicros) continue;
      final matches = resp.isNegative
          ? resp.requestedSid == req.baseSid
          : resp.baseSid == req.baseSid;
      if (!matches) continue;
      if (best == null || resp.tMicros < best.tMicros) best = resp;
    }
    if (best != null) {
      (votes[req.canId] ??= {})[best.canId] =
          ((votes[req.canId] ??= {})[best.canId] ?? 0) + 1;
    }
  }

  // Assign each channel its most-voted response id, attach responses.
  for (final entry in channels.entries) {
    final v = votes[entry.key];
    if (v != null && v.isNotEmpty) {
      final respId =
          v.entries.reduce((a, b) => a.value >= b.value ? a : b).key;
      entry.value.responseId = respId;
      entry.value.responses
          .addAll(responses.where((r) => r.canId == respId));
    }
  }

  final list = channels.values.toList()
    ..sort((a, b) => b.score.compareTo(a.score));
  return list;
}

/// Full pipeline: reassemble ISO-TP, classify UDS, group into ranked channels.
UdsAnalysis analyzeCapture(List<RecordedFrame> frames) {
  final isotp = reassembleIsoTp(frames);
  final uds = <UdsMessage>[];
  for (final m in isotp) {
    final u = classifyUds(m);
    if (u != null) uds.add(u);
  }
  uds.sort((a, b) => a.tMicros.compareTo(b.tMicros));
  return UdsAnalysis(uds, _buildChannels(uds));
}

String _h(int v) => v.toRadixString(16).toUpperCase().padLeft(2, '0');
String _h4(int v) => v.toRadixString(16).toUpperCase().padLeft(3, '0');
