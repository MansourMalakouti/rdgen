// Technician builds: the right side of the home page, customers first.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart' hide Dialog;
import 'package:flutter_hbb/common/widgets/login.dart' show loginDialog;
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:get/get.dart' show ever, Worker;
import 'package:url_launcher/url_launcher.dart';

import 'arina_ui_common.dart';
import 'jalali.dart';

TextStyle _f(double size, {Color? color, bool bold = false}) => TextStyle(
    fontFamily: kArinaFont,
    fontSize: size,
    color: color,
    fontWeight: bold ? FontWeight.bold : null);

int _n(dynamic v) => (v as num?)?.toInt() ?? 0;

class ArinaTechHome extends StatefulWidget {
  /// The original RustDesk page: ID box, recent sessions and address book.
  final Widget connectPage;
  const ArinaTechHome({Key? key, required this.connectPage}) : super(key: key);

  @override
  State<ArinaTechHome> createState() => _ArinaTechHomeState();
}

class _ArinaTechHomeState extends State<ArinaTechHome> {
  Timer? _timer;
  Worker? _signIn;
  List<Map<String, dynamic>>? _devices;
  String? _error;
  bool _needsLogin = false;
  int _tab = 0;
  String _search = '';
  String _filter = 'all';

  @override
  void initState() {
    super.initState();
    _refresh();
    _timer = Timer.periodic(const Duration(seconds: 30), (_) => _refresh());
    _signIn = ever(gFFI.userModel.userName, (_) => _refresh());
  }

