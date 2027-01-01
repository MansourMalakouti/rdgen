// Technician builds: pass a running session to a colleague, and receive one.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart' hide Dialog;
import 'package:flutter_hbb/models/platform_model.dart';

import 'arina_ui_common.dart';

TextStyle _f(double size, {Color? color, bool bold = false}) => TextStyle(
    fontFamily: kArinaFont,
    fontSize: size,
    color: color,
    fontWeight: bold ? FontWeight.bold : null);

/// GET without a body, POST with one. Null when it failed.
Future<String?> _send([Map<String, Object>? body]) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
  try {
    final base = await bind.mainGetApiServer();
    final url = Uri.parse(
        '$base/api/arinadesk/queue${body == null ? '?view=team' : ''}');
    final req =
        body == null ? await client.getUrl(url) : await client.postUrl(url);
    getHttpHeaders().forEach(req.headers.set);
    if (body != null) {
      req.headers.contentType = ContentType.json;
      req.add(utf8.encode(jsonEncode(body)));
    }
    final res = await req.close().timeout(const Duration(seconds: 20));
    final text = await res.transform(utf8.decoder).join();
    return res.statusCode == 200 ? text : null;
  } catch (_) {
    return null;
  } finally {
    client.close(force: true);
  }
}

Future<Map<String, dynamic>?> _team() async {
  final text = await _send();
  if (text == null) return null;
  return Map<String, dynamic>.from(jsonDecode(text)['data'] as Map);
}

List<Map<String, dynamic>> _maps(dynamic list) => [
      for (final e in (list as List? ?? const []))
        Map<String, dynamic>.from(e as Map)
    ];

Widget _head(String text) => Padding(
    padding: const EdgeInsets.only(top: 6, bottom: 6),
    child: Text(text, style: _f(12, color: MyTheme.accent, bold: true)));

/// A selectable card with an icon, used for devices and colleagues.
Widget _choice(BuildContext context, IconData icon, String title,
    String subtitle, bool on, VoidCallback tap) {
  final c = ArinaColors.of(context);
  return Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: tap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: on ? MyTheme.accent.withOpacity(0.1) : null,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
              color: on ? MyTheme.accent : c.line, width: on ? 1.5 : 1),
        ),
        child: Row(children: [
          CircleAvatar(
              radius: 16,
              backgroundColor: MyTheme.accent.withOpacity(on ? 1 : 0.12),
              child: Icon(icon,
                  size: 17, color: on ? Colors.white : MyTheme.accent)),
          const SizedBox(width: 10),
          Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: _f(13, bold: true)),
              if (subtitle.isNotEmpty)
                Text(subtitle, style: _f(11, color: c.muted)),
            ]),
          ),
          if (on) Icon(Icons.check_circle, size: 18, color: MyTheme.accent),
        ]),
      ),
    ),
  );
}

/// Right-to-left dialog with a coloured header; pops true for [ok].
Widget _shell(BuildContext context, String title, String subtitle,
    List<Widget> children, String ok, String cancel) {
  return Directionality(
    textDirection: TextDirection.rtl,
    child: AlertDialog(
      titlePadding: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      title: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
            gradient: LinearGradient(colors: [
          MyTheme.accent,
          Color.lerp(MyTheme.accent, Colors.black, 0.35)!
        ])),
        child: Row(children: [
          const CircleAvatar(
              backgroundColor: Colors.white24,
              child: Icon(Icons.swap_horiz, color: Colors.white)),
          const SizedBox(width: 12),
          Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: _f(16, color: Colors.white, bold: true)),
              Text(subtitle, style: _f(11, color: Colors.white70)),
            ]),
          ),
        ]),
      ),
      content: SizedBox(
        width: arinaDialogWidth(context, max: 380),
        child: SingleChildScrollView(
          child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: children),
        ),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(cancel, style: _f(13))),
        ElevatedButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(ok, style: _f(13, color: Colors.white))),
      ],
    ),
  );
}

/// Left pane button; it also watches for sessions passed to this technician.
class ArinaHandoverButton extends StatefulWidget {
  const ArinaHandoverButton({Key? key}) : super(key: key);

  @override
  State<ArinaHandoverButton> createState() => _ArinaHandoverButtonState();
}

