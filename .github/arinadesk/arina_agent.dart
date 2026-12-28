// Technician builds: the Arinet badge on the home page, the ticket queue and
// the customer list with a dossier of each device.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart' hide Dialog;
import 'package:flutter_hbb/common/widgets/login.dart' show loginDialog;
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:get/get.dart' show Obx;
import 'package:url_launcher/url_launcher.dart';

import 'arina_notes.dart';
import 'arina_ui_common.dart';
import 'jalali.dart';

const _teal = Color(0xFF0F9D8A);
const _navy = Color(0xFF14324F);

class _Queue {
  final List<Map<String, dynamic>> tickets;
  final String? error;
  final bool needsLogin;
  const _Queue(this.tickets, {this.error, this.needsLogin = false});
}

class _Reply {
  final Map<String, dynamic> json;
  final String? error;
  final bool needsLogin;
  const _Reply(this.json, {this.error, this.needsLogin = false});
}

Future<_Reply> _get([Map<String, String>? query]) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
  try {
    final base = await bind.mainGetApiServer();
    final uri = Uri.parse('$base/api/arinadesk/queue')
        .replace(queryParameters: query);
    final req = await client.getUrl(uri);
    getHttpHeaders().forEach(req.headers.set);
    final res = await req.close().timeout(const Duration(seconds: 30));
    final body = await res.transform(utf8.decoder).join();
    if (res.statusCode == 401) {
      return const _Reply({},
          error: 'برای دیدن اطلاعات، با حساب پنل وارد شوید', needsLogin: true);
    }
    if (res.statusCode == 403) {
      return const _Reply({}, error: 'این حساب دسترسی مدیر ندارد');
    }
    if (res.statusCode != 200) {
      return _Reply(const {}, error: 'سرور پاسخ نداد (${res.statusCode})');
    }
    return _Reply(jsonDecode(body) as Map<String, dynamic>);
  } catch (_) {
    return const _Reply({}, error: 'ارتباط با سرور برقرار نشد');
  } finally {
    client.close(force: true);
  }
}

List<Map<String, dynamic>> _maps(dynamic list) => [
      for (final e in (list as List? ?? const []))
        Map<String, dynamic>.from(e as Map)
    ];

Future<_Queue> _load() async {
  final r = await _get();
  if (r.error != null) {
    return _Queue(const [], error: r.error, needsLogin: r.needsLogin);
  }
  if (r.json['configured'] != true) {
    return const _Queue([], error: 'اتصال Zammad روی سرور تنظیم نشده است');
  }
  return _Queue(_maps(r.json['data']));
}

String _text(Map<String, dynamic> t, String key) => '${t[key] ?? ''}'.trim();

String _waiting(Map<String, dynamic> t) {
  final at = DateTime.tryParse(_text(t, 'created_at'));
  if (at == null) return '';
  final d = DateTime.now().difference(at);
  if (d.inMinutes < 60) return arinaFaDigits('${d.inMinutes} دقیقه');
  if (d.inHours < 24) return arinaFaDigits('${d.inHours} ساعت');
  return arinaFaDigits('${d.inDays} روز');
}

TextStyle _font(double size, {Color? color, bool bold = false}) => TextStyle(
    fontFamily: kArinaFont,
    fontSize: size,
    color: color,
    fontWeight: bold ? FontWeight.bold : null);

/// Left pane of the technician home page.
class ArinaAgentCard extends StatefulWidget {
  const ArinaAgentCard({Key? key}) : super(key: key);

  @override
  State<ArinaAgentCard> createState() => _ArinaAgentCardState();
}

class _ArinaAgentCardState extends State<ArinaAgentCard> {
  Timer? _timer;
  int? _count;

