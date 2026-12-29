// Technician builds: the right side of the home page, customers first.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart' hide Dialog;
import 'package:flutter_hbb/common/widgets/login.dart' show loginDialog;
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:get/get.dart' show ever, Worker;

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
