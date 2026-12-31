// The customer can let a technician in without "accept" for a limited time.
// The service checks the expiry on every login, so it holds after a restart.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/models/platform_model.dart';

import 'arina_ui_common.dart';
import 'support_store.dart';

const _kGrant = 'arina-grant';

DateTime? _grantUntil() {
  final parts = bind.mainGetOptionSync(key: _kGrant).split('|');
  final ms = int.tryParse(parts.first);
  if (parts.length != 2 || ms == null) return null;
  final until = DateTime.fromMillisecondsSinceEpoch(ms);
  return until.isAfter(DateTime.now()) ? until : null;
}

String _newPassword() {
  const chars = 'abcdefghijkmnpqrstuvwxyz23456789';
  final random = Random.secure();
  return List.generate(12, (_) => chars[random.nextInt(chars.length)]).join();
}

/// [until] null revokes.
Future<bool> _tellPanel(String password, DateTime? until) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
  try {
    final base = await bind.mainGetApiServer();
    final req = await client.postUrl(Uri.parse('$base/api/arinadesk/access'));
    req.headers.contentType = ContentType.json;
    req.add(utf8.encode(jsonEncode({
      'id': await bind.mainGetMyId(),
      'uuid': await bind.mainGetUuid(),
      'password': password,
      'seconds':
          until == null ? 0 : until.difference(DateTime.now()).inSeconds,
    })));
    final res = await req.close().timeout(const Duration(seconds: 15));
    await res.drain();
    return res.statusCode == 200;
  } catch (_) {
    return false;
  } finally {
    client.close(force: true);
  }
}

// ---------------------------------------------------------------- handover
// A technician who is connected may pass the session to a colleague. Only
// while someone is connected, this device makes a two minute password for the
// colleague and removes it again once a second technician is in.

/// The technicians connected now, as the connection manager last wrote them.
Set<String> _connected() {
  try {
    final j = jsonDecode(arinaDataFile(arinaAppName(), 'arina_session.json')
        .readAsStringSync());
    if (DateTime.now().millisecondsSinceEpoch - (j['ts'] as int) > 4000) {
      return {};
    }
    return {for (final c in j['clients'] as List) '${c['peerId']}'};
  } catch (_) {
    return {};
  }
}

/// Returns whether a colleague is waiting; with [password] also hands it over.
Future<bool> _handover(String password) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
  try {
    final base = await bind.mainGetApiServer();
    final req = await client.postUrl(Uri.parse('$base/api/arinadesk/access'));
    req.headers.contentType = ContentType.json;
    req.add(utf8.encode(jsonEncode({
      'id': await bind.mainGetMyId(),
      'uuid': await bind.mainGetUuid(),
      'handover': true,
      'password': password,
    })));
    final res = await req.close().timeout(const Duration(seconds: 15));
    final body = await res.transform(utf8.decoder).join();
    return res.statusCode == 200 && jsonDecode(body)['wanted'] == true;
  } catch (_) {
    return false;
  } finally {
    client.close(force: true);
  }
}

bool _watching = false;

void _watchHandover() {
  if (_watching) return;
  _watching = true;
  var busy = false;
  String? issued; // the grant value this watcher set
  var before = <String>{};
  Timer.periodic(const Duration(seconds: 4), (_) async {
    if (busy) return;
    busy = true;
    try {
      final now = _connected();
      if (issued != null) {
        final joined = now.difference(before).isNotEmpty;
        if (joined || _grantUntil() == null) {
          if (bind.mainGetOptionSync(key: _kGrant) == issued) {
            await bind.mainSetOption(key: _kGrant, value: '');
          }
          issued = null;
        }
      } else if (now.isNotEmpty && await _handover('')) {
        before = now;
        if (_grantUntil() != null) {
          // the customer's own grant is running: use it and leave it alone
          await _handover(
              bind.mainGetOptionSync(key: _kGrant).split('|').last);
        } else {
          final password = _newPassword();
          final until = DateTime.now().add(const Duration(minutes: 2));
          issued = '${until.millisecondsSinceEpoch}|$password';
          await bind.mainSetOption(key: _kGrant, value: issued!);
          await _handover(password);
        }
      }
    } finally {
      busy = false;
    }
  });
}

// ---------------------------------------------------------------- safe mode
// Restarts once into Safe Mode with Networking with this program's service
// running. A helper service clears the flag during that boot, so the restart
// after it is a normal one. Windows asks for administrator rights first.

const _safeModeScript = r'''
$svc = '__SERVICE__'
function ok { if ($LASTEXITCODE -ne 0) { throw 'failed' } }
try {
  Get-Service $svc -ErrorAction Stop | Out-Null
  foreach ($k in $svc, 'ArinaSafeRevert') {
    reg.exe add "HKLM\SYSTEM\CurrentControlSet\Control\SafeBoot\Network\$k" /ve /d Service /f; ok
  }
  sc.exe delete ArinaSafeRevert
  $bin = "$env:SystemRoot\System32\cmd.exe /c bcdedit /deletevalue {current} safeboot & sc delete ArinaSafeRevert"
  sc.exe create ArinaSafeRevert start= auto binPath= $bin; ok
  bcdedit.exe /set '{current}' safeboot network; ok
  shutdown.exe /r /t 15
} catch {
  bcdedit.exe /deletevalue '{current}' safeboot
  sc.exe delete ArinaSafeRevert
  Read-Host 'Failed, nothing will be restarted'
}
''';

