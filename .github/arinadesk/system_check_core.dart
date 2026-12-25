// ArinaDesk system health checks. Pure Dart + dart:ffi: no PowerShell, no cmd,
// no child processes and no admin rights.
import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';

enum ArinaLevel { ok, info, warn, bad }

class ArinaCheck {
  final String title;
  final String value;
  final ArinaLevel level;
  final String hint;
  final double? ratio; // 0..1, drawn as a bar
  const ArinaCheck(this.title, this.value,
      {this.level = ArinaLevel.ok, this.hint = '', this.ratio});
}

class ArinaCheckStep {
  final String title;
  final Future<List<ArinaCheck>> Function() run;
  const ArinaCheckStep(this.title, this.run);
}

const int _gib = 1024 * 1024 * 1024;
const int _hkcu = -2147483647;
const int _hklm = -2147483646;

String _gb(int b) => '${(b / _gib).toStringAsFixed(1)} GB';

ArinaLevel _over(num v, num warn, num bad) => v > bad
    ? ArinaLevel.bad
    : (v > warn ? ArinaLevel.warn : ArinaLevel.ok);

DynamicLibrary get _kernel => DynamicLibrary.open('kernel32.dll');
DynamicLibrary get _advapi => DynamicLibrary.open('advapi32.dll');

// ------------------------------------------------------------ registry

T? _withKey<T>(int root, String path, T? Function(int key, Arena a) body) {
  final open = _advapi.lookupFunction<
      Int32 Function(IntPtr, Pointer<Utf16>, Uint32, Uint32, Pointer<IntPtr>),
      int Function(int, Pointer<Utf16>, int, int,
          Pointer<IntPtr>)>('RegOpenKeyExW');
  final close = _advapi
      .lookupFunction<Int32 Function(IntPtr), int Function(int)>('RegCloseKey');
  return using((a) {
    final h = a<IntPtr>();
    // KEY_READ | KEY_WOW64_64KEY
    if (open(root, path.toNativeUtf16(allocator: a), 0, 0x20119, h) != 0) {
      return null;
    }
    try {
      return body(h.value, a);
    } finally {
      close(h.value);
    }
  });
}

bool _keyExists(int root, String path) =>
    _withKey<bool>(root, path, (k, a) => true) ?? false;

Pointer<Uint8>? _regValue(int key, String name, Arena a) {
  final query = _advapi.lookupFunction<
      Int32 Function(IntPtr, Pointer<Utf16>, Pointer<Uint32>, Pointer<Uint32>,
          Pointer<Uint8>, Pointer<Uint32>),
      int Function(int, Pointer<Utf16>, Pointer<Uint32>, Pointer<Uint32>,
          Pointer<Uint8>, Pointer<Uint32>)>('RegQueryValueExW');
  final data = a<Uint8>(1024);
  final size = a<Uint32>()..value = 1022;
  final ok = query(key, name.toNativeUtf16(allocator: a), nullptr, nullptr,
      data, size);
  return ok == 0 ? data : null;
}

int _regValueCount(int root, String path) {
  return _withKey<int>(root, path, (k, a) {
        final info = _advapi.lookupFunction<
            Int32 Function(
                IntPtr,
                Pointer<Utf16>,
                Pointer<Uint32>,
                Pointer<Uint32>,
                Pointer<Uint32>,
                Pointer<Uint32>,
                Pointer<Uint32>,
                Pointer<Uint32>,
                Pointer<Uint32>,
                Pointer<Uint32>,
                Pointer<Uint32>,
                Pointer<Uint64>),
            int Function(
                int,
                Pointer<Utf16>,
                Pointer<Uint32>,
                Pointer<Uint32>,
                Pointer<Uint32>,
                Pointer<Uint32>,
                Pointer<Uint32>,
                Pointer<Uint32>,
                Pointer<Uint32>,
                Pointer<Uint32>,
                Pointer<Uint32>,
                Pointer<Uint64>)>('RegQueryInfoKeyW');
        final n = a<Uint32>();
        info(k, nullptr, nullptr, nullptr, nullptr, nullptr, nullptr, n,
            nullptr, nullptr, nullptr, nullptr);
        return n.value;
      }) ??
      0;
}

// ------------------------------------------------------------ drives

int _driveType(String root) {
  final fn = _kernel.lookupFunction<Uint32 Function(Pointer<Utf16>),
      int Function(Pointer<Utf16>)>('GetDriveTypeW');
  return using((a) => fn(root.toNativeUtf16(allocator: a)));
}

List<String> _drives(int type) {
  final mask = _kernel.lookupFunction<Uint32 Function(), int Function()>(
      'GetLogicalDrives')();
  return [
    for (var i = 2; i < 26; i++)
      if (mask & (1 << i) != 0 &&
          _driveType('${String.fromCharCode(65 + i)}:\\') == type)
        '${String.fromCharCode(65 + i)}:'
  ];
}