  @override
  void dispose() {
    _timer?.cancel();
    _signIn?.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    List<Map<String, dynamic>>? devices;
    String? error;
    var needsLogin = false;
    try {
      final base = await bind.mainGetApiServer();
      final req = await client
          .getUrl(Uri.parse('$base/api/arinadesk/queue?view=devices'));
      getHttpHeaders().forEach(req.headers.set);
      final res = await req.close().timeout(const Duration(seconds: 30));
      final body = await res.transform(utf8.decoder).join();
      if (res.statusCode == 200) {
        devices = [
          for (final e in (jsonDecode(body)['data'] as List? ?? const []))
            Map<String, dynamic>.from(e as Map)
        ];
      } else if (res.statusCode == 401) {
        needsLogin = true;
      } else {
        error = res.statusCode == 403
            ? 'این حساب دسترسی مدیر ندارد'
            : 'سرور پاسخ نداد (${res.statusCode})';
      }
    } catch (_) {
      error = 'ارتباط با سرور برقرار نشد';
    } finally {
      client.close(force: true);
    }
    if (!mounted) return;
    setState(() {
      // keep the last list through a short network problem
      if (devices != null || needsLogin) _devices = devices;
      _error = error;
      _needsLogin = needsLogin;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Column(children: [
      Directionality(
        textDirection: TextDirection.rtl,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Row(children: [
            _tabButton(0, Icons.apartment, 'مشتری‌ها'),
            const SizedBox(width: 8),
            _tabButton(1, Icons.link, 'اتصال و دفترچه'),
          ]),
        ),
      ),
      Expanded(
        // both stay alive, so typed IDs and the search survive a tab change
        child: IndexedStack(index: _tab, children: [
          Directionality(
              textDirection: TextDirection.rtl, child: _customers(context)),
          widget.connectPage,
        ]),
      ),
    ]);
  }

  Widget _tabButton(int tab, IconData icon, String label) {
    final on = _tab == tab;
    return Material(
      color: on ? MyTheme.accent : MyTheme.accent.withOpacity(0.1),
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: () => setState(() => _tab = tab),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Row(children: [
            Icon(icon, size: 16, color: on ? Colors.white : MyTheme.accent),
            const SizedBox(width: 6),
            Text(label,
                style: _f(12,
                    color: on ? Colors.white : MyTheme.accent, bold: true)),
          ]),
        ),
      ),
    );
  }

  Widget _message(IconData icon, String text, String button, VoidCallback go) {
    return Center(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        CircleAvatar(
            radius: 36,
            backgroundColor: MyTheme.accent.withOpacity(0.12),
            child: Icon(icon, size: 34, color: MyTheme.accent)),
        const SizedBox(height: 14),
        Text(text, textAlign: TextAlign.center, style: _f(14, bold: true)),
        const SizedBox(height: 14),
        ElevatedButton(onPressed: go, child: Text(button, style: _f(13))),
      ]),
    );
  }

  Widget _customers(BuildContext context) {
    if (_needsLogin) {
      return _message(Icons.lock_outline, 'ورود کارشناسان پشتیبانی',
          'ورود به حساب', () async {
        await loginDialog();
        _refresh();
      });
    }
    final all = _devices;
    if (all == null) {
      return _error == null
          ? const Center(child: CircularProgressIndicator())
          : _message(Icons.cloud_off, _error!, 'تلاش دوباره', _refresh);
    }
    final needle = _search.trim().toLowerCase();
    final shown = all.where((d) {
      if (_filter == 'online' && d['online'] != true) return false;
      if (_filter == 'problem' && _n(d['problems']) == 0) return false;
      return ['company', 'host', 'user', 'device_id']
          .any((k) => '${d[k] ?? ''}'.toLowerCase().contains(needle));
    }).toList();
    final c = ArinaColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          _stat('all', 'همه‌ی دستگاه‌ها', all.length, MyTheme.accent),
          const SizedBox(width: 8),
          _stat('online', 'آنلاین',
              all.where((d) => d['online'] == true).length, c.ok),
          const SizedBox(width: 8),
          _stat('problem', 'دارای مشکل',
              all.where((d) => _n(d['problems']) > 0).length, c.bad),
        ]),
        const SizedBox(height: 10),
        TextField(
          style: _f(13),
          decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search, size: 18),
              hintText: 'جستجوی شرکت، کامپیوتر، کاربر یا آیدی'),
          onChanged: (v) => setState(() => _search = v),
        ),
        if (_error != null)
          Text(_error!, style: _f(11, color: c.bad)),
        const SizedBox(height: 10),
        Expanded(
          child: shown.isEmpty
              ? Center(child: Text('دستگاهی پیدا نشد', style: _f(13)))
              : LayoutBuilder(builder: (context, box) {
                  final columns = (box.maxWidth / 260).floor().clamp(1, 4);
                  final width =
                      (box.maxWidth - (columns - 1) * 10) / columns;
                  return SingleChildScrollView(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Wrap(spacing: 10, runSpacing: 10, children: [
                      for (final d in shown)
                        SizedBox(width: width, child: _card(context, d)),
                    ]),
                  );
                }),
        ),
      ]),
    );
  }

  Widget _stat(String filter, String label, int value, Color color) {
    final on = _filter == filter;
    return Expanded(
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => setState(() => _filter = filter),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            color: color.withOpacity(on ? 0.16 : 0.06),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: on ? color : Colors.transparent),
          ),
          child: Column(children: [
            Text(arinaFaDigits('$value'),
                style: _f(18, color: color, bold: true)),
            Text(label, style: _f(11)),
          ]),
        ),
      ),
    );
  }

  Widget _card(BuildContext context, Map<String, dynamic> d) {
    final c = ArinaColors.of(context);
    final id = '${d['device_id'] ?? ''}';
    final host = '${d['host'] ?? ''}'.isEmpty ? id : '${d['host']}';
    final company = '${d['company'] ?? ''}';
    final problems = _n(d['problems']);
    final warnings = _n(d['warnings']);
    final color = problems > 0
        ? c.bad
        : warnings > 0
            ? c.wait
            : c.ok;
    final health = problems > 0
        ? arinaFaDigits('$problems مشکل')
        : warnings > 0
            ? arinaFaDigits('$warnings هشدار')
            : 'سالم';
    return ArinaCard(
      onTap: () => arinaShowDialog<void>(context, (_) => _Dossier(device: d)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Icon(Icons.computer,
              size: 26, color: d['online'] == true ? MyTheme.accent : c.muted),
          const SizedBox(width: 8),
          Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(host,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: _f(13, bold: true)),
              Text(company.isEmpty ? 'بدون شرکت' : company,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: _f(11, color: c.muted)),
            ]),
          ),
          Text(d['online'] == true ? 'آنلاین' : 'خاموش',
              style: _f(11, color: d['online'] == true ? c.ok : c.muted)),
        ]),
        const SizedBox(height: 6),
        Text('${d['user'] ?? ''} · $health',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: _f(11, color: color)),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(
            child: ElevatedButton(
                onPressed: () => connect(context, id),
                child: Text('اتصال', style: _f(12))),
          ),
          IconButton(
              tooltip: 'انتقال فایل',
              icon: const Icon(Icons.folder_open, size: 18),
              onPressed: () => connect(context, id, isFileTransfer: true)),
        ]),
      ]),
    );
  }
}

