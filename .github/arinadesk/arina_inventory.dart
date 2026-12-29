
// ------------------------------------------------------------ inventory
// Appended to system_check_core.dart by arinadesk_patch.py, so that it can use
// the registry helpers there. Sent with the health report, never shown to the
// customer. Only what the health checks do not already report: processor,
// memory, disks, Windows, network and printer are there. Level "hw" keeps
// these out of the warning counts.

Future<List<Map<String, String>>> arinaInventory() async {
  final out = <Map<String, String>>[];
  String reg(String name) =>
      _withKey<String>(_hklm, r'HARDWARE\DESCRIPTION\System\BIOS',
          (k, a) => _regString(k, name, a)) ??
      '';
  void add(String title, String first, String second) {
    final value = '${reg(first)} ${reg(second)}'.trim();
    if (value.isNotEmpty) {
      out.add({'title': title, 'value': value, 'level': 'hw'});
    }
  }

  try {
    add('سازنده و مدل', 'SystemManufacturer', 'SystemProductName');
    add('مادربورد', 'BaseBoardManufacturer', 'BaseBoardProduct');
    add('نسخه‌ی BIOS', 'BIOSVersion', 'BIOSReleaseDate');
  } catch (_) {
    // the health report goes out without them
  }
  return out;
}