/// 'SSD', 'HDD' or '' when Windows does not tell.
String _diskKind(String drive) {
  final create = _kernel.lookupFunction<
      IntPtr Function(Pointer<Utf16>, Uint32, Uint32, Pointer<Void>, Uint32,
          Uint32, IntPtr),
      int Function(Pointer<Utf16>, int, int, Pointer<Void>, int, int,
          int)>('CreateFileW');
  final ioctl = _kernel.lookupFunction<
      Int32 Function(IntPtr, Uint32, Pointer<Uint8>, Uint32, Pointer<Uint8>,
          Uint32, Pointer<Uint32>, Pointer<Void>),
      int Function(int, int, Pointer<Uint8>, int, Pointer<Uint8>, int,
          Pointer<Uint32>, Pointer<Void>)>('DeviceIoControl');
  final close = _kernel
      .lookupFunction<Int32 Function(IntPtr), int Function(int)>('CloseHandle');
  return using((a) {
    final h = create('\\\\.\\$drive'.toNativeUtf16(allocator: a), 0, 3,
        nullptr, 3, 0, 0);
    if (h == -1) return '';
    try {
      final query = a<Uint8>(12)..value = 7; // seek penalty property
      final out = a<Uint8>(12);
      final ok =
          ioctl(h, 0x002D1400, query, 12, out, 12, a<Uint32>(), nullptr);
      if (ok == 0) return '';
      return (out + 8).value == 0 ? 'SSD' : 'HDD';
    } finally {
      close(h);
    }
  });
}

Future<List<ArinaCheck>> _diskSpace() async {
  final fn = _kernel.lookupFunction<
      Int32 Function(
          Pointer<Utf16>, Pointer<Uint64>, Pointer<Uint64>, Pointer<Uint64>),
      int Function(Pointer<Utf16>, Pointer<Uint64>, Pointer<Uint64>,
          Pointer<Uint64>)>('GetDiskFreeSpaceExW');
  final out = <ArinaCheck>[];
  for (final d in _drives(3)) {
    using((a) {
      final avail = a<Uint64>(), total = a<Uint64>(), free = a<Uint64>();
      if (fn('$d\\'.toNativeUtf16(allocator: a), avail, total, free) == 0 ||
          total.value <= 0) {
        return;
      }
      final used = 1 - avail.value / total.value;
      final kind = _diskKind(d);
      final level = _over(used, 0.85, 0.95);
      out.add(ArinaCheck('درایو $d ${kind.isEmpty ? '' : '($kind)'}',
          '${_gb(avail.value)} خالی از ${_gb(total.value)}',
          level: level,
          ratio: used,
          hint: level == ArinaLevel.ok
              ? ''
              : 'سطل بازیافت و پوشه‌ی دانلود را خالی کنید.'));
    });
  }
  return out;
}

final class _RecycleInfo extends Struct {
  @Uint32()
  external int cbSize;
  @Int64()
  external int size;
  @Int64()
  external int items;
}

int _recycleBytes() {
  final fn = DynamicLibrary.open('shell32.dll').lookupFunction<
      Int32 Function(Pointer<Utf16>, Pointer<_RecycleInfo>),
      int Function(
          Pointer<Utf16>, Pointer<_RecycleInfo>)>('SHQueryRecycleBinW');
  return using((a) {
    final p = a<_RecycleInfo>();
    p.ref.cbSize = sizeOf<_RecycleInfo>();
    return fn(nullptr, p) == 0 ? p.ref.size : 0;
  });
}

Future<List<ArinaCheck>> _junk() async {
  var temp = 0;
  final watch = Stopwatch()..start();
  try {
    await for (final e in Directory.systemTemp
        .list(recursive: true, followLinks: false)
        .handleError((_) {})) {
      if (e is File) {
        try {
          temp += await e.length();
        } catch (_) {}
      }
      if (watch.elapsed.inSeconds >= 4) break;
    }
  } catch (_) {}
  final bin = await Isolate.run(_recycleBytes);
  final level = temp + bin > 5 * _gib ? ArinaLevel.warn : ArinaLevel.ok;
  return [
    ArinaCheck('فایل‌های موقت و سطل بازیافت',
        'موقت ${_gb(temp)} · سطل ${_gb(bin)}',
        level: level,
        hint: level == ArinaLevel.ok
            ? ''
            : 'با Disk Cleanup می‌توانید فضا آزاد کنید.')
  ];
}

Future<List<ArinaCheck>> _outlook() async {
  final env = Platform.environment;
  var biggest = 0;
  var name = '';
  for (final path in [
    '${env['LOCALAPPDATA']}\\Microsoft\\Outlook',
    '${env['USERPROFILE']}\\Documents\\Outlook Files',
  ]) {
    try {
      await for (final e in Directory(path).list()) {
        final low = e.path.toLowerCase();
        if (e is File && (low.endsWith('.pst') || low.endsWith('.ost'))) {
          final size = await e.length();
          if (size > biggest) {
            biggest = size;
            name = e.path.split('\\').last;
          }
        }
      }
    } catch (_) {}
  }
  if (biggest == 0) return const [];
  final level = _over(biggest / _gib, 20, 45);
  return [
    ArinaCheck('فایل Outlook', '$name · ${_gb(biggest)}',
        level: level,
        hint: level == ArinaLevel.ok
            ? ''
            : 'حجم زیاد است؛ برای آرشیو با پشتیبانی تماس بگیرید.')
  ];
}

