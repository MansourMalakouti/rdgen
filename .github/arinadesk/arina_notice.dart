// Announcement bar above the home page buttons.
//
// Reads <API server>/arina/notice.json (no company address in the source):
//   {"items": [{"id": "1", "level": "info|warn|bad", "title": "...",
//               "text": "...", "until": "2027-01-10T12:00:00"}]}
// A file named arina_notice.json next to the settings file overrides the
// server, so the bar can be tried before the server side exists.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/models/platform_model.dart';

import 'arina_ui_common.dart';
import 'support_store.dart';

class _Notice {
  final String id;
  final String level;
  final String title;
  final String text;
  const _Notice(this.id, this.level, this.title, this.text);
}

Future<String> _fetch() async {
  final local = arinaDataFile(arinaAppName(), 'arina_notice.json');
  if (await local.exists()) return local.readAsString();
  final api = (await bind.mainGetApiServer()).trim();
  final base = Uri.tryParse(api);
  if (base == null || base.host.isEmpty || base.host.endsWith('rustdesk.com')) {
    return '';
  }
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
  try {
    final req = await client
        .getUrl(base.resolve('/arina/notice.json'))
        .timeout(const Duration(seconds: 8));
    final resp = await req.close().timeout(const Duration(seconds: 8));
    if (resp.statusCode != 200) return '';
    return await resp
        .transform(utf8.decoder)
        .join()
        .timeout(const Duration(seconds: 8));
  } finally {
    client.close(force: true);
  }
}

List<_Notice> _parse(String raw) {
  final out = <_Notice>[];
  if (raw.isEmpty) return out;
  // Notepad may add a byte order mark
  final j = jsonDecode(raw.replaceFirst('\uFEFF', ''));
  for (final n in (j['items'] as List)) {
    final until = DateTime.tryParse('${n['until'] ?? ''}');
    if (until != null && until.isBefore(DateTime.now())) continue;
    out.add(_Notice('${n['id']}', '${n['level'] ?? 'info'}',
        '${n['title'] ?? ''}', '${n['text'] ?? ''}'));
  }
  return out;
}

class ArinaNoticeBar extends StatefulWidget {
  /// Called when the height changes, so the window can be resized.
  final VoidCallback onChanged;
  const ArinaNoticeBar({Key? key, required this.onChanged}) : super(key: key);

  @override
  State<ArinaNoticeBar> createState() => _ArinaNoticeBarState();
}

class _ArinaNoticeBarState extends State<ArinaNoticeBar> {
  final Set<String> _closed = {};
  List<_Notice> _items = [];
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _load();
    _timer = Timer.periodic(const Duration(minutes: 1), (_) => _load());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final items = _parse(await _fetch());
      if (!mounted) return;
      setState(() => _items = items);
      _resize();
    } catch (_) {}
  }

  void _resize() {
    WidgetsBinding.instance.addPostFrameCallback((_) => widget.onChanged());
  }

  Widget _card(ArinaColors c, _Notice n) {
    final color =
        n.level == 'bad' ? c.bad : (n.level == 'warn' ? c.wait : c.accent);
    TextStyle style(double size, [FontWeight? weight]) => TextStyle(
        fontFamily: kArinaFont,
        fontSize: size,
        fontWeight: weight,
        color: color);
    return ArinaAppear(
      key: ValueKey(n.id),
      child: Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.fromLTRB(10, 9, 10, 9),
        decoration: BoxDecoration(
            color: color.withOpacity(0.13),
            borderRadius: BorderRadius.circular(14)),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.campaign_rounded, size: 20, color: color),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (n.title.isNotEmpty)
                    Text(n.title, style: style(12, FontWeight.bold)),
                  Text(n.text,
                      maxLines: 4,
                      overflow: TextOverflow.ellipsis,
                      style: style(11)),
                ],
              ),
            ),
            GestureDetector(
              onTap: () {
                setState(() => _closed.add(n.id));
                _resize();
              },
              child: Icon(Icons.close, size: 15, color: color),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = ArinaColors.of(context);
    final shown = _items.where((n) => !_closed.contains(n.id)).take(2);
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [for (final n in shown) _card(c, n)],
      ),
    );
  }
}