IconData _iconFor(String title) {
  bool has(List<String> words) => words.any(title.contains);
  if (has(['دیسک', 'درایو', 'فضا'])) return Icons.storage;
  if (has(['حافظه', 'رم'])) return Icons.memory;
  if (has(['ویروس', 'Defender'])) return Icons.shield;
  if (has(['فایروال', 'دیواره'])) return Icons.security;
  if (has(['ری‌استارت', 'روشن'])) return Icons.restart_alt;
  if (has(['شبکه', 'اینترنت', 'سرور', 'DNS'])) return Icons.wifi;
  if (has(['آپدیت', 'به‌روز'])) return Icons.system_update;
  if (has(['ویندوز'])) return Icons.window;
  if (has(['پرینتر', 'چاپ'])) return Icons.print;
  return Icons.monitor_heart;
}

/// Everything known about one device, before and during support.
class _Dossier extends StatefulWidget {
  final Map<String, dynamic> device;
  const _Dossier({required this.device});

  @override
  State<_Dossier> createState() => _DossierState();
}

class _DossierState extends State<_Dossier> {
  final _note = TextEditingController();
  Map<String, dynamic>? _data;
  String? _error;
  String _app = '';
  String _noteState = '';

  String get _id => '${widget.device['device_id'] ?? ''}';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  /// GET without a body, POST with one. Returns the response text on success.
  Future<String?> _send(String path, [Map<String, String>? body]) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final base = await bind.mainGetApiServer();
      final url = Uri.parse('$base/api/arinadesk/queue$path');
      final req = body == null
          ? await client.getUrl(url)
          : await client.postUrl(url);
      getHttpHeaders().forEach(req.headers.set);
      if (body != null) {
        req.headers.contentType = ContentType.json;
        req.add(utf8.encode(jsonEncode(body)));
      }
      final res = await req.close().timeout(const Duration(seconds: 30));
      final text = await res.transform(utf8.decoder).join();
      return res.statusCode == 200 ? text : null;
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  Future<void> _load() async {
    final text = await _send('?device=$_id');
    if (!mounted) return;
    setState(() {
      if (text == null) {
        _error = 'دریافت شناسنامه ناموفق بود';
        return;
      }
      _error = null;
      _data = Map<String, dynamic>.from(jsonDecode(text)['data'] as Map);
      _note.text = '${_data!['note'] ?? ''}';
    });
  }

  Future<void> _saveNote() async {
    setState(() => _noteState = 'در حال ذخیره…');
    final ok = await _send('', {'device': _id, 'note': _note.text.trim()});
    if (!mounted) return;
    setState(() => _noteState = ok == null ? 'ذخیره نشد' : 'ذخیره شد');
  }

  List<Map<String, dynamic>> _list(String key) => [
        for (final e in (_data![key] as List? ?? const []))
          Map<String, dynamic>.from(e as Map)
      ];