// ------------------------------------------------------------ performance

final class _MemoryStatusEx extends Struct {
  @Uint32()
  external int dwLength;
  @Uint32()
  external int dwMemoryLoad;
  @Uint64()
  external int totalPhys;
  @Uint64()
  external int availPhys;
  @Uint64()
  external int totalPageFile;
  @Uint64()
  external int availPageFile;
  @Uint64()
  external int totalVirtual;
  @Uint64()
  external int availVirtual;
  @Uint64()
  external int availExtendedVirtual;
}

/// [total, available] bytes.
List<int> _memory() {
  final fn = _kernel.lookupFunction<Int32 Function(Pointer<_MemoryStatusEx>),
      int Function(Pointer<_MemoryStatusEx>)>('GlobalMemoryStatusEx');
  return using((a) {
    final p = a<_MemoryStatusEx>();
    p.ref.dwLength = sizeOf<_MemoryStatusEx>();
    fn(p);
    return [p.ref.totalPhys, p.ref.availPhys];
  });
}

/// [idle, total] processor time since start.
List<int> _cpuTimes() {
  final fn = _kernel.lookupFunction<
      Int32 Function(Pointer<Uint64>, Pointer<Uint64>, Pointer<Uint64>),
      int Function(Pointer<Uint64>, Pointer<Uint64>,
          Pointer<Uint64>)>('GetSystemTimes');
  return using((a) {
    final idle = a<Uint64>(), kernel = a<Uint64>(), user = a<Uint64>();
    fn(idle, kernel, user);
    return [idle.value, kernel.value + user.value];
  });
}

List<ArinaCheck> _topProcesses() {
  final snapshot = _kernel.lookupFunction<IntPtr Function(Uint32, Uint32),
      int Function(int, int)>('CreateToolhelp32Snapshot');
  final first = _kernel.lookupFunction<Int32 Function(IntPtr, Pointer<Uint8>),
      int Function(int, Pointer<Uint8>)>('Process32FirstW');
  final next = _kernel.lookupFunction<Int32 Function(IntPtr, Pointer<Uint8>),
      int Function(int, Pointer<Uint8>)>('Process32NextW');
  final open = _kernel.lookupFunction<IntPtr Function(Uint32, Int32, Uint32),
      int Function(int, int, int)>('OpenProcess');
  final memory = _kernel.lookupFunction<
      Int32 Function(IntPtr, Pointer<Uint8>, Uint32),
      int Function(int, Pointer<Uint8>, int)>('K32GetProcessMemoryInfo');
  final close = _kernel
      .lookupFunction<Int32 Function(IntPtr), int Function(int)>('CloseHandle');
  final use = <String, int>{};
  using((a) {
    final snap = snapshot(2, 0);
    if (snap == -1) return;
    final entry = a<Uint8>(568); // PROCESSENTRY32W (64-bit)
    entry.cast<Uint32>().value = 568;
    final counters = a<Uint8>(72);
    var more = first(snap, entry);
    while (more != 0) {
      final pid = (entry + 8).cast<Uint32>().value;
      final h = open(0x1000, 0, pid);
      if (h != 0) {
        if (memory(h, counters, 72) != 0) {
          final name = (entry + 44).cast<Utf16>().toDartString();
          use[name] =
              (use[name] ?? 0) + (counters + 16).cast<Uint64>().value;
        }
        close(h);
      }
      more = next(snap, entry);
    }
    close(snap);
  });
  final top = use.entries.toList()..sort((x, y) => y.value - x.value);
  if (top.isEmpty) return const [];
  return [
    ArinaCheck('پرمصرف‌ترین برنامه‌ها',
        top.take(3).map((e) => '${e.key}  ${_gb(e.value)}').join('\n'),
        level: ArinaLevel.info)
  ];
}

Future<List<ArinaCheck>> _performance() async {
  final m = _memory();
  final ram = m[0] > 0 ? 1 - m[1] / m[0] : 0.0;
  final a = _cpuTimes();
  await Future.delayed(const Duration(milliseconds: 900));
  final b = _cpuTimes();
  final total = b[1] - a[1];
  final cpu =
      total > 0 ? (1 - (b[0] - a[0]) / total).clamp(0.0, 1.0).toDouble() : 0.0;
  final ramLevel = _over(ram, 0.85, 0.95);
  return [
    ArinaCheck('حافظه', '${(ram * 100).round()}٪ از ${_gb(m[0])}',
        level: ramLevel,
        ratio: ram,
        hint: ramLevel == ArinaLevel.ok ? '' : 'برنامه‌های اضافه را ببندید.'),
    ArinaCheck('پردازنده', '${(cpu * 100).round()}٪ مصرف',
        level: cpu > 0.85 ? ArinaLevel.warn : ArinaLevel.ok, ratio: cpu),
    ...await Isolate.run(_topProcesses),
  ];
}

