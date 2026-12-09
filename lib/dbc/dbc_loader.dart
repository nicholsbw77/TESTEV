import 'package:flutter/services.dart' show rootBundle;

import 'dbc_database.dart';

/// A CAN bus the MeatPi can be wired to, with its bundled DBC asset.
enum TeslaBus {
  pt('PT', 'Powertrain', 'tesLAX_ModelSX_pre2021_PT.dbc'),
  ch('CH', 'Chassis', 'tesLAX_ModelSX_pre2021_CH.dbc');

  final String code;
  final String label;
  final String asset;
  const TeslaBus(this.code, this.label, this.asset);
}

/// Loads the bundled tes-LAX DBC assets into [DbcDatabase]s, per bus.
///
/// Buses are kept separate because arbitration ids are reused across buses for
/// different messages — decoding must use the DBC for the bus you are actually
/// tapped into. The shared/forwarded message set is merged into each.
class DbcLoader {
  static const _sharedAsset =
      'assets/dbc/tesLAX_ModelSX_pre2021_shared.dbc';

  /// One bus's DBC merged with the shared messages. The bus's own definitions
  /// win on any id conflict.
  static Future<DbcDatabase> loadBus(TeslaBus bus) async {
    final busText = await rootBundle.loadString('assets/dbc/${bus.asset}');
    final sharedText = await rootBundle.loadString(_sharedAsset);
    final db = DbcDatabase.parse(busText);
    db.addFrom(DbcDatabase.parse(sharedText)); // only fills ids the bus lacks
    return db;
  }

  /// Every supported bus, ready to switch between without re-reading assets.
  static Future<Map<TeslaBus, DbcDatabase>> loadAll() async {
    final out = <TeslaBus, DbcDatabase>{};
    for (final b in TeslaBus.values) {
      out[b] = await loadBus(b);
    }
    return out;
  }
}