  @override
  void initState() {
    super.initState();
    startArinaNotePrompt();
    _refresh();
    _timer = Timer.periodic(const Duration(minutes: 1), (_) => _refresh());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _refresh() async {
    final q = await _load();
    if (mounted) {
      setState(() => _count = q.error == null ? q.tickets.length : null);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.fromLTRB(20, 8, 16, 12),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
            begin: Alignment.topRight,
            end: Alignment.bottomLeft,
            colors: [_teal, _navy]),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Directionality(
        textDirection: TextDirection.rtl,
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            const Icon(Icons.verified_user, size: 18, color: Colors.white),
            const SizedBox(width: 6),
            Expanded(
              // the signed-in technician, or the role until someone signs in
              child: Obx(() {
                final name = gFFI.userModel.displayNameOrUserName;
                return Text(name.isEmpty ? 'کارشناس آرینت' : name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: _font(13, color: Colors.white, bold: true));
              }),
            ),
          ]),
          const SizedBox(height: 8),
          Material(
            color: Colors.white,
            borderRadius: BorderRadius.circular(11),
            child: InkWell(
              borderRadius: BorderRadius.circular(11),
              onTap: () async {
                await arinaShowDialog<void>(
                    context, (_) => const _QueueDialog());
                _refresh();
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 9),
                child: Text(
                    _count == null
                        ? 'صف پشتیبانی'
                        : arinaFaDigits('صف پشتیبانی ($_count)'),
                    textAlign: TextAlign.center,
                    style: _font(12, color: _navy, bold: true)),
              ),
            ),
          ),
          const SizedBox(height: 6),
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
                foregroundColor: Colors.white,
                // the RustDesk theme would otherwise fill it white
                backgroundColor: Colors.transparent,
                side: const BorderSide(color: Colors.white54),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(11))),
            icon: const Icon(Icons.apartment, size: 15),
            label:
                Text('مشتری‌ها', style: _font(12, color: Colors.white)),
            onPressed: () => arinaShowDialog<void>(
                context, (_) => const _CustomersDialog()),
          ),
        ]),
      ),
    );
  }
}

class _QueueDialog extends StatefulWidget {
  const _QueueDialog();

  @override
  State<_QueueDialog> createState() => _QueueDialogState();
}

class _QueueDialogState extends State<_QueueDialog> {
  Timer? _timer;
  _Queue? _queue;
  String _search = '';

  @override
  void initState() {
    super.initState();
    _refresh();
    _timer = Timer.periodic(const Duration(seconds: 30), (_) => _refresh());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _refresh() async {
    final q = await _load();
    if (mounted) setState(() => _queue = q);
  }

  @override
  Widget build(BuildContext context) {
    final q = _queue;
    final needle = _search.trim().toLowerCase();
    final shown = q == null
        ? const <Map<String, dynamic>>[]
        : q.tickets
            .where((t) => ['title', 'organization', 'name', 'number', 'arinadesk']
                .any((k) => _text(t, k).toLowerCase().contains(needle)))
            .toList();
    final height =
        (MediaQuery.of(context).size.height - 190).clamp(200.0, 520.0);
    return AlertDialog(
      insetPadding: arinaDialogInset,
      titlePadding: arinaTitlePadding,
      contentPadding: arinaContentPadding,
      title: Row(children: [
        Expanded(
            child: Text('صف پشتیبانی', style: _font(16, bold: true))),
        IconButton(
            tooltip: 'به‌روزرسانی',
            icon: const Icon(Icons.refresh, size: 19),
            onPressed: _refresh),
        IconButton(
            tooltip: 'بستن',
            icon: const Icon(Icons.close, size: 19),
            onPressed: () => Navigator.of(context).pop()),
      ]),
      content: SizedBox(
        width: arinaDialogWidth(context, max: 620),
        height: height,
        child: Column(children: [
          TextField(
            style: _font(13),
            decoration: const InputDecoration(
                hintText: 'جستجوی شرکت، نام، عنوان یا شماره'),
            onChanged: (v) => setState(() => _search = v),
          ),
          const SizedBox(height: 10),
          Expanded(child: _body(context, q, shown)),
        ]),
      ),
    );
  }

  Widget _body(
      BuildContext context, _Queue? q, List<Map<String, dynamic>> shown) {
    if (q == null) {
      return const SingleChildScrollView(child: ArinaSkeleton());
    }
    if (q.error != null) {
      return Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(q.error!, textAlign: TextAlign.center, style: _font(13)),
          if (q.needsLogin) ...[
            const SizedBox(height: 12),
            ElevatedButton(
                onPressed: () async {
                  await loginDialog();
                  _refresh();
                },
                child: const Text('ورود')),
          ],
        ]),
      );
    }
    if (shown.isEmpty) {
      return Center(child: Text('تیکت بازی نیست', style: _font(13)));
    }
    return ListView.separated(
      itemCount: shown.length,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (context, i) => _ticket(context, shown[i]),
    );
  }

  Widget _ticket(BuildContext context, Map<String, dynamic> t) {
    final c = ArinaColors.of(context);
    final device = _text(t, 'arinadesk');
    final who = [
      _text(t, 'organization'),
      _text(t, 'name'),
      _text(t, 'phone'),
    ].where((s) => s.isNotEmpty).join(' · ');
    return ArinaCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(_text(t, 'title'),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: _font(13, bold: true)),
        const SizedBox(height: 4),
        Text(who, style: _font(11, color: c.muted)),
        Text(
            '${arinaStateFa(_text(t, 'state'))} · منتظر ${_waiting(t)} · '
            '${arinaFaDigits('#${_text(t, 'number')}')}',
            style: _font(11, color: c.muted)),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 6, children: [
          ElevatedButton.icon(
              icon: const Icon(Icons.desktop_windows, size: 15),
              label: const Text('اتصال'),
              onPressed:
                  device.isEmpty ? null : () => connect(context, device)),
          TextButton.icon(
              icon: const Icon(Icons.folder_open, size: 15),
              label: const Text('انتقال فایل'),
              onPressed: device.isEmpty
                  ? null
                  : () => connect(context, device, isFileTransfer: true)),
          TextButton.icon(
              icon: const Icon(Icons.open_in_new, size: 15),
              label: const Text('باز کردن تیکت'),
              onPressed: () {
                final url = Uri.tryParse(_text(t, 'url'));
                if (url != null) launchUrl(url);
              }),
        ]),
      ]),
    );
  }
}