Future<List<ArinaCheck>> _startup() async {
  const run = r'Software\Microsoft\Windows\CurrentVersion\Run';
  var n = _regValueCount(_hkcu, run) + _regValueCount(_hklm, run);
  for (final base in ['APPDATA', 'PROGRAMDATA']) {
    try {
      final dir = Directory(
          '${Platform.environment[base]}\\Microsoft\\Windows\\Start Menu\\Programs\\Startup');
      await for (final e in dir.list()) {
        if (!e.path.toLowerCase().endsWith('desktop.ini')) n++;
      }
    } catch (_) {}
  }
  final ms = _kernel.lookupFunction<Uint64 Function(), int Function()>(
      'GetTickCount64')();
  final up = Duration(milliseconds: ms);
  return [
    ArinaCheck('برنامه‌های شروع خودکار', '$n برنامه',
        level: n > 10 ? ArinaLevel.warn : ArinaLevel.ok,
        hint: n > 10 ? 'تعداد زیاد، روشن شدن را کند می‌کند.' : ''),
    ArinaCheck('مدت روشن بودن', '${up.inDays} روز و ${up.inHours % 24} ساعت',
        level: up.inDays >= 7 ? ArinaLevel.warn : ArinaLevel.ok,
        hint: up.inDays >= 7 ? 'یک بار Restart کنید.' : ''),
  ];
}

// ------------------------------------------------------------ security

ArinaCheck _security(String title, int provider) {
  final fn = DynamicLibrary.open('wscapi.dll').lookupFunction<
      Int32 Function(Uint32, Pointer<Int32>),
      int Function(int, Pointer<Int32>)>('WscGetSecurityProviderHealth');
  return using((a) {
    final health = a<Int32>();
    if (fn(provider, health) != 0) {
      return ArinaCheck(title, 'قابل بررسی نیست', level: ArinaLevel.info);
    }
    switch (health.value) {
      case 0:
        return ArinaCheck(title, 'فعال و سالم');
      case 1:
        return ArinaCheck(title, 'توسط ویندوز پایش نمی‌شود',
            level: ArinaLevel.info);
      default:
        return ArinaCheck(title, 'غیرفعال یا نیازمند رسیدگی',
            level: ArinaLevel.bad, hint: 'با پشتیبانی تماس بگیرید.');
    }
  });
}

Future<List<ArinaCheck>> _windows() async {
  const base = r'SOFTWARE\Microsoft\Windows\CurrentVersion';
  final pending = _keyExists(
          _hklm, '$base\\Component Based Servicing\\RebootPending') ||
      _keyExists(_hklm, '$base\\WindowsUpdate\\Auto Update\\RebootRequired');
  final out = <ArinaCheck>[];
  for (final s in const [MapEntry('آنتی‌ویروس', 4), MapEntry('فایروال', 1)]) {
    try {
      out.add(_security(s.key, s.value));
    } catch (_) {
      out.add(ArinaCheck(s.key, 'قابل بررسی نیست', level: ArinaLevel.info));
    }
  }
  out.add(ArinaCheck(
      'ری‌استارت معلق', pending ? 'ویندوز منتظر Restart است' : 'ندارد',
      level: pending ? ArinaLevel.warn : ArinaLevel.ok,
      hint: pending ? 'کارهایتان را ذخیره و Restart کنید.' : ''));
  out.add(ArinaCheck('نسخه‌ی ویندوز', Platform.operatingSystemVersion,
      level: ArinaLevel.info));
  return out;
}

// ------------------------------------------------------------ network

Future<int?> _connectMs(String host, int port) async {
  final sw = Stopwatch()..start();
  try {
    final s = await Socket.connect(host, port,
        timeout: const Duration(seconds: 5));
    s.destroy();
    return sw.elapsedMilliseconds;
  } catch (_) {
    return null;
  }
}

Future<List<ArinaCheck>> _internet(String host, int port) async {
  var dns = false;
  try {
    dns = (await InternetAddress.lookup('www.microsoft.com')
            .timeout(const Duration(seconds: 5)))
        .isNotEmpty;
  } catch (_) {}
  final net = await _connectMs('1.1.1.1', 443);
  var servers = <String>[];
  try {
    servers = _dnsServers();
  } catch (_) {}
  final out = [
    ArinaCheck('اینترنت', net == null ? 'قطع است' : 'متصل ($net ms)',
        level: net == null ? ArinaLevel.bad : ArinaLevel.ok,
        hint: net == null ? 'کابل، Wi-Fi و مودم را بررسی کنید.' : ''),
    ArinaCheck(
        'DNS',
        '${servers.isEmpty ? 'آدرس پیدا نشد' : servers.join('، ')}'
            ' · ${dns ? 'پاسخ می‌دهد' : 'پاسخ نمی‌دهد'}',
        level: dns ? ArinaLevel.ok : ArinaLevel.bad),
    ...await Future.wait([
      _pingCheck('8.8.8.8'),
      _pingCheck('217.218.127.127', label: 'DNS مخابرات'),
      _pingCheck('soft98.ir'),
      _pingCheck('google.com'),
    ]),
  ];
  if (host.isNotEmpty) {
    final ms = await _connectMs(host, port);
    out.add(ArinaCheck(
        'سرور پشتیبانی', ms == null ? 'وصل نشد' : 'پاسخ در $ms ms',
        level: ms == null
            ? ArinaLevel.bad
            : (ms > 500 ? ArinaLevel.warn : ArinaLevel.ok)));
  }
  return out;
}