class _ArinaHandoverButtonState extends State<ArinaHandoverButton> {
  Timer? _timer;
  final _seen = <int>{};
  final _asked = <int, String>{}; // handovers sent and not answered: id, host

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 5), (_) => _poll());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  /// Tells the sender how the colleague answered, or that nobody did.
  void _report(List<Map<String, dynamic>> outgoing) {
    final waiting = <int>{};
    for (final h in outgoing) {
      final id = (h['id'] as num).toInt();
      if (h['status'] == 'pending') {
        waiting.add(id);
        _asked[id] = '${h['host']}';
      } else if (_asked.remove(id) != null) {
        _tell(h['status'] == 'accepted'
            ? 'همکار تحویل «${h['host']}» را قبول کرد و در حال اتصال است'
            : 'همکار تحویل «${h['host']}» را رد کرد');
      }
    }
    for (final id in _asked.keys.toList()) {
      if (!waiting.contains(id)) {
        _tell('تحویل «${_asked.remove(id)}» بی‌جواب ماند');
      }
    }
  }

  void _tell(String text) =>
      showToast(text, timeout: const Duration(seconds: 8));

  Future<void> _poll() async {
    if (gFFI.userModel.userName.value.isEmpty) return;
    final team = await _team();
    if (team == null || !mounted) return;
    _report(_maps(team['outgoing']));
    for (final h in _maps(team['incoming'])) {
      final id = (h['id'] as num).toInt();
      if (h['status'] != 'pending' || !_seen.add(id)) continue;
      await windowOnTop(null);
      if (!mounted) return;
      final yes = await arinaShowDialog<bool>(
          context,
          (context) => _shell(
                context,
                'تحویل نشست',
                '${h['from']} این پشتیبانی را به شما می‌سپارد',
                [
                  _choice(context, Icons.computer, '${h['host']}',
                      '${h['company']}', true, () {}),
                  if ('${h['note']}'.isNotEmpty)
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                          color: ArinaColors.of(context).wait.withOpacity(0.12),
                          borderRadius: BorderRadius.circular(12)),
                      child: Text('${h['note']}', style: _f(12)),
                    ),
                ],
                'قبول و اتصال',
                'رد',
              ));
      if (yes == null) continue;
      final sent =
          await _send({'action': yes ? 'accept' : 'decline', 'id': id});
      if (yes && sent != null) await _join(id, '${h['device']}');
    }
  }

  /// Waits for the customer's device to make the password, then connects.
  Future<void> _join(int id, String device) async {
    showToast('در حال آماده‌سازی اتصال…');
    for (var i = 0; i < 20; i++) {
      await Future.delayed(const Duration(seconds: 2));
      final team = await _team();
      for (final h in _maps(team?['incoming'])) {
        final password = '${h['password'] ?? ''}';
        if ((h['id'] as num).toInt() == id && password.isNotEmpty) {
          if (mounted) connect(context, device, password: password);
          return;
        }
      }
    }
    showToast('دستگاه مشتری پاسخ نداد (نسخه‌ی کلاینتش باید به‌روز باشد)');
  }

  Future<void> _start() async {
    final team = await _team();
    if (!mounted) return;
    if (team == null) {
      showToast('ابتدا با حساب پنل وارد شوید');
      return;
    }
    final busy = _maps(team['busy']);
    final colleagues = _maps(team['colleagues']);
    if (busy.isEmpty || colleagues.isEmpty) {
      showToast(busy.isEmpty
          ? 'الان هیچ دستگاهی در حال پشتیبانی نیست'
          : 'همکار دیگری در پنل تعریف نشده');
      return;
    }
    var device = '${busy.first['device_id']}';
    var to = (colleagues.first['id'] as num).toInt();
    final note = TextEditingController();
    final yes = await arinaShowDialog<bool>(
        context,
        (context) => StatefulBuilder(
            builder: (context, update) => _shell(
                  context,
                  'تحویل به همکار',
                  'دستگاه و همکار را انتخاب کنید',
                  [
                    _head('دستگاه در حال پشتیبانی'),
                    for (final d in busy)
                      _choice(
                          context,
                          Icons.computer,
                          '${d['host']}',
                          '${d['company']} · ${d['technician']}',
                          device == '${d['device_id']}',
                          () => update(() => device = '${d['device_id']}')),
                    _head('همکار'),
                    for (final u in colleagues)
                      _choice(
                          context,
                          Icons.person,
                          '${u['name']}',
                          '',
                          to == (u['id'] as num).toInt(),
                          () => update(() => to = (u['id'] as num).toInt())),
                    const SizedBox(height: 10),
                    TextField(
                        controller: note,
                        minLines: 2,
                        maxLines: 4,
                        maxLength: 500,
                        style: _f(12),
                        decoration: InputDecoration(
                            hintText: 'چه شد و چه مانده؟',
                            hintStyle: _f(12),
                            border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12)))),
                  ],
                  'ارسال',
                  'انصراف',
                )));
    if (yes != true) return;
    final sent = await _send(
        {'action': 'start', 'device': device, 'to': to, 'note': note.text});
    showToast(sent == null ? 'ارسال نشد' : 'برای همکار ارسال شد');
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 16, 12),
      child: OutlinedButton.icon(
        style: OutlinedButton.styleFrom(
            backgroundColor: Colors.transparent,
            foregroundColor: MyTheme.accent,
            side: BorderSide(color: MyTheme.accent.withOpacity(0.6)),
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(11))),
        icon: const Icon(Icons.swap_horiz, size: 17),
        label: Text('تحویل به همکار',
            textDirection: TextDirection.rtl,
            style: _f(12, color: MyTheme.accent)),
        onPressed: _start,
      ),
    );
  }
}
