// Announcement bar above the home page buttons: text cards or banners
// (GIF, PNG, JPG; 3:1, for example 720x240).
//
// Reads <API server>/arina/notice.json (no company address in the source):
//   {"items": [{"id": "1", "level": "info|warn|bad", "title": "...",
//               "text": "...", "until": "2027-01-10T12:00:00",
//               "image": "banner.gif"}]}
// "image" is a URL (relative to notice.json) or, for the local override, a
// file name in the same folder.
// A file named arina_notice.json next to the settings file overrides the
// server, so the bar can be tried before the server side exists.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/models/platform_model.dart';

import 'arina_ui_common.dart';
import 'support_store.dart';

class _Notice {
  final String id;
  final String level;
  final String title;
  final String text;
  final String image;
  Uint8List? banner;
  _Notice(this.id, this.level, this.title, this.text, this.image);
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
        '${n['title'] ?? ''}', '${n['text'] ?? ''}', '${n['image'] ?? ''}'));
  }
  return out;
}

const int _maxBanner = 4 * 1024 * 1024;

Future<Uint8List?> _banner(String image) async {
  if (await arinaDataFile(arinaAppName(), 'arina_notice.json').exists()) {
    // local test: only a plain file name next to the notice file
    final file =
        arinaDataFile(arinaAppName(), image.split(RegExp(r'[\\/]')).last);
    if (!await file.exists() || await file.length() > _maxBanner) return null;
    return file.readAsBytes();
  }
  final base = Uri.parse((await bind.mainGetApiServer()).trim());
  final url = base.resolve('/arina/').resolve(image);
  // another host must use HTTPS
  if (url.host != base.host && url.scheme != 'https') return null;
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
  try {
    final req = await client.getUrl(url).timeout(const Duration(seconds: 8));
    final resp = await req.close().timeout(const Duration(seconds: 8));
    if (resp.statusCode != 200) return null;
    final out = BytesBuilder();
    await for (final chunk in resp.timeout(const Duration(seconds: 20))) {
      out.add(chunk);
      if (out.length > _maxBanner) return null;
    }
    return out.takeBytes();
  } finally {
    client.close(force: true);
  }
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
  final Map<String, Uint8List> _banners = {};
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
      for (final n in items) {
        if (n.image.isEmpty) continue;
        final key = '${n.id}|${n.image}';
        try {
          final bytes = _banners[key] ?? await _banner(n.image);
          if (bytes != null) n.banner = _banners[key] = bytes;
        } catch (_) {}
      }
      if (!mounted) return;
      setState(() => _items = items);
      _resize();
    } catch (_) {}
  }

  void _resize() {
    WidgetsBinding.instance.addPostFrameCallback((_) => widget.onChanged());
  }

  Widget _close(_Notice n, Color color) {
    return GestureDetector(
      onTap: () {
        setState(() => _closed.add(n.id));
        _resize();
      },
      child: Icon(Icons.close, size: 15, color: color),
    );
  }

  Widget _image(_Notice n) {
    return ArinaAppear(
      key: ValueKey(n.id),
      child: Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(14),
          // fixed shape, so the window height is known before decoding
          child: AspectRatio(
            aspectRatio: 3,
            child: Stack(
              fit: StackFit.expand,
              children: [
                Image.memory(n.banner!,
                    fit: BoxFit.cover,
                    gaplessPlayback: true,
                    errorBuilder: (_, __, ___) => const SizedBox()),
                Positioned(
                  top: 5,
                  left: 5,
                  child: CircleAvatar(
                      radius: 10,
                      backgroundColor: Colors.black54,
                      child: _close(n, Colors.white)),
                ),
              ],
            ),
          ),
        ),
      ),
    );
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
            _close(n, color),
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
        children: [
          // without its picture a banner falls back to the text card
          for (final n in shown) n.banner != null ? _image(n) : _card(c, n)
        ],
      ),
    );
  }
}