/// DNS servers Windows is using, from GetNetworkParams (FIXED_INFO).
List<String> _dnsServers() {
  final fn = DynamicLibrary.open('iphlpapi.dll').lookupFunction<
      Uint32 Function(Pointer<Uint8>, Pointer<Uint32>),
      int Function(Pointer<Uint8>, Pointer<Uint32>)>('GetNetworkParams');
  return using((a) {
    final buf = a<Uint8>(8192);
    final size = a<Uint32>()..value = 8192;
    if (fn(buf, size) != 0) return <String>[];
    final out = <String>[];
    // first IP_ADDR_STRING at 272: next pointer, then a 16 byte ANSI address
    var node = buf + 272;
    while (node.address != 0 && out.length < 6) {
      final ip = (node + 8).cast<Utf8>().toDartString();
      if (ip.isNotEmpty) out.add(ip);
      node = Pointer<Uint8>.fromAddress(node.cast<IntPtr>().value);
    }
    return out;
  });
}

/// [replies, total ms] of 4 pings (blocking).
List<int> _pingStats(int address) {
  final ip = DynamicLibrary.open('iphlpapi.dll');
  final create = ip.lookupFunction<IntPtr Function(), int Function()>(
      'IcmpCreateFile');
  final echo = ip.lookupFunction<
      Uint32 Function(IntPtr, Uint32, Pointer<Uint8>, Uint16, Pointer<Void>,
          Pointer<Uint8>, Uint32, Uint32),
      int Function(int, int, Pointer<Uint8>, int, Pointer<Void>,
          Pointer<Uint8>, int, int)>('IcmpSendEcho');
  final close = ip.lookupFunction<Int32 Function(IntPtr),
      int Function(int)>('IcmpCloseHandle');
  return using((a) {
    final h = create();
    final data = a<Uint8>(32), reply = a<Uint8>(128);
    var got = 0, sum = 0;
    for (var i = 0; i < 4; i++) {
      if (echo(h, address, data, 32, nullptr, reply, 128, 1000) > 0 &&
          (reply + 4).cast<Uint32>().value == 0) {
        got++;
        sum += (reply + 8).cast<Uint32>().value;
      }
    }
    close(h);
    return [got, sum];
  });
}

Future<List<int>> _pingInBackground(int address) =>
    Isolate.run(() => _pingStats(address));

Future<ArinaCheck> _pingCheck(String host, {String label = ''}) async {
  final title = 'پینگ ${label.isEmpty ? host : '$label ($host)'}';
  try {
    final found = await InternetAddress.lookup(host,
            type: InternetAddressType.IPv4)
        .timeout(const Duration(seconds: 5));
    final b = found.first.rawAddress;
    final address = b[0] | (b[1] << 8) | (b[2] << 16) | (b[3] << 24);
    final r = await _pingInBackground(address);
    final got = r[0];
    final ip = found.first.address == host ? '' : '${found.first.address} · ';
    return ArinaCheck(
        title,
        got == 0
            ? '${ip}پاسخ نمی‌دهد'
            : '$ip${r[1] ~/ got} ms · ${(4 - got) * 25}٪ از دست رفته',
        level: got == 4 ? ArinaLevel.ok : ArinaLevel.warn);
  } catch (_) {
    return ArinaCheck(title, 'نام پیدا نشد', level: ArinaLevel.warn);
  }
}

/// Pings the default gateway 5 times (blocking, so run in an isolate).
List<ArinaCheck> _gateway() {
  final ip = DynamicLibrary.open('iphlpapi.dll');
  final route = ip.lookupFunction<
      Uint32 Function(Uint32, Uint32, Pointer<Uint32>),
      int Function(int, int, Pointer<Uint32>)>('GetBestRoute');
  final create = ip.lookupFunction<IntPtr Function(), int Function()>(
      'IcmpCreateFile');
  final echo = ip.lookupFunction<
      Uint32 Function(IntPtr, Uint32, Pointer<Uint8>, Uint16, Pointer<Void>,
          Pointer<Uint8>, Uint32, Uint32),
      int Function(int, int, Pointer<Uint8>, int, Pointer<Void>,
          Pointer<Uint8>, int, int)>('IcmpSendEcho');
  final close = ip.lookupFunction<Int32 Function(IntPtr),
      int Function(int)>('IcmpCloseHandle');
  return using((a) {
    final row = a<Uint32>(14); // MIB_IPFORWARDROW
    if (route(0x01010101, 0, row) != 0 || (row + 3).value == 0) {
      return <ArinaCheck>[];
    }
    final gw = (row + 3).value;
    final name =
        '${gw & 255}.${(gw >> 8) & 255}.${(gw >> 16) & 255}.${(gw >> 24) & 255}';
    final h = create();
    final data = a<Uint8>(32), reply = a<Uint8>(128);
    var got = 0, sum = 0;
    for (var i = 0; i < 5; i++) {
      if (echo(h, gw, data, 32, nullptr, reply, 128, 800) > 0 &&
          (reply + 4).cast<Uint32>().value == 0) {
        got++;
        sum += (reply + 8).cast<Uint32>().value;
      }
    }
    close(h);
    return [
      ArinaCheck(
          'مودم / گیت‌وی',
          got == 0
              ? '$name به پینگ پاسخ نمی‌دهد'
              : '$name · ${sum ~/ got} ms · ${(5 - got) * 20}٪ از دست رفته',
          level: got == 5 ? ArinaLevel.ok : ArinaLevel.warn,
          hint: got > 0 && got < 5 ? 'کابل یا سیگنال Wi-Fi را بررسی کنید.' : '')
    ];
  });
}

