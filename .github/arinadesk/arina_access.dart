// The customer can let a technician in without "accept" for a limited time.
// The service checks the expiry on every login, so it holds after a restart.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/models/platform_model.dart';

import 'arina_ui_common.dart';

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
            if (_error != null)
              Text(_error!,
                  textAlign: TextAlign.center,
                  textDirection: TextDirection.rtl,
                  style: _text(c.bad, 11)),
          ]),
    );
  }
}
