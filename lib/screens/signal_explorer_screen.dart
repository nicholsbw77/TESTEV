import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../main.dart';
import '../dbc/signal_store.dart';

/// Live, searchable list of every signal the DBC can decode from the bus —
/// the "CANBus Explorer" view. Reads the generic [SignalStore] on AppModel.
class SignalExplorerScreen extends StatefulWidget {
  const SignalExplorerScreen({super.key});

  @override
  State<SignalExplorerScreen> createState() => _SignalExplorerScreenState();
}

class _SignalExplorerScreenState extends State<SignalExplorerScreen> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final store = context.watch<AppModel>().signals;

    return Scaffold(
      appBar: AppBar(
        leading: const BackButton(color: Color(0xFF90CAF9)),
        title: const Text(
          'SIGNAL EXPLORER',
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
                child: Text(
                  'DBC not loaded.\nThe bundled decoding rules failed to load,\n'
                  'so live signals are unavailable.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Color(0xFF78909C)),
                ),
              ),
            )
          : _body(store),
    );
  }

  Widget _body(SignalStore store) {
    final q = _query.trim().toLowerCase();
    final all = store.all()
      ..sort((a, b) {
        final c = a.messageId.compareTo(b.messageId);
        return c != 0 ? c : a.signalName.compareTo(b.signalName);
      });
    final list = q.isEmpty
        ? all
        : all
            .where((s) =>
                s.signalName.toLowerCase().contains(q) ||
                s.messageName.toLowerCase().contains(q))
            .toList();

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
          child: TextField(
            style: const TextStyle(
                color: Colors.white, fontFamily: 'RobotoMono', fontSize: 14),
            onChanged: (v) => setState(() => _query = v),
            decoration: InputDecoration(
              hintText: 'Search signal or message…',
              hintStyle: const TextStyle(color: Color(0xFF546E7A)),
              prefixIcon:
                  const Icon(Icons.search, color: Color(0xFF546E7A), size: 20),
              filled: true,
              fillColor: const Color(0xFF16213E),
              isDense: true,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
                borderSide: const BorderSide(color: Color(0xFF1E3A5F)),
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
          child: Row(
            children: [
              Text('${list.length} / ${store.signalCount} signals',
                  style:
                      const TextStyle(color: Color(0xFF78909C), fontSize: 11)),
              const Spacer(),
              Text('${store.messageCount} msgs • ${store.framesDecoded} decoded',
                  style:
                      const TextStyle(color: Color(0xFF546E7A), fontSize: 11)),
            ],
          ),
        ),
        const Divider(height: 1, color: Color(0xFF1E3A5F)),
        Expanded(
          child: list.isEmpty
              ? Center(
                  child: Text(
                    store.signalCount == 0
                        ? 'No signals yet — connect to start decoding.'
                        : 'No signals match "$_query".',
                    style: const TextStyle(color: Color(0xFF546E7A)),
                  ),
                )
              : ListView.builder(
                  itemCount: list.length,
                  itemBuilder: (context, i) => _signalTile(list[i]),
                ),
        ),
      ],
    );
  }

  Widget _signalTile(LiveSignal s) {
    final valueText = s.label ?? _fmt(s.value);
    final idHex = '0x${s.messageId.toRadixString(16).toUpperCase()}';
    final stale = DateTime.now().difference(s.updated).inMilliseconds > 2000;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            flex: 5,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(s.signalName,
                    style: const TextStyle(
                        color: Color(0xFFE0E0E0),
                        fontSize: 13,
                        fontFamily: 'RobotoMono')),
                Text('$idHex  ${s.messageName}',
                    style: const TextStyle(
                        color: Color(0xFF546E7A), fontSize: 10)),
              ],
            ),
          ),
          Expanded(
            flex: 3,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(valueText,
                    textAlign: TextAlign.right,
                    style: TextStyle(
                        color: stale
                            ? const Color(0xFF546E7A)
                            : const Color(0xFF00E676),
                        fontSize: 14,
                        fontWeight: FontWeight.bold,
                        fontFamily: 'RobotoMono')),
                if (s.unit.isNotEmpty)
                  Text(s.unit,
                      style: const TextStyle(
                          color: Color(0xFF78909C), fontSize: 10)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  String _fmt(double v) {
    if (v == v.roundToDouble() && v.abs() < 1e15) {
      return v.toStringAsFixed(0);
    }
    final a = v.abs();
    if (a >= 100) return v.toStringAsFixed(1);
    if (a >= 1) return v.toStringAsFixed(3);
    return v.toStringAsFixed(4);
  }
}