Future<List<ArinaCheck>> _adapters() async {
  final list = await NetworkInterface.list(
      includeLoopback: false, type: InternetAddressType.IPv4);
  final lines = <String>[];
  var noDhcp = false;
  var vpn = false;
  for (final i in list) {
    final ips = i.addresses.map((a) => a.address).join(', ');
    lines.add('${i.name}: $ips');
    if (ips.startsWith('169.254.')) noDhcp = true;
    if (RegExp('vpn|wireguard|tap|tun|ppp|forti', caseSensitive: false)
        .hasMatch(i.name)) {
      vpn = true;
    }
  }
  final proxy = _withKey<bool>(
          _hkcu,
          r'Software\Microsoft\Windows\CurrentVersion\Internet Settings',
          (k, a) =>
              _regValue(k, 'ProxyEnable', a)?.cast<Uint32>().value == 1) ??
      false;
  return [
    ArinaCheck('کارت شبکه و IP', lines.isEmpty ? 'پیدا نشد' : lines.join('\n'),
        level: lines.isEmpty || noDhcp ? ArinaLevel.warn : ArinaLevel.info,
        hint: noDhcp ? 'یک کارت شبکه از DHCP آدرس نگرفته است.' : ''),
    ArinaCheck('پروکسی و VPN',
        'پروکسی ${proxy ? 'روشن' : 'خاموش'} · VPN ${vpn ? 'دیده شد' : 'دیده نشد'}',
        level: ArinaLevel.info),
  ];
}

// ------------------------------------------------------------ devices

List<ArinaCheck> _printer() {
  final spool = DynamicLibrary.open('winspool.drv');
  final def = spool.lookupFunction<
      Int32 Function(Pointer<Utf16>, Pointer<Uint32>),
      int Function(Pointer<Utf16>, Pointer<Uint32>)>('GetDefaultPrinterW');
  final open = spool.lookupFunction<
      Int32 Function(Pointer<Utf16>, Pointer<IntPtr>, Pointer<Void>),
      int Function(
          Pointer<Utf16>, Pointer<IntPtr>, Pointer<Void>)>('OpenPrinterW');
  final jobs = spool.lookupFunction<
      Int32 Function(IntPtr, Uint32, Uint32, Uint32, Pointer<Uint8>, Uint32,
          Pointer<Uint32>, Pointer<Uint32>),
      int Function(int, int, int, int, Pointer<Uint8>, int, Pointer<Uint32>,
          Pointer<Uint32>)>('EnumJobsW');
  final close = spool
      .lookupFunction<Int32 Function(IntPtr), int Function(int)>('ClosePrinter');
  return using((a) {
    final name = a<Uint16>(520).cast<Utf16>();
    final len = a<Uint32>()..value = 520;
    if (def(name, len) == 0) {
      return const [
        ArinaCheck('پرینتر پیش‌فرض', 'تعریف نشده', level: ArinaLevel.info)
      ];
    }
    final printer = name.toDartString();
    final h = a<IntPtr>();
    var count = 0, stuck = 0;
    if (open(name, h, nullptr) != 0) {
      final buf = a<Uint8>(65536);
      final need = a<Uint32>(), returned = a<Uint32>();
      if (jobs(h.value, 0, 100, 1, buf, 65536, need, returned) != 0) {
        count = returned.value;
        for (var i = 0; i < count; i++) {
          // JOB_INFO_1W (64-bit): 96 bytes, Status at 56
          final status = (buf + i * 96 + 56).cast<Uint32>().value;
          if (status & 0x262 != 0) stuck++;
        }
      }
      close(h.value);
    }
    return [
      ArinaCheck('پرینتر پیش‌فرض', '$printer · $count کار در صف',
          level: stuck > 0 ? ArinaLevel.bad : ArinaLevel.ok,
          hint: stuck > 0
              ? 'کاغذ و روشن بودن پرینتر را بررسی و صف چاپ را خالی کنید.'
              : '')
    ];
  });
}

