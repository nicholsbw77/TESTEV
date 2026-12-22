import 'package:shared_preferences/shared_preferences.dart';

/// Remembers recently-used adapter IP addresses so the connect fields can
/// offer them as a quick-pick dropdown. Most-recent first, de-duplicated,
/// capped at [_maxEntries].
class IpHistory {
  static const _key = 'ip_history';
  static const _maxEntries = 8;

  static Future<List<String>> load() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getStringList(_key) ?? const <String>[];
  }

  /// Record [ip] as the most-recently used. No-op for blank input.
  static Future<List<String>> add(String ip) async {
    ip = ip.trim();
    final prefs = await SharedPreferences.getInstance();
    final list = prefs.getStringList(_key) ?? <String>[];
    if (ip.isEmpty) return list;
    list.remove(ip); // move to front if already present
    list.insert(0, ip);
    while (list.length > _maxEntries) {
      list.removeLast();
    }
    await prefs.setStringList(_key, list);
    return list;
  }

  static Future<List<String>> remove(String ip) async {
    final prefs = await SharedPreferences.getInstance();
    final list = prefs.getStringList(_key) ?? <String>[];
    list.remove(ip.trim());
    await prefs.setStringList(_key, list);
    return list;
  }
}
