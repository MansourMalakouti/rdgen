
// ------------------------------------------------------------ inventory
// Appended to system_check_core.dart by arinadesk_patch.py, so that it can use
// the registry helpers there. Sent with the health report, never shown to the
// customer. Level "hw" or "net" keeps these out of the warning counts.

Future<List<Map<String, String>>> arinaInventory() async {
  final out = <Map<String, String>>[];
  void add(String level, String title, String value) {
    if (value.trim().isNotEmpty) {
      out.add({'title': title, 'value': value.trim(), 'level': level});
    }
  }

  String reg(String path, String name) =>
      _withKey<String>(_hklm, path, (k, a) => _regString(k, name, a)) ?? '';

  try {
    const bios = r'HARDWARE\DESCRIPTION\System\BIOS';
    add('hw', 'سازنده و مدل',
        '${reg(bios, 'SystemManufacturer')} ${reg(bios, 'SystemProductName')}');
    add('hw', 'مادربورد',
        '${reg(bios, 'BaseBoardManufacturer')} ${reg(bios, 'BaseBoardProduct')}');
    add('hw', 'نسخه‌ی BIOS',
        '${reg(bios, 'BIOSVersion')} ${reg(bios, 'BIOSReleaseDate')}');
    add('hw', 'پردازنده',
        '${reg(r'HARDWARE\DESCRIPTION\System\CentralProcessor\0', 'ProcessorNameString')} (${Platform.numberOfProcessors} رشته)');
    const nt = r'SOFTWARE\Microsoft\Windows NT\CurrentVersion';
    var name = reg(nt, 'ProductName');
    final build = reg(nt, 'CurrentBuildNumber');
    // Windows 11 still calls itself Windows 10 here
    if ((int.tryParse(build) ?? 0) >= 22000) {
      name = name.replaceFirst('Windows 10', 'Windows 11');
    }
    add('hw', 'نسخه‌ی ویندوز',
        '$name ${reg(nt, 'DisplayVersion')} (build $build)');
  } catch (_) {
    // the network part below is still useful
  }
  try {
    final adapters = await NetworkInterface.list(type: InternetAddressType.IPv4);
    for (final n in adapters.take(6)) {
      add('net', 'کارت شبکه ${n.name}',
          n.addresses.map((a) => a.address).join(' , '));
    }
  } catch (_) {}
  return out;
}
