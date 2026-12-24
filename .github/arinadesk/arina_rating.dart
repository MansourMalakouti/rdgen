// Asks the customer to rate a support session that lasted over two minutes.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/models/platform_model.dart';

import 'arina_ui_common.dart';

const int kArinaRateAfterMs = 2 * 60 * 1000;

Future<bool> _send(String peer, int stars, String reasons, String comment) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
  try {
    final base = await bind.mainGetApiServer();
    final req = await client.postUrl(Uri.parse('$base/api/arinadesk/rating'));
    req.headers.contentType = ContentType.json;
    req.add(utf8.encode(jsonEncode({
      'id': await bind.mainGetMyId(),
      'uuid': await bind.mainGetUuid(),
      'peer': peer,
      'stars': stars,
      'reasons': reasons,
      'comment': comment,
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

class ArinaRatingCard extends StatefulWidget {
  final String peerId;
  final VoidCallback onDone;
  const ArinaRatingCard({Key? key, required this.peerId, required this.onDone})
      : super(key: key);

  @override
  State<ArinaRatingCard> createState() => _ArinaRatingCardState();
}

class _ArinaRatingCardState extends State<ArinaRatingCard> {
  static const _reasons = ['مشکل حل نشد', 'دیر پاسخ داده شد', 'برخورد مناسب نبود'];
  static const _labels = ['خیلی ضعیف', 'ضعیف', 'متوسط', 'خوب', 'عالی'];
  final _comment = TextEditingController();
  final _picked = <String>{};
  int _stars = 0;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _comment.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final ok = await _send(widget.peerId, _stars,
        _stars <= 2 ? _picked.join('، ') : '', _comment.text.trim());
    if (!mounted) return;
    if (ok) {
      widget.onDone();
    } else {
      setState(() {
        _busy = false;
        _error = 'ارسال نشد، دوباره تلاش کنید';
      });
    }
  }

  TextStyle _text(Color color, [double size = 12]) =>
      TextStyle(fontFamily: kArinaFont, fontSize: size, color: color);

  @override
  Widget build(BuildContext context) {
    final c = ArinaColors.of(context);
    return Container(
      margin: const EdgeInsets.fromLTRB(14, 6, 14, 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
          color: c.accent.withOpacity(0.13),
          borderRadius: BorderRadius.circular(14)),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Text('به کیفیت کار کارشناس چه امتیازی می‌دهید؟',
            textAlign: TextAlign.center, style: _text(c.accent, 13)),
        Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          for (var i = 1; i <= 5; i++)
            IconButton(
              visualDensity: VisualDensity.compact,
              icon: Icon(i <= _stars ? Icons.star : Icons.star_border,
                  color: Colors.amber),
              onPressed: () => setState(() => _stars = i),
            ),
        ]),
        // same direction as the stars, so each label sits at its own end
        SizedBox(
          width: 200,
          child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('خیلی ضعیف', style: _text(c.accent, 10)),
                Text('عالی', style: _text(c.accent, 10)),
              ]),
        ),
        if (_stars > 0)
          Text(_labels[_stars - 1], style: _text(c.accent, 12)),
        if (_stars == 1 || _stars == 2)
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final r in _reasons)
              FilterChip(
                label: Text(r, style: _text(c.accent, 11)),
                selected: _picked.contains(r),
                onSelected: (v) =>
                    setState(() => v ? _picked.add(r) : _picked.remove(r)),
              ),
          ]),
        if (_stars > 0)
          TextField(
            controller: _comment,
            maxLength: 500,
            maxLines: 2,
            style: TextStyle(fontFamily: kArinaFont, fontSize: 12),
            decoration: const InputDecoration(hintText: 'توضیح (اختیاری)'),
          ),
        if (_error != null) Text(_error!, style: _text(c.bad, 11)),
        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          TextButton(
              onPressed: widget.onDone,
              child: Text('رد کردن', style: _text(c.accent, 11))),
          TextButton(
              onPressed: _stars == 0 || _busy ? null : _submit,
              child: Text('ثبت امتیاز', style: _text(c.accent))),
        ]),
      ]),
    );
  }
}