List<ArinaCheck> _services() {
  final manager = _advapi.lookupFunction<
      IntPtr Function(Pointer<Utf16>, Pointer<Utf16>, Uint32),
      int Function(
          Pointer<Utf16>, Pointer<Utf16>, int)>('OpenSCManagerW');
  final open = _advapi.lookupFunction<
      IntPtr Function(IntPtr, Pointer<Utf16>, Uint32),
      int Function(int, Pointer<Utf16>, int)>('OpenServiceW');
  final query = _advapi.lookupFunction<
      Int32 Function(IntPtr, Pointer<Uint32>),
      int Function(int, Pointer<Uint32>)>('QueryServiceStatus');
  final close = _advapi.lookupFunction<Int32 Function(IntPtr),
      int Function(int)>('CloseServiceHandle');
  const names = {
    'Spooler': 'چاپ',
    'LanmanWorkstation': 'پوشه‌های شبکه',
    'Dnscache': 'DNS',
    'Dhcp': 'DHCP',
  };
  final stopped = <String>[];
  using((a) {
    final scm = manager(nullptr, nullptr, 1);
    if (scm == 0) return;
    names.forEach((id, label) {
      final h = open(scm, id.toNativeUtf16(allocator: a), 4);
      if (h == 0) return;
      final status = a<Uint32>(7);
      if (query(h, status) != 0 && (status + 1).value != 4) stopped.add(label);
      close(h);
    });
    close(scm);
  });
  return [
    ArinaCheck('سرویس‌های مهم',
        stopped.isEmpty ? 'همه در حال اجرا' : 'متوقف: ${stopped.join('، ')}',
        level: stopped.isEmpty ? ArinaLevel.ok : ArinaLevel.bad,
        hint: stopped.isEmpty ? '' : 'سیستم را Restart یا تیکت ثبت کنید.')
  ];
}

Future<List<ArinaCheck>> _networkDrives() async {
  final drives = _drives(4);
  if (drives.isEmpty) return const [];
  final down = <String>[];
  await Future.wait(drives.map((d) async {
    try {
      final ok = await Directory('$d\\')
          .exists()
          .timeout(const Duration(seconds: 4));
      if (!ok) down.add(d);
    } catch (_) {
      down.add(d);
    }
  }));
  return [
    ArinaCheck(
        'درایوهای شبکه',
        down.isEmpty
            ? '${drives.join(' ')} متصل'
            : 'قطع: ${down.join(' ')}',
        level: down.isEmpty ? ArinaLevel.ok : ArinaLevel.bad,
        hint: down.isEmpty ? '' : 'اتصال به شبکه‌ی شرکت را بررسی کنید.')
  ];
}

Future<List<ArinaCheck>> _battery() async {
  final fn = _kernel.lookupFunction<Int32 Function(Pointer<Uint8>),
      int Function(Pointer<Uint8>)>('GetSystemPowerStatus');
  return using((a) {
    final p = a<Uint8>(12);
    if (fn(p) == 0) return const <ArinaCheck>[];
    final flag = (p + 1).value, pct = (p + 2).value;
    if (flag & 128 != 0 || pct > 100) return const <ArinaCheck>[];
    final plugged = p.value == 1;
    return [
      ArinaCheck('باتری', '$pct٪ ${plugged ? '· به برق وصل است' : ''}',
          level: pct < 20 && !plugged ? ArinaLevel.warn : ArinaLevel.ok,
          ratio: pct / 100)
    ];
  });
}

Future<List<ArinaCheck>> _clock() async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
  try {
    final req = await client
        .headUrl(Uri.parse('https://www.microsoft.com'))
        .timeout(const Duration(seconds: 6));
    req.followRedirects = false;
    final resp = await req.close().timeout(const Duration(seconds: 6));
    final server = resp.headers.date;
    if (server == null) return const [];
    final off = DateTime.now().toUtc().difference(server).inSeconds.abs();
    final level = _over(off, 120, 300);
    return [
      ArinaCheck('ساعت سیستم',
          level == ArinaLevel.ok ? 'درست است' : '${off ~/ 60} دقیقه اختلاف',
          level: level,
          hint: level == ArinaLevel.ok ? '' : 'تاریخ و ساعت ویندوز را تنظیم کنید.')
    ];
  } finally {
    client.close(force: true);
  }
}

Future<List<ArinaCheck>> _specs() async {
  final cpu = _withKey<String>(
          _hklm,
          r'HARDWARE\DESCRIPTION\System\CentralProcessor\0',
          (k, a) => _regValue(k, 'ProcessorNameString', a)
              ?.cast<Utf16>()
              .toDartString()) ??
      '';
  final env = Platform.environment;
  return [
    ArinaCheck(
        'مشخصات دستگاه',
        'نام: ${Platform.localHostname}\nکاربر: ${env['USERNAME'] ?? ''}\n'
            '${cpu.trim()} (${Platform.numberOfProcessors} هسته‌ی منطقی)\n'
            'رم: ${_gb(_memory()[0])}',
        level: ArinaLevel.info)
  ];
}

