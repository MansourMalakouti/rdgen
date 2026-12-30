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

/// Left pane button; it also watches for sessions passed to this technician.
class ArinaHandoverButton extends StatefulWidget {
  const ArinaHandoverButton({Key? key}) : super(key: key);

  @override
  State<ArinaHandoverButton> createState() => _ArinaHandoverButtonState();
}

class _ArinaHandoverButtonState extends State<ArinaHandoverButton> {
  Timer? _timer;
  final _seen = <int>{};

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

  Future<void> _poll() async {
    if (gFFI.userModel.userName.value.isEmpty) return;
    final team = await _team();
    if (team == null || !mounted) return;
    for (final h in _maps(team['incoming'])) {
      final id = (h['id'] as num).toInt();
      if (h['status'] != 'pending' || !_seen.add(id)) continue;
      await windowOnTop(null);
      if (!mounted) return;
      final yes = await arinaShowDialog<bool>(
          context,
          (context) => AlertDialog(
                title: Row(children: [
                  Icon(Icons.swap_horiz, color: MyTheme.accent),
                  const SizedBox(width: 8),
                  Text('تحویل نشست', style: _f(16, bold: true)),
                ]),
                content: Text(
                    '${h['from']} پشتیبانی «${h['host']}» (${h['company']}) را به شما می‌سپارد.'
                    '${'${h['note']}'.isEmpty ? '' : '\n\n${h['note']}'}',
                    style: _f(13)),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.of(context).pop(false),
                      child: Text('رد', style: _f(13))),
                  ElevatedButton(
                      onPressed: () => Navigator.of(context).pop(true),
                      child: Text('قبول و اتصال', style: _f(13))),
                ],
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
            builder: (context, update) => AlertDialog(
                  title: Text('تحویل به همکار', style: _f(16, bold: true)),
                  content: SizedBox(
                    width: arinaDialogWidth(context, max: 360),
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      DropdownButton<String>(
                          isExpanded: true,
                          value: device,
                          items: [
                            for (final d in busy)
                              DropdownMenuItem(
                                  value: '${d['device_id']}',
                                  child: Text(
                                      '${d['host']} · ${d['technician']}',
                                      style: _f(12)))
                          ],
                          onChanged: (v) => update(() => device = v!)),
                      DropdownButton<int>(
                          isExpanded: true,
                          value: to,
                          items: [
                            for (final u in colleagues)
                              DropdownMenuItem(
                                  value: (u['id'] as num).toInt(),
                                  child: Text('${u['name']}', style: _f(12)))
                          ],
                          onChanged: (v) => update(() => to = v!)),
                      TextField(
                          controller: note,
                          maxLines: 3,
                          maxLength: 500,
                          style: _f(12),
                          decoration: const InputDecoration(
                              hintText: 'چه شد و چه مانده؟')),
                    ]),
                  ),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.of(context).pop(false),
                        child: Text('انصراف', style: _f(13))),
                    ElevatedButton(
                        onPressed: () => Navigator.of(context).pop(true),
                        child: Text('ارسال', style: _f(13))),
                  ],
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
