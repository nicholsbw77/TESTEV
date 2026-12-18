import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'can/pack_state.dart';
import 'can/adapter_base.dart';
import 'can/slcan_adapter.dart';
import 'can/elm327_base.dart';
import 'can/elm327_adapter.dart';
import 'can/elm327_ea_adapter.dart';
import 'can/can_recorder.dart';
import 'dbc/dbc_database.dart';
import 'dbc/dbc_loader.dart';
import 'dbc/signal_store.dart';
import 'screens/dashboard_screen.dart';
import 'screens/connect_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
    DeviceOrientation.landscapeLeft,
    DeviceOrientation.landscapeRight,
  ]);

  // Load the bundled tes-LAX Model S pre-2021 DBCs for every supported bus
  // (PT, CH) + shared. Non-fatal: the app still runs on the hand-rolled BMS
  // decoders if this fails.
  Map<TeslaBus, DbcDatabase> dbcs = {};
  try {
    dbcs = await DbcLoader.loadAll();
  } catch (_) {
    dbcs = {};
  }

  runApp(
    ChangeNotifierProvider(
      create: (_) => AppModel(dbcs),
      child: const TESTEVApp(),
    ),
  );
}

/// App-wide state: pack data + adapter connection
class AppModel extends ChangeNotifier {
  final PackState state = PackState();

  /// Decoding rules per CAN bus (empty if the DBCs failed to load).
  final Map<TeslaBus, DbcDatabase> dbcs;

  /// The bus the MeatPi is currently wired to.
  TeslaBus bus = TeslaBus.pt;

  /// Generic DBC-driven signal store for the active bus (null if no DBC).
  SignalStore? signals;

  AppModel(this.dbcs) {
    _rebuildStore();
  }

  void _rebuildStore() {
    final db = dbcs[bus];
    signals = db == null ? null : SignalStore(db);
  }

  /// Switch the active CAN bus (and its decoder). Clears decoded signals.
  void setBus(TeslaBus b) {
    if (b == bus) return;
    bus = b;
    _rebuildStore();
    notifyListeners();
  }

  /// Raw CAN capture + ISO-TP/UDS analysis (read-only; never transmits).
  final CanRecorder recorder = CanRecorder();

  void startCapture() {
    recorder.start();
    notifyListeners();
  }

  void stopCapture() {
    recorder.stop();
    notifyListeners();
  }

  void markCapture(String label) {
    recorder.mark(label);
    notifyListeners();
  }

  void clearCapture() {
    recorder.clear();
    notifyListeners();
  }

  CanAdapter? _adapter;
  String statusMessage = 'Not connected';
  bool get isConnected => _adapter?.connected ?? false;

  /// The live adapter, when connected (used by the suspension control to
  /// transmit over the already-open MeatPi link). Null when disconnected.
  CanAdapter? get adapter => _adapter;

  /// The live adapter as a [SlcanAdapter] if it is one (MeatPi), else null.
  /// Only SLCAN can transmit raw CAN for UDS; the ELM327 path cannot.
  SlcanAdapter? get slcanAdapter =>
      _adapter is SlcanAdapter ? _adapter as SlcanAdapter : null;

  Future<void> connectSlcan(String host, int port) async {
    await _disconnect();
    final adapter = SlcanAdapter(host: host, port: port);
    _adapter = adapter;
    state.adapterType = 'MeatPi WiCAN';
    state.vehicleBus = false;

    try {
      statusMessage = 'Connecting to $host:$port...';
      notifyListeners();

      await adapter.connect();
      statusMessage = 'Connected — receiving frames';
      state.connected = true;
      notifyListeners();

      WakelockPlus.enable();  // Keep screen on

      await adapter.startReceiving((frame) {
        dispatchFrame(state, frame);
        signals?.feed(frame);
        recorder.add(frame);
        state.fps = adapter.fps;
        // Throttle UI updates to ~4Hz
        if (DateTime.now().millisecondsSinceEpoch % 250 < 50) {
          notifyListeners();
        }
      });
    } catch (e) {
      statusMessage = 'Error: $e';
      state.connected = false;
      notifyListeners();
    }
  }

  Future<void> connectElm327({String? address, String? name}) async {
    await _disconnect();
    void onStatus(String msg) {
      statusMessage = msg;
      notifyListeners();
    }

    // iOS reaches the OBDLink MX+ over Apple's MFi ExternalAccessory
    // framework; Android uses Bluetooth SPP (flutter_bluetooth_serial).
    final Elm327Base adapter = Platform.isIOS
        ? Elm327EaAdapter(onStatus: onStatus)
        : Elm327Adapter(
            deviceAddress: address,
            deviceName: name,
            onStatus: onStatus,
          );
    _adapter = adapter;
    state.adapterType = 'OBDLink MX+';
    state.vehicleBus = true;

    try {
      await adapter.connect();
      state.connected = true;
      notifyListeners();

      WakelockPlus.enable();

      await adapter.startReceiving((frame) {
        dispatchFrame(state, frame);
        signals?.feed(frame);
        recorder.add(frame);
        state.fps = adapter.fps;
        if (DateTime.now().millisecondsSinceEpoch % 250 < 50) {
          notifyListeners();
        }
      });
    } catch (e) {
      statusMessage = 'Error: $e';
      state.connected = false;
      notifyListeners();
    }
  }

  Future<void> disconnect() async => _disconnect();

  Future<void> _disconnect() async {
    if (_adapter != null) {
      await _adapter!.disconnect();
      _adapter = null;
    }
    state.connected = false;
    state.vehicleBus = false;
    statusMessage = 'Disconnected';
    signals?.clear();
    recorder.stop();
    WakelockPlus.disable();
    notifyListeners();
  }
}

class TESTEVApp extends StatelessWidget {
  const TESTEVApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'TESTEV',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: const Color(0xFF0D1B2A),
        colorScheme: ColorScheme.dark(
          primary: const Color(0xFF00E676),
          secondary: const Color(0xFF90CAF9),
          surface: const Color(0xFF16213E),
          error: const Color(0xFFFF1744),
        ),
        fontFamily: 'RobotoMono',
        appBarTheme: const AppBarTheme(
          backgroundColor: Color(0xFF0D1B2A),
          elevation: 0,
        ),
        cardTheme: const CardThemeData(
          color: Color(0xFF16213E),
          elevation: 2,
          margin: EdgeInsets.all(4),
        ),
      ),
      home: Consumer<AppModel>(
        builder: (context, model, _) {
          if (model.isConnected) {
            return const DashboardScreen();
          }
          return const ConnectScreen();
        },
      ),
    );
  }
}
