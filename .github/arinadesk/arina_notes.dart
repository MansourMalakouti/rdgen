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
  const font = TextStyle(fontFamily: kArinaFont, fontSize: 13);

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

    return CustomAlertDialog(
      title: Text('یادداشت پشتیبانی: $name',
          textDirection: TextDirection.rtl, style: font),
      content: Directionality(
        textDirection: TextDirection.rtl,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Wrap(spacing: 6, children: [
            for (final r in results.entries)
              ChoiceChip(
                label: Text(r.value, style: font),
                selected: result == r.key,
                onSelected: (_) => setState(() => result = r.key),
              ),
          ]),
          const SizedBox(height: 10),
          TextField(
            controller: text,
            autofocus: true,
            minLines: 3,
            maxLines: 6,
            maxLength: 2000,
            style: font,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
                hintText: 'چه کاری انجام شد؟', border: OutlineInputBorder()),
          ),
          if (error != null)
            Text(error!, style: font.copyWith(color: Colors.red)),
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
