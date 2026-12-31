// Technician builds: the Safe Mode entry of the remote session's action menu.
// The customer's program picks the request up and restarts its own computer.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/models/platform_model.dart';

const _font = TextStyle(fontFamily: 'Vazirmatn', fontSize: 13);

/// Empty when the panel accepted the request, otherwise what went wrong.
Future<String> _request(String device) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
  try {
    final base = await bind.mainGetApiServer();
    final req =
        await client.postUrl(Uri.parse('$base/api/arinadesk/queue'));
    getHttpHeaders().forEach(req.headers.set);
    req.headers.contentType = ContentType.json;
    req.add(utf8.encode(jsonEncode({'action': 'safemode', 'device': device})));
    final res = await req.close().timeout(const Duration(seconds: 20));
    await res.drain();
    if (res.statusCode == 200) return '';
    return res.statusCode == 401 || res.statusCode == 403
        ? 'ابتدا با حساب مدیر پنل وارد شوید'
        : 'پنل درخواست را نپذیرفت (${res.statusCode})';
  } catch (_) {
    return 'ارتباط با پنل برقرار نشد';
  } finally {
    client.close(force: true);
  }
}

void arinaAskSafeMode(String device, OverlayDialogManager dialogs) {
  dialogs.show((setState, close, context) {
    Future<void> send() async {
      close();
      final error = await _request(device);
      showToast(error.isEmpty
          ? 'تا چند ثانیه دیگر پنجره‌ی تأیید دسترسی مدیر باز می‌شود'
          : error);
    }

    return CustomAlertDialog(
      title: const Text('ری‌استارت در حالت امن',
          textDirection: TextDirection.rtl, style: _font),
      content: const Text(
          'سیستم مشتری ری‌استارت می‌شود و در حالت امن با شبکه بالا می‌آید. پنجره‌ی UAC را تأیید کنید. رمز اتصال دوباره در صفحه‌ی Access پنل است و ۲ ساعت اعتبار دارد. ری‌استارت بعدی عادی است.',
          textDirection: TextDirection.rtl,
          style: _font),
      actions: [
        dialogButton('انصراف', onPressed: close, isOutline: true),
        dialogButton('ری‌استارت', onPressed: send),
      ],
    );
  });
}
