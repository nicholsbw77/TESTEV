import 'dart:io';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:permission_handler/permission_handler.dart';
import '../main.dart';
import '../dbc/dbc_loader.dart';
import '../util/ip_history.dart';
import 'bms_clear_screen.dart';

class ConnectScreen extends StatefulWidget {
  const ConnectScreen({super.key});

  @override
  State<ConnectScreen> createState() => _ConnectScreenState();
}

class _ConnectScreenState extends State<ConnectScreen> {
  final _hostController = TextEditingController(text: '192.168.80.1');
  final _portController = TextEditingController(text: '3333');
  bool _connecting = false;
  bool _permissionsGranted = false;
  List<String> _ipHistory = [];

  @override
  void initState() {
    super.initState();
    _requestPermissions();
    _loadIpHistory();
  }

  Future<void> _loadIpHistory() async {
    final list = await IpHistory.load();
    if (mounted) {
      setState(() {
        _ipHistory = list;
        if (list.isNotEmpty) _hostController.text = list.first;
      });
    }
  }

  Future<void> _requestPermissions() async {
    if (Platform.isAndroid) {
      final statuses = await [
        Permission.bluetoothConnect,
        Permission.bluetoothScan,
        Permission.locationWhenInUse,
      ].request();

      final allGranted = statuses.values.every(
        (s) => s.isGranted || s.isLimited,
      );

      if (mounted) {
        setState(() => _permissionsGranted = allGranted);
        if (!allGranted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Bluetooth & Location permissions are required'),
              duration: Duration(seconds: 5),
            ),
          );
        }
      }
    } else {
      // iOS: WiFi works without special permissions; BT is disabled in UI
      if (mounted) setState(() => _permissionsGranted = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final model = context.watch<AppModel>();

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                // Logo / title
                const Text(
                  'TESTEV',
                  style: TextStyle(
                    fontSize: 48,
                    fontWeight: FontWeight.w900,
                    color: Color(0xFF00E676),
                    letterSpacing: 8,
                  ),
                ),
                const SizedBox(height: 4),
                const Text(
                  'Tesla EV Battery Diagnostics',
                  style: TextStyle(
                    fontSize: 14,
                    color: Color(0xFF90CAF9),
                    letterSpacing: 2,
                  ),
                ),
                const SizedBox(height: 48),

                // Status
                Text(
                  model.statusMessage,
                  style: TextStyle(
                    color: _connecting
                        ? const Color(0xFFFFEB3B)
                        : const Color(0xFF78909C),
                    fontSize: 12,
                  ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 24),

                // ── CAN bus selector ─────────────────────────────
                _sectionTitle('CAN bus — wire MeatPi to this bus'),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final b in TeslaBus.values)
                      ChoiceChip(
                        label: Text('${b.code} · ${b.label}'),
                        selected: model.bus == b,
                        onSelected:
                            _connecting ? null : (_) => model.setBus(b),
                      ),
                  ],
                ),
                const SizedBox(height: 6),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    _busHint(model.bus),
                    style: const TextStyle(
                        color: Color(0xFF78909C), fontSize: 11),
                  ),
                ),

                const SizedBox(height: 28),

                // ── MeatPi WiCAN (WiFi) ──────────────────────────
                _sectionTitle('MeatPi WiCAN (WiFi)'),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      flex: 3,
                      child: _hostField(),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      flex: 1,
                      child: _textField(_portController, 'Port'),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                _connectButton(
                  'Connect via WiFi',
                  const Color(0xFF00E676),
                  _connecting
                      ? null
                      : () => _connectWifi(model),
                ),

                const SizedBox(height: 32),
                _divider(),
                const SizedBox(height: 32),

                // ── OBDLink MX+ (Bluetooth) ──────────────────────
                _sectionTitle('OBDLink MX+ (Bluetooth)'),
                const SizedBox(height: 12),
                _connectButton(
                  Platform.isIOS
                      ? 'Connect via Bluetooth (MFi)'
                      : 'Connect via Bluetooth',
                  const Color(0xFF2196F3),
                  _connecting ? null : () => _connectBluetooth(model),
                ),
                const SizedBox(height: 8),
                Text(
                  Platform.isIOS
                      ? 'Pair the OBDLink MX+ in Settings ▸ Bluetooth first '
                          '(connects over Apple MFi)'
                      : 'Auto-scans for paired OBDLink/ELM327 devices',
                  style: const TextStyle(
                    color: Color(0xFF78909C),
                    fontSize: 11,
                  ),
                  textAlign: TextAlign.center,
                ),

                const SizedBox(height: 32),
                _divider(),
                const SizedBox(height: 24),

                // ── BMS utilities ────────────────────────────────
                _sectionTitle('BMS utilities'),
                const SizedBox(height: 12),
                _connectButton(
                  'BMS Clear (UDS)',
                  const Color(0xFFFF9800),
                  _connecting
                      ? null
                      : () => Navigator.of(context).push(
                            MaterialPageRoute(
                                builder: (_) => const BmsClearScreen()),
                          ),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Clear BMS fault codes via UDS (MeatPi WiCAN, native SLCAN). '
                  'Disconnect the monitor first.',
                  style: TextStyle(
                    color: Color(0xFF78909C),
                    fontSize: 11,
                  ),
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _sectionTitle(String text) {
    return Align(
      alignment: Alignment.centerLeft,
      child: Text(
        text,
        style: const TextStyle(
          color: Color(0xFF90CAF9),
          fontSize: 14,
          fontWeight: FontWeight.bold,
          letterSpacing: 1,
        ),
      ),
    );
  }

  /// Host field with a quick-pick dropdown of previously-used IPs.
  Widget _hostField() {
    return TextField(
      controller: _hostController,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      style: const TextStyle(
        color: Colors.white,
        fontFamily: 'RobotoMono',
        fontSize: 14,
      ),
      decoration: InputDecoration(
        hintText: 'IP Address',
        hintStyle: const TextStyle(color: Color(0xFF546E7A)),
        filled: true,
        fillColor: const Color(0xFF16213E),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: Color(0xFF1E3A5F)),
        ),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        suffixIcon: _ipHistory.isEmpty
            ? null
            : PopupMenuButton<String>(
                icon: const Icon(Icons.arrow_drop_down,
                    color: Color(0xFF90CAF9)),
                tooltip: 'Recent IPs',
                color: const Color(0xFF16213E),
                onSelected: (v) =>
                    setState(() => _hostController.text = v),
                itemBuilder: (_) => [
                  for (final ip in _ipHistory)
                    PopupMenuItem<String>(
                      value: ip,
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(ip,
                              style: const TextStyle(
                                  color: Colors.white,
                                  fontFamily: 'RobotoMono',
                                  fontSize: 13)),
                          InkWell(
                            onTap: () async {
                              Navigator.pop(context);
                              final list = await IpHistory.remove(ip);
                              if (mounted) setState(() => _ipHistory = list);
                            },
                            child: const Padding(
                              padding: EdgeInsets.only(left: 12),
                              child: Icon(Icons.close,
                                  size: 16, color: Color(0xFF78909C)),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
      ),
    );
  }

  Widget _textField(TextEditingController ctrl, String hint) {
    return TextField(
      controller: ctrl,
      style: const TextStyle(
        color: Colors.white,
        fontFamily: 'RobotoMono',
        fontSize: 14,
      ),
      decoration: InputDecoration(
        hintText: hint,
        hintStyle: const TextStyle(color: Color(0xFF546E7A)),
        filled: true,
        fillColor: const Color(0xFF16213E),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: Color(0xFF1E3A5F)),
        ),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      ),
    );
  }

  Widget _connectButton(String text, Color color, VoidCallback? onPressed) {
    return SizedBox(
      width: double.infinity,
      height: 48,
      child: ElevatedButton(
        onPressed: onPressed,
        style: ElevatedButton.styleFrom(
          backgroundColor: color.withValues(alpha: 0.15),
          foregroundColor: color,
          side: BorderSide(color: color.withValues(alpha: 0.4)),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
        ),
        child: _connecting
            ? SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: color,
                ),
              )
            : Text(
                text,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 1,
                ),
              ),
      ),
    );
  }

  Widget _divider() {
    return Row(
      children: [
        const Expanded(
          child: Divider(color: Color(0xFF1E3A5F)),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Text(
            'OR',
            style: TextStyle(
              color: Colors.grey[600],
              fontSize: 12,
            ),
          ),
        ),
        const Expanded(
          child: Divider(color: Color(0xFF1E3A5F)),
        ),
      ],
    );
  }

  Future<void> _connectWifi(AppModel model) async {
    setState(() => _connecting = true);
    final host = _hostController.text.trim();
    final port = int.tryParse(_portController.text.trim()) ?? 3333;
    await model.connectSlcan(host, port);
    if (model.isConnected) {
      final list = await IpHistory.add(host);
      if (mounted) setState(() => _ipHistory = list);
    }
    if (mounted) setState(() => _connecting = false);
  }

  Future<void> _connectBluetooth(AppModel model) async {
    setState(() => _connecting = true);
    await model.connectElm327(name: 'OBDLink');
    if (mounted) setState(() => _connecting = false);
  }

  String _busHint(TeslaBus b) {
    switch (b) {
      case TeslaBus.pt:
        return 'Battery, drive, charging — plus air-suspension pressures & '
            'level (TAS 0x22D).';
      case TeslaBus.ch:
        return 'Per-corner ride height in mm (0x10B) and suspension ECU '
            'state (0x11B).';
    }
  }
}