  Color _level(ArinaColors c, String level) => level == 'bad'
      ? c.bad
      : level == 'warn'
          ? c.wait
          : level == 'info'
              ? c.muted
              : c.ok;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.of(context).size;
    return AlertDialog(
      insetPadding: arinaDialogInset,
      contentPadding: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      content: SizedBox(
        width: arinaDialogWidth(context, max: 720),
        height: (size.height - 80).clamp(260.0, 640.0),
        child: DefaultTabController(
          length: 4,
          child: Column(children: [
            _header(context),
            TabBar(
              labelColor: MyTheme.accent,
              indicatorColor: MyTheme.accent,
              unselectedLabelColor: ArinaColors.of(context).muted,
              labelStyle: _f(12, bold: true),
              tabs: const [
                Tab(icon: Icon(Icons.dashboard, size: 18), text: 'خلاصه'),
                Tab(icon: Icon(Icons.monitor_heart, size: 18), text: 'سلامت'),
                Tab(icon: Icon(Icons.apps, size: 18), text: 'نرم‌افزارها'),
                Tab(icon: Icon(Icons.history, size: 18), text: 'سابقه'),
              ],
            ),
            Expanded(
              child: _data == null
                  ? Center(
                      child: _error == null
                          ? const CircularProgressIndicator()
                          : TextButton.icon(
                              icon: const Icon(Icons.refresh),
                              label: Text(_error!, style: _f(13)),
                              onPressed: _load))
                  : TabBarView(children: [
                      _summary(context),
                      _health(context),
                      _apps(context),
                      _timeline(context),
                    ]),
            ),
          ]),
        ),
      ),
    );
  }

  Widget _header(BuildContext context) {
    final d = widget.device;
    final online = d['online'] == true;
    final host = '${d['host'] ?? ''}'.isEmpty ? _id : '${d['host']}';
    Widget chip(IconData icon, String text) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(
              color: Colors.white.withOpacity(0.18),
              borderRadius: BorderRadius.circular(12)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, size: 12, color: Colors.white),
            const SizedBox(width: 4),
            Text(text, style: _f(11, color: Colors.white)),
          ]),
        );
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
          gradient: LinearGradient(colors: [
        MyTheme.accent,
        Color.lerp(MyTheme.accent, Colors.black, 0.35)!
      ])),
      child: Row(children: [
        CircleAvatar(
            radius: 26,
            backgroundColor: Colors.white,
            child: Icon(Icons.computer, size: 28, color: MyTheme.accent)),
        const SizedBox(width: 12),
        Expanded(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(host,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: _f(17, color: Colors.white, bold: true)),
            const SizedBox(height: 6),
            Wrap(spacing: 6, runSpacing: 4, children: [
              chip(online ? Icons.wifi : Icons.wifi_off,
                  online ? 'آنلاین' : 'خاموش'),
              chip(Icons.apartment, '${d['company'] ?? ''}'),
              chip(Icons.person, '${d['user'] ?? ''}'),
              chip(Icons.tag, _id),
            ]),
          ]),
        ),
        IconButton(
            tooltip: 'اتصال',
            icon: const Icon(Icons.desktop_windows, color: Colors.white),
            onPressed: () => connect(context, _id)),
        IconButton(
            tooltip: 'انتقال فایل',
            icon: const Icon(Icons.folder_open, color: Colors.white),
            onPressed: () => connect(context, _id, isFileTransfer: true)),
        IconButton(
            tooltip: 'بستن',
            icon: const Icon(Icons.close, color: Colors.white),
            onPressed: () => Navigator.of(context).pop()),
      ]),
    );
  }

  Widget _summary(BuildContext context) {
    final c = ArinaColors.of(context);
    final checks = _list('checks');
    final bad = checks.where((k) => k['level'] == 'bad').length;
    final warn = checks.where((k) => k['level'] == 'warn').length;
    final score =
        checks.isEmpty ? 0.0 : (checks.length - bad - warn) / checks.length;
    final color = bad > 0
        ? c.bad
        : warn > 0
            ? c.wait
            : c.ok;
    final tickets = _list('tickets');
    return ListView(padding: const EdgeInsets.all(14), children: [
      ArinaCard(
        child: Row(children: [
          SizedBox(
            width: 82,
            height: 82,
            child: Stack(alignment: Alignment.center, children: [
              SizedBox.expand(
                  child: CircularProgressIndicator(
                      value: score,
                      strokeWidth: 8,
                      color: color,
                      backgroundColor: color.withOpacity(0.15))),
              Text(arinaFaDigits('${(score * 100).round()}٪'),
                  style: _f(17, color: color, bold: true)),
            ]),
          ),
          const SizedBox(width: 16),
          Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(
                  checks.isEmpty
                      ? 'هنوز گزارشی نرسیده'
                      : bad > 0
                          ? 'نیاز به رسیدگی'
                          : warn > 0
                              ? 'چند هشدار دارد'
                              : 'وضعیت خوب است',
                  style: _f(15, bold: true)),
              const SizedBox(height: 6),
              for (final k in checks
                  .where((k) => k['level'] == 'bad' || k['level'] == 'warn')
                  .take(3))
                Text('• ${k['title']}: ${k['value']}',
                    style: _f(11, color: _level(c, '${k['level']}'))),
            ]),
          ),
        ]),
      ),
      const SizedBox(height: 10),
      Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
            color: c.wait.withOpacity(0.1),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: c.wait.withOpacity(0.5))),
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Icon(Icons.push_pin, size: 16, color: c.wait),
            const SizedBox(width: 6),
            Text('یادداشت ثابت دستگاه', style: _f(13, bold: true)),
            const Spacer(),
            Text(_noteState, style: _f(11, color: c.muted)),
          ]),
          TextField(
            controller: _note,
            minLines: 2,
            maxLines: 5,
            maxLength: 2000,
            style: _f(12),
            decoration: const InputDecoration(
                hintText: 'مثلاً: پرینتر مالی از شبکه است. رمز ننویسید.'),
            onChanged: (_) => setState(() => _noteState = ''),
          ),
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: ElevatedButton.icon(
                icon: const Icon(Icons.save, size: 15),
                label: Text('ذخیره', style: _f(12)),
                onPressed: _saveNote),
          ),
        ]),
      ),
      const SizedBox(height: 12),
      Text(arinaFaDigits('تیکت‌های باز (${tickets.length})'),
          style: _f(13, bold: true)),
      const SizedBox(height: 6),
      if (tickets.isEmpty)
        Text('تیکت بازی ندارد', style: _f(11, color: c.muted)),
      for (final t in tickets)
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: ArinaCard(
            onTap: () {
              final url = Uri.tryParse('${t['url'] ?? ''}');
              if (url != null) launchUrl(url);
            },
            child: Row(children: [
              Icon(Icons.confirmation_number, size: 18, color: MyTheme.accent),
              const SizedBox(width: 8),
              Expanded(child: Text('${t['title'] ?? ''}', style: _f(12))),
              Text(arinaStateFa('${t['state'] ?? ''}'),
                  style: _f(11, color: c.muted)),
              const SizedBox(width: 6),
              Icon(Icons.open_in_new, size: 14, color: c.muted),
            ]),
          ),
        ),
    ]);
  }

  Widget _health(BuildContext context) {
    final checks = _list('checks');
    if (checks.isEmpty) {
      return Center(child: Text('هنوز گزارشی نرسیده', style: _f(13)));
    }
    // the first matching group wins, so the network one comes first
    const groups = [
      ['شبکه و اینترنت', 'اینترنت|DNS|پینگ|سرور پشتیبانی|مودم|کارت شبکه|پروکسی|درایوهای شبکه'],
      ['دیسک و فضا', '^درایو |فایل‌های موقت|Outlook'],
      ['ویندوز و امنیت', 'آنتی|فایروال|ویندوز|ری‌استارت|مدت روشن|ساعت|شروع خودکار|سرویس'],
      ['سخت‌افزار', 'مشخصات|سازنده|مادربورد|BIOS|حافظه|پردازنده|باتری|پرمصرف'],
      ['سایر', ''],
    ];
    const icons = [Icons.lan, Icons.storage, Icons.shield, Icons.memory, Icons.more_horiz];
    final members = List.generate(groups.length, (_) => <Map<String, dynamic>>[]);
    for (final k in checks) {
      members[groups.indexWhere((g) => RegExp(g[1]).hasMatch('${k['title']}'))]
          .add(k);
    }
    // hardware first on screen
    final cards = [
      for (final i in [3, 1, 2, 0, 4])
        if (members[i].isNotEmpty)
          _group(context, groups[i][0], icons[i], members[i])
    ];
    return LayoutBuilder(builder: (context, box) {
      Widget column(int first, int step) => Column(children: [
            for (var i = first; i < cards.length; i += step) cards[i]
          ]);
      return SingleChildScrollView(
        padding: const EdgeInsets.all(14),
        child: box.maxWidth < 560
            ? column(0, 1)
            : Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(child: column(0, 2)),
                const SizedBox(width: 10),
                Expanded(child: column(1, 2)),
              ]),
      );
    });
  }

  Widget _group(BuildContext context, String title, IconData icon,
      List<Map<String, dynamic>> rows) {
    final c = ArinaColors.of(context);
    final bad = rows.where((k) => k['level'] == 'bad').length;
    final warn = rows.where((k) => k['level'] == 'warn').length;
    final state = bad > 0
        ? c.bad
        : warn > 0
            ? c.wait
            : c.ok;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Container(
        decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: c.line)),
        clipBehavior: Clip.antiAlias,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Container(
            color: MyTheme.accent.withOpacity(0.09),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            child: Row(children: [
              Icon(icon, size: 18, color: MyTheme.accent),
              const SizedBox(width: 8),
              Expanded(child: Text(title, style: _f(13, bold: true))),
              Icon(bad + warn == 0 ? Icons.check_circle : Icons.error,
                  size: 16, color: state),
              if (bad + warn > 0)
                Text(arinaFaDigits(' ${bad + warn}'),
                    style: _f(12, color: state, bold: true)),
            ]),
          ),
          for (var i = 0; i < rows.length; i++) ...[
            if (i > 0) Divider(height: 1, color: c.line.withOpacity(0.5)),
            _row(context, rows[i]),
          ],
        ]),
      ),
    );
  }

  Widget _row(BuildContext context, Map<String, dynamic> k) {
    final c = ArinaColors.of(context);
    final title = '${k['title']}';
    final value = '${k['value']}'.replaceAll('"', '');
    final level = '${k['level']}';
    final color = level == 'hw' ? c.muted : _level(c, level);
    final numbers = [
      for (final m in RegExp(r'\d+(\.\d+)?').allMatches(value))
        double.parse(m.group(0)!)
    ];
    // a usage bar for drives, memory and processor
    double? used;
    if (title.startsWith('درایو ') && numbers.length >= 2 && numbers[1] > 0) {
      used = 1 - numbers[0] / numbers[1];
    } else if ((title == 'حافظه' || title == 'پردازنده') &&
        value.contains('٪') &&
        numbers.isNotEmpty) {
      used = numbers[0] / 100;
    }
    final ms = RegExp(r'(\d+) ms').firstMatch(value)?.group(1);
    final loss = RegExp(r'(\d+)٪ از دست').firstMatch(value)?.group(1);
    final ip = RegExp(r'\b\d{1,3}(\.\d{1,3}){3}\b').firstMatch(value)?.group(0);
    final persian = RegExp('[ء-ۍ]');
    Widget pill(String text, Color tint) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
          decoration: BoxDecoration(
              color: tint.withOpacity(0.14),
              borderRadius: BorderRadius.circular(10)),
          child: Text(text, style: _f(11, color: tint, bold: true)),
        );
    final Widget body;
    if (title.startsWith('پینگ') && ms != null) {
      body = Wrap(spacing: 6, runSpacing: 4, children: [
        pill(arinaFaDigits('$ms میلی‌ثانیه'), color),
        pill(
            loss == null || loss == '0'
                ? 'بدون افت'
                : arinaFaDigits('$loss٪ از دست رفته'),
            color),
        if (ip != null)
          Text(ip, textDirection: TextDirection.ltr, style: _f(11, color: c.muted)),
      ]);
    } else {
      body = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        // English and number lines keep their own order
        for (final line in value.split('\n'))
          Text(line,
              textDirection:
                  persian.hasMatch(line) ? TextDirection.rtl : TextDirection.ltr,
              textAlign: TextAlign.right,
              style: _f(12, bold: true)),
      ]);
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(_iconFor(title), size: 17, color: color),
        const SizedBox(width: 9),
        Expanded(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(title, style: _f(11, color: c.muted)),
            const SizedBox(height: 2),
            body,
            if (used != null) ...[
              const SizedBox(height: 5),
              ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: LinearProgressIndicator(
                    value: used.clamp(0.0, 1.0),
                    minHeight: 7,
                    color: used > 0.9
                        ? c.bad
                        : used > 0.75
                            ? c.wait
                            : c.ok,
                    backgroundColor: c.line.withOpacity(0.4)),
              ),
            ],
          ]),
        ),
        if (ip != null && !title.startsWith('پینگ'))
          IconButton(
              tooltip: 'کپی IP',
              visualDensity: VisualDensity.compact,
              icon: Icon(Icons.copy, size: 15, color: c.muted),
              onPressed: () => Clipboard.setData(ClipboardData(text: ip))),
      ]),
    );
  }

  Widget _apps(BuildContext context) {
    final c = ArinaColors.of(context);
    final needle = _app.trim().toLowerCase();
    final apps = _list('apps')
        .where((a) => '${a['name']}'.toLowerCase().contains(needle))
        .toList();
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 0),
      child: Column(children: [
        TextField(
          style: _f(12),
          decoration: InputDecoration(
              prefixIcon: const Icon(Icons.search, size: 18),
              hintText: arinaFaDigits('جستجو در ${apps.length} نرم‌افزار')),
          onChanged: (v) => setState(() => _app = v),
        ),
        Expanded(
          child: ListView.builder(
            itemCount: apps.length,
            itemBuilder: (context, i) {
              final name = '${apps[i]['name'] ?? ''}';
              final hue = (name.hashCode % 360).toDouble();
              return Directionality(
                textDirection: TextDirection.ltr,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(children: [
                    CircleAvatar(
                        radius: 13,
                        backgroundColor:
                            HSLColor.fromAHSL(1, hue, 0.5, 0.45).toColor(),
                        child: Text(
                            name.isEmpty ? '?' : name[0].toUpperCase(),
                            style: _f(11, color: Colors.white, bold: true))),
                    const SizedBox(width: 8),
                    Expanded(child: Text(name, style: _f(12))),
                    Text('${apps[i]['version'] ?? ''}',
                        style: _f(11, color: c.muted)),
                  ]),
                ),
              );
            },
          ),
        ),
      ]),
    );
  }

  Widget _timeline(BuildContext context) {
    const results = {
      'done': 'حل شد',
      'follow_up': 'نیاز به پیگیری',
      'onsite': 'مراجعه حضوری',
    };
    final c = ArinaColors.of(context);
    final history = _list('history');
    if (history.isEmpty) {
      return Center(child: Text('سابقه‌ای ثبت نشده', style: _f(13)));
    }
    return ListView(padding: const EdgeInsets.all(14), children: [
      for (final h in history)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: ArinaCard(
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              CircleAvatar(
                  radius: 15,
                  backgroundColor:
                      (h['result'] == 'done' ? c.ok : c.wait).withOpacity(0.15),
                  child: Icon(
                      h['result'] == 'done'
                          ? Icons.check
                          : h['result'] == 'onsite'
                              ? Icons.directions_car
                              : Icons.schedule,
                      size: 17,
                      color: h['result'] == 'done' ? c.ok : c.wait)),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                          '${results[h['result']] ?? ''} · ${h['technician'] ?? ''}',
                          style: _f(12, bold: true)),
                      Text('${h['body'] ?? ''}', style: _f(12)),
                      Text(
                          arinaJalaliDateTime(
                              DateTime.tryParse('${h['started_at'] ?? ''}')),
                          style: _f(10, color: c.muted)),
                    ]),
              ),
            ]),
          ),
        ),
    ]);
  }
}