/// Loading, error (with sign-in) or nothing when the data is there.
Widget? _state(_Reply? r, VoidCallback retry) {
  if (r == null) return const SingleChildScrollView(child: ArinaSkeleton());
  if (r.error == null) return null;
  return Center(
    child: Column(mainAxisSize: MainAxisSize.min, children: [
      Text(r.error!, textAlign: TextAlign.center, style: _font(13)),
      const SizedBox(height: 12),
      ElevatedButton(
          onPressed: () async {
            if (r.needsLogin) await loginDialog();
            retry();
          },
          child: Text(r.needsLogin ? 'ورود' : 'تلاش دوباره')),
    ]),
  );
}

Widget _window(BuildContext context, String title, Widget child) {
  final height =
      (MediaQuery.of(context).size.height - 190).clamp(200.0, 520.0);
  return AlertDialog(
    insetPadding: arinaDialogInset,
    titlePadding: arinaTitlePadding,
    contentPadding: arinaContentPadding,
    title: Row(children: [
      Expanded(
          child: Text(title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: _font(16, bold: true))),
      IconButton(
          tooltip: 'بستن',
          icon: const Icon(Icons.close, size: 19),
          onPressed: () => Navigator.of(context).pop()),
    ]),
    content: SizedBox(
        width: arinaDialogWidth(context, max: 620),
        height: height,
        child: child),
  );
}

class _CustomersDialog extends StatefulWidget {
  const _CustomersDialog();

  @override
  State<_CustomersDialog> createState() => _CustomersDialogState();
}

class _CustomersDialogState extends State<_CustomersDialog> {
  Timer? _timer;
  _Reply? _reply;
  String _search = '';

  @override
  void initState() {
    super.initState();
    _refresh();
    _timer = Timer.periodic(const Duration(seconds: 30), (_) => _refresh());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _refresh() async {
    final r = await _get({'view': 'devices'});
    if (mounted) setState(() => _reply = r);
  }

  @override
  Widget build(BuildContext context) {
    return _window(
        context, 'مشتری‌ها', _state(_reply, _refresh) ?? _list(context));
  }

  Widget _list(BuildContext context) {
    final needle = _search.trim().toLowerCase();
    final rows = <Widget>[];
    String? company;
    for (final d in _maps(_reply!.json['data'])) {
      if (!['company', 'host', 'user', 'device_id']
          .any((k) => _text(d, k).toLowerCase().contains(needle))) {
        continue;
      }
      if (_text(d, 'company') != company) {
        company = _text(d, 'company');
        rows.add(Padding(
          padding: const EdgeInsets.only(top: 6, bottom: 6),
          child: Text(company.isEmpty ? 'بدون شرکت' : company,
              style: _font(13, color: _teal, bold: true)),
        ));
      }
      rows.add(Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: _device(context, d)));
    }
    return Column(children: [
      TextField(
        style: _font(13),
        decoration: const InputDecoration(
            hintText: 'جستجوی شرکت، کامپیوتر، کاربر یا آیدی'),
        onChanged: (v) => setState(() => _search = v),
      ),
      const SizedBox(height: 8),
      Expanded(
          child: rows.isEmpty
              ? Center(child: Text('دستگاهی پیدا نشد', style: _font(13)))
              : ListView(children: rows)),
    ]);
  }

