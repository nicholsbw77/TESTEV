import 'package:flutter/services.dart' show rootBundle;

import 'dbc_database.dart';

/// Loads the bundled tes-LAX DBC assets into a [DbcDatabase].
class DbcLoader {
  /// Model S / X pre-2021: powertrain (PT) bus plus the shared/forwarded
  /// messages. PT definitions win on any id conflict, since that is the bus
  /// this build taps.
  static Future<DbcDatabase> loadModelSPre2021() async {
    final pt =
        await rootBundle.loadString('assets/dbc/tesLAX_ModelSX_pre2021_PT.dbc');
    final shared = await rootBundle
        .loadString('assets/dbc/tesLAX_ModelSX_pre2021_shared.dbc');
    final db = DbcDatabase.parse(pt);
    db.addFrom(DbcDatabase.parse(shared)); // only fills ids PT doesn't define
    return db;
  }
}