List<ArinaCheckStep> arinaCheckSteps(
        {String serverHost = '', int serverPort = 21116}) =>
    [
      ArinaCheckStep('فضای دیسک', _diskSpace),
      ArinaCheckStep('فایل‌های اضافه', _junk),
      ArinaCheckStep('فایل‌های Outlook', _outlook),
      ArinaCheckStep('حافظه و پردازنده', _performance),
      ArinaCheckStep('روشن شدن و مدت کارکرد', _startup),
      ArinaCheckStep('امنیت و ویندوز', _windows),
      ArinaCheckStep('اینترنت و سرور',
          () => _internet(serverHost, serverPort)),
      ArinaCheckStep('مودم و گیت‌وی', () => Isolate.run(_gateway)),
      ArinaCheckStep('کارت شبکه', _adapters),
      ArinaCheckStep('پرینتر', () => Isolate.run(_printer)),
      ArinaCheckStep('سرویس‌ها', () async => _services()),
      ArinaCheckStep('درایوهای شبکه', _networkDrives),
      ArinaCheckStep('باتری', _battery),
      ArinaCheckStep('ساعت سیستم', _clock),
      ArinaCheckStep('مشخصات دستگاه', _specs),
    ];

/// Plain text for "copy report".
String arinaReportText(List<ArinaCheck> checks) {
  const mark = {
    ArinaLevel.ok: 'OK',
    ArinaLevel.info: '--',
    ArinaLevel.warn: '!',
    ArinaLevel.bad: 'X',
  };
  return [
    'گزارش سلامت سیستم - ${DateTime.now().toString().substring(0, 16)}',
    for (final c in checks)
      '[${mark[c.level]}] ${c.title}: ${c.value.replaceAll('\n', ' | ')}',
  ].join('\n');
}

// ------------------------------------------------------- installed software

const int _hkcu = -2147483647;
const _uninstall = r'Microsoft\Windows\CurrentVersion\Uninstall';

List<String> _subKeys(int root, String path) =>
    _withKey<List<String>>(root, path, (k, a) {
      final next = _advapi.lookupFunction<
          Int32 Function(IntPtr, Uint32, Pointer<Utf16>, Pointer<Uint32>,
              Pointer<Uint32>, Pointer<Utf16>, Pointer<Uint32>, Pointer<Void>),
          int Function(
              int,
              int,
              Pointer<Utf16>,
              Pointer<Uint32>,
              Pointer<Uint32>,
              Pointer<Utf16>,
              Pointer<Uint32>,
              Pointer<Void>)>('RegEnumKeyExW');
      final name = a<Uint16>(256).cast<Utf16>();
      final length = a<Uint32>();
      final out = <String>[];
      for (var i = 0; i < 4000; i++) {
        length.value = 256;
        if (next(k, i, name, length, nullptr, nullptr, nullptr, nullptr) != 0) {
          break;
        }
        out.add(name.toDartString(length: length.value));
      }
      return out;
    }) ??
    const [];

String _regString(int key, String name, Arena a) =>
    _regValue(key, name, a)?.cast<Utf16>().toDartString().trim() ?? '';

/// What "Apps & features" lists: updates and system components are left out.
List<Map<String, String>> arinaInstalledSoftware() {
  final found = <String, Map<String, String>>{};
  for (final source in [
    [_hklm, 'SOFTWARE\\$_uninstall'],
    [_hklm, 'SOFTWARE\\WOW6432Node\\$_uninstall'],
    [_hkcu, 'SOFTWARE\\$_uninstall'],
  ]) {
    final root = source[0] as int, path = source[1] as String;
    for (final sub in _subKeys(root, path)) {
      _withKey<bool>(root, '$path\\$sub', (k, a) {
        final name = _regString(k, 'DisplayName', a);
        final system =
            _regValue(k, 'SystemComponent', a)?.cast<Uint32>().value ?? 0;
        if (name.isEmpty ||
            system == 1 ||
            _regString(k, 'ParentKeyName', a).isNotEmpty) {
          return false;
        }
        final version = _regString(k, 'DisplayVersion', a);
        found['$name|$version'] = {
          'name': name,
          'version': version,
          'publisher': _regString(k, 'Publisher', a),
          'date': _regString(k, 'InstallDate', a),
        };
        return true;
      });
    }
  }
  return found.values.take(2000).toList();
}

/// For example "Windows 10 Pro 22H2 (build 19045.5011)".
String arinaWindowsVersion() =>
    _withKey<String>(_hklm, r'SOFTWARE\Microsoft\Windows NT\CurrentVersion',
        (k, a) {
      var product = _regString(k, 'ProductName', a);
      final build = _regString(k, 'CurrentBuild', a);
      // the registry still says Windows 10 on Windows 11
      if ((int.tryParse(build) ?? 0) >= 22000) {
        product = product.replaceFirst('Windows 10', 'Windows 11');
      }
      final ubr = _regValue(k, 'UBR', a)?.cast<Uint32>().value ?? 0;
      return '$product ${_regString(k, 'DisplayVersion', a)} (build $build.$ubr)';
    }) ??
    '';