/// False when the elevation was refused or PowerShell could not start.
Future<bool> _restartInSafeMode() async {
  final script = _safeModeScript.replaceAll(
      '__SERVICE__', arinaAppName().replaceAll("'", "''"));
  // -EncodedCommand takes UTF-16LE, and nothing has to be written to disk
  final encoded = base64Encode([
    for (final unit in script.codeUnits) ...[unit & 0xff, unit >> 8]
  ]);
  try {
    final result = await Process.run('powershell', [
      '-NoProfile',
      '-Command',
      "\$ErrorActionPreference='Stop'; Start-Process powershell -Verb RunAs "
          "-ArgumentList '-NoProfile','-EncodedCommand','$encoded'"
    ]);
    return result.exitCode == 0;
  } catch (_) {
    return false;
  }
}

class ArinaAccessCard extends StatefulWidget {
  final VoidCallback onChanged;
  const ArinaAccessCard({Key? key, required this.onChanged}) : super(key: key);

  @override
  State<ArinaAccessCard> createState() => _ArinaAccessCardState();
}

class _ArinaAccessCardState extends State<ArinaAccessCard> {
  Timer? _timer;
  DateTime? _until;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _watchHandover();
    _until = _grantUntil();
    _timer = Timer.periodic(const Duration(seconds: 20), (_) => _refresh());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _refresh() {
    if (!mounted) return;
    setState(() => _until = _grantUntil());
    WidgetsBinding.instance.addPostFrameCallback((_) => widget.onChanged());
  }

  Future<void> _grant(int minutes) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final password = _newPassword();
    final until = DateTime.now().add(Duration(minutes: minutes));
    final sent = await _tellPanel(password, until);
    if (sent) {
      await bind.mainSetOption(
          key: _kGrant,
          value: '${until.millisecondsSinceEpoch}|$password');
    }
    if (!mounted) return;
    _busy = false;
    _error = sent ? null : 'ارتباط با پشتیبانی برقرار نشد';
    _refresh();
  }

  Future<void> _revoke() async {
    // locally first: access ends even if the panel cannot be reached
    await bind.mainSetOption(key: _kGrant, value: '');
    _refresh();
    await _tellPanel('', null);
  }

  TextStyle _text(Color color, [double size = 12]) =>
      TextStyle(fontFamily: kArinaFont, fontSize: size, color: color);

  Future<void> _pick() async {
    final box = context.findRenderObject() as RenderBox;
    final at = box.localToGlobal(Offset.zero);
    final minutes = await showMenu<int>(
        context: context,
        position: RelativeRect.fromLTRB(at.dx, at.dy - 290, at.dx, 0),
        constraints: BoxConstraints(minWidth: box.size.width),
        items: [
          for (final d in const [15, 30, 60, 120, 240, 480])
            PopupMenuItem(
                value: d,
                height: 40,
                child: Center(
                    child: Text(d < 60 ? '$d دقیقه' : '${d ~/ 60} ساعت',
                        textDirection: TextDirection.rtl,
                        style: const TextStyle(
                            fontFamily: kArinaFont, fontSize: 13)))),
        ]);
    if (minutes != null && mounted) await _grant(minutes);
  }

  Future<void> _safeMode() async {
    const font = TextStyle(fontFamily: kArinaFont, fontSize: 13);
    final yes = await arinaShowDialog<bool>(
        context,
        (context) => AlertDialog(
              title: const Text('ری‌استارت در حالت امن', style: font),
              content: const Text(
                  'فقط با راهنمایی کارشناس. سیستم ری‌استارت می‌شود، در حالت امن بالا می‌آید و کارشناس تا ۲ ساعت بدون تأیید می‌تواند وصل شود. ری‌استارت بعدی عادی است. فایل‌های باز را ذخیره کنید.',
                  style: font),
              actions: [
                TextButton(
                    onPressed: () => Navigator.of(context).pop(false),
                    child: const Text('انصراف', style: font)),
                TextButton(
                    onPressed: () => Navigator.of(context).pop(true),
                    child: const Text('ری‌استارت', style: font)),
              ],
            ));
    if (yes != true || !mounted) return;
    // without a grant nobody could get in: nobody is there to click accept
    await _grant(120);
    if (!mounted || _error != null) return;
    if (!await _restartInSafeMode() && mounted) {
      setState(() => _error = 'اجرا نشد (دسترسی مدیر تأیید نشد)');
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = ArinaColors.of(context);
    final until = _until;
    String two(int n) => n.toString().padLeft(2, '0');
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (until == null)
              ArinaToolButton(
                  icon: Icons.lock_clock,
                  label: 'دسترسی بدون تأیید',
                  onPressed: () {
                    if (!_busy) _pick();
                  })
            else
              Container(
                padding: const EdgeInsets.fromLTRB(12, 6, 6, 6),
                decoration: BoxDecoration(
                    color: c.wait.withOpacity(0.14),
                    borderRadius: BorderRadius.circular(12)),
                child: Directionality(
                  textDirection: TextDirection.rtl,
                  child: Row(children: [
                    Icon(Icons.lock_open, size: 18, color: c.wait),
                    const SizedBox(width: 8),
                    Expanded(
                        child: Text(
                            'دسترسی آزاد تا ${two(until.hour)}:${two(until.minute)}',
                            style: _text(c.wait))),
                    TextButton(
                        onPressed: _revoke,
                        child: Text('لغو', style: _text(c.bad))),
                  ]),
                ),
              ),
            TextButton.icon(
              icon: Icon(Icons.health_and_safety, size: 14, color: c.muted),
              label: Text('ری‌استارت در حالت امن',
                  textDirection: TextDirection.rtl, style: _text(c.muted, 11)),
              onPressed: _busy ? null : _safeMode,
            ),
            if (_error != null)
              Text(_error!,
                  textAlign: TextAlign.center,
                  textDirection: TextDirection.rtl,
                  style: _text(c.bad, 11)),
          ]),
    );
  }
}