  Widget _device(BuildContext context, Map<String, dynamic> d) {
    final c = ArinaColors.of(context);
    final id = _text(d, 'device_id');
    final host = _text(d, 'host').isEmpty ? id : _text(d, 'host');
    final problems = (d['problems'] as num?)?.toInt() ?? 0;
    final warnings = (d['warnings'] as num?)?.toInt() ?? 0;
    final health = problems > 0
        ? arinaFaDigits('$problems مشکل')
        : warnings > 0
            ? arinaFaDigits('$warnings هشدار')
            : 'سالم';
    return ArinaCard(
      onTap: () => arinaShowDialog<void>(
          context, (_) => _DossierDialog(id: id, title: host)),
      child: Row(children: [
        Icon(Icons.circle,
            size: 10, color: d['online'] == true ? c.ok : c.line),
        const SizedBox(width: 8),
        Expanded(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(host, style: _font(13, bold: true)),
            Text('${_text(d, 'user')} · $health',
                style: _font(11,
                    color: problems > 0
                        ? c.bad
                        : warnings > 0
                            ? c.wait
                            : c.muted)),
          ]),
        ),
        IconButton(
            tooltip: 'اتصال',
            icon: const Icon(Icons.desktop_windows, size: 18),
            onPressed: () => connect(context, id)),
      ]),
    );
  }
}

class _DossierDialog extends StatefulWidget {
  final String id;
  final String title;
  const _DossierDialog({required this.id, required this.title});

  @override
  State<_DossierDialog> createState() => _DossierDialogState();
}

class _DossierDialogState extends State<_DossierDialog> {
  _Reply? _reply;
  String _search = '';

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    final r = await _get({'device': widget.id});
    if (mounted) setState(() => _reply = r);
  }

  @override
  Widget build(BuildContext context) {
    return _window(context, widget.title,
        _state(_reply, _refresh) ?? _content(context));
  }

  Widget _content(BuildContext context) {
    const results = {
      'done': 'حل شد',
      'follow_up': 'نیاز به پیگیری',
      'onsite': 'مراجعه حضوری',
    };
    final c = ArinaColors.of(context);
    final data = Map<String, dynamic>.from(_reply!.json['data'] as Map);
    final checks = _maps(data['checks']);
    final history = _maps(data['history']);
    final needle = _search.trim().toLowerCase();
    final apps = _maps(data['apps'])
        .where((a) => _text(a, 'name').toLowerCase().contains(needle))
        .toList();
    Widget head(String text) => Padding(
        padding: const EdgeInsets.only(top: 12, bottom: 6),
        child: Text(text, style: _font(13, color: _teal, bold: true)));
    Widget empty() => Text('اطلاعاتی ثبت نشده', style: _font(11, color: c.muted));
    Color level(String l) => l == 'bad'
        ? c.bad
        : l == 'warn'
            ? c.wait
            : c.ok;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Wrap(spacing: 8, runSpacing: 6, children: [
        ElevatedButton.icon(
            icon: const Icon(Icons.desktop_windows, size: 15),
            label: const Text('اتصال'),
            onPressed: () => connect(context, widget.id)),
        TextButton.icon(
            icon: const Icon(Icons.folder_open, size: 15),
            label: const Text('انتقال فایل'),
            onPressed: () =>
                connect(context, widget.id, isFileTransfer: true)),
      ]),
      Expanded(
        child: ListView(children: [
          head('وضعیت سیستم'),
          if (checks.isEmpty) empty(),
          for (final k in checks)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child:
                  Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Icon(Icons.circle, size: 9, color: level(_text(k, 'level'))),
                const SizedBox(width: 6),
                Expanded(
                    child: Text('${_text(k, 'title')}: ${_text(k, 'value')}',
                        style: _font(12))),
              ]),
            ),
          head('سابقه‌ی پشتیبانی'),
          if (history.isEmpty) empty(),
          for (final h in history)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child:
                  Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(
                    '${arinaJalaliDateTime(DateTime.tryParse(_text(h, 'started_at')))} · '
                    '${_text(h, 'technician')} · '
                    '${results[_text(h, 'result')] ?? ''}',
                    style: _font(11, color: c.muted)),
                Text(_text(h, 'body'), style: _font(12)),
              ]),
            ),
          head(arinaFaDigits('نرم‌افزارهای نصب‌شده (${apps.length})')),
          TextField(
            style: _font(12),
            decoration: const InputDecoration(hintText: 'جستجوی نرم‌افزار'),
            onChanged: (v) => setState(() => _search = v),
          ),
          const SizedBox(height: 6),
          for (final a in apps)
            Text('${_text(a, 'name')}  ${_text(a, 'version')}',
                textDirection: TextDirection.ltr, style: _font(11)),
        ]),
      ),
    ]);
  }
}
