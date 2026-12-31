// Technician builds: ask for a short note after a finished connection.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart' hide Dialog;
import 'package:flutter_hbb/models/platform_model.dart';

import 'arina_ui_common.dart';

bool _started = false;
bool _open = false;

/// "Not finished yet" puts a session off; forgotten when the program restarts.
final _snoozed = <int, DateTime>{};

/// Looks every 30 seconds whether a connection of this computer needs a note.
void startArinaNotePrompt() {
  if (_started) return;
  _started = true;
  Timer.periodic(const Duration(seconds: 30), (_) => _check());
}

Future<Map<String, dynamic>?> _post(
    String path, Map<String, dynamic> data) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
  try {
    final base = await bind.mainGetApiServer();
    final req = await client.postUrl(Uri.parse('$base/api/arinadesk/$path'));
    req.headers.contentType = ContentType.json;
    req.add(utf8.encode(jsonEncode({
      'id': await bind.mainGetMyId(),
      'uuid': await bind.mainGetUuid(),
      ...data,
    })));
    final res = await req.close().timeout(const Duration(seconds: 30));
    final body = await res.transform(utf8.decoder).join();
    if (res.statusCode != 200) return null;
    return jsonDecode(body) as Map<String, dynamic>;
  } catch (_) {
    return null;
  } finally {
    client.close(force: true);
  }
}

Future<void> _check() async {
  if (_open) return;
  final pending = await _post('note/pending', {});
  if (_open || pending == null || pending['audit_id'] == null) return;
  final later = _snoozed[(pending['audit_id'] as num).toInt()];
  if (later != null && DateTime.now().isBefore(later)) return;
  _open = true;
  try {
    await windowOnTop(null);
    await _ask(pending);
  } finally {
    _open = false;
  }
}

Future<void> _ask(Map<String, dynamic> pending) async {
  const results = {
    'done': 'حل شد',
    'follow_up': 'نیاز به پیگیری',
    'onsite': 'مراجعه حضوری',
  };
  final text = TextEditingController();
  var result = 'done';
  var busy = false;
  String? error;
  final host = '${pending['host'] ?? ''}';
  final name = host.isEmpty ? '${pending['device']}' : host;
  final company = '${pending['company'] ?? ''}';
  final minutes = (((pending['seconds'] as num?) ?? 0) / 60).ceil();
  const font = TextStyle(fontFamily: kArinaFont, fontSize: 13);
  const icons = {
    'done': Icons.check_circle,
    'follow_up': Icons.schedule,
    'onsite': Icons.directions_car,
  };

  await gFFI.dialogManager.show((setState, close, context) {
    Future<void> send(String value) async {
      setState(() {
        busy = true;
        error = null;
      });
      final sent = await _post('note', {
        'audit_id': pending['audit_id'],
        'result': value,
        'body': value == 'skipped' ? '' : text.text,
      });
      if (sent == null) {
        setState(() {
          busy = false;
          error = 'ارسال نشد، دوباره تلاش کنید';
        });
        return;
      }
      close();
      final ticket = '${sent['ticket'] ?? ''}';
      if (ticket.isNotEmpty) showToast('در تیکت $ticket ثبت شد');
    }

    Widget chip(IconData icon, String label) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(
              color: Colors.white24, borderRadius: BorderRadius.circular(12)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, size: 12, color: Colors.white),
            const SizedBox(width: 4),
            Text(label, style: font.copyWith(fontSize: 11, color: Colors.white)),
          ]),
        );

    Widget option(String key, String label) {
      final on = result == key;
      return Expanded(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 3),
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => setState(() => result = key),
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: 10),
              decoration: BoxDecoration(
                color: MyTheme.accent.withOpacity(on ? 1 : 0.07),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(children: [
                Icon(icons[key],
                    size: 22, color: on ? Colors.white : MyTheme.accent),
                const SizedBox(height: 4),
                Text(label,
                    style: font.copyWith(
                        fontSize: 11,
                        color: on ? Colors.white : MyTheme.accent)),
              ]),
            ),
          ),
        ),
      );
    }

    return CustomAlertDialog(
      title: Directionality(
        textDirection: TextDirection.rtl,
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              gradient: LinearGradient(colors: [
                MyTheme.accent,
                Color.lerp(MyTheme.accent, Colors.black, 0.35)!
              ])),
          child: Row(children: [
            const CircleAvatar(
                radius: 22,
                backgroundColor: Colors.white,
                child: Icon(Icons.computer, color: Colors.black54)),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(name,
                        style: font.copyWith(
                            fontSize: 17,
                            fontWeight: FontWeight.bold,
                            color: Colors.white)),
                    const SizedBox(height: 4),
                    Wrap(spacing: 6, runSpacing: 4, children: [
                      if (company.isNotEmpty) chip(Icons.apartment, company),
                      if (minutes > 0)
                        chip(Icons.timer, '$minutes دقیقه پشتیبانی'),
                      chip(Icons.tag, '${pending['device']}'),
                    ]),
                  ]),
            ),
          ]),
        ),
      ),
      content: Directionality(
        textDirection: TextDirection.rtl,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Row(children: [
            for (final r in results.entries) option(r.key, r.value),
          ]),
          const SizedBox(height: 12),
          TextField(
            controller: text,
            autofocus: true,
            minLines: 3,
            maxLines: 6,
            maxLength: 2000,
            style: font,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
                hintText: 'چه کاری انجام شد؟',
                hintStyle: font,
                border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12))),
          ),
          if (error != null)
            Text(error!, style: font.copyWith(color: Colors.red)),
          TextButton.icon(
            icon: const Icon(Icons.snooze, size: 16),
            label: const Text('هنوز تموم نشده (۳۰ دقیقه دیگه بپرس)', style: font),
            onPressed: busy
                ? null
                : () {
                    _snoozed[(pending['audit_id'] as num).toInt()] =
                        DateTime.now().add(const Duration(minutes: 30));
                    close();
                  },
          ),
        ]),
      ),
      actions: [
        dialogButton('رد کردن',
            onPressed: busy ? null : () => send('skipped'), isOutline: true),
        dialogButton('ثبت',
            onPressed:
                busy || text.text.trim().isEmpty ? null : () => send(result)),
      ],
    );
  });
}
