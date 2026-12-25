// ArinaDesk system health window.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart' hide Dialog;
import 'package:flutter_hbb/models/platform_model.dart';

import 'arina_ui_common.dart';
import 'system_check_core.dart';

const int _kRendezvousPort = 21116;

String _hostOf(String raw) {
  final s = raw.trim();
  if (s.isEmpty) return '';
  final uri = Uri.tryParse(s.contains('://') ? s : 'x://$s');
  return uri == null ? '' : uri.host;
}

int _portOf(String raw) {
  final s = raw.trim();
  if (s.isEmpty) return _kRendezvousPort;
  final uri = Uri.tryParse(s.contains('://') ? s : 'x://$s');
  if (uri == null || !uri.hasPort || uri.port <= 0) return _kRendezvousPort;
  return uri.port;
}

/// Finds the support server this client talks to, at run time, so no
/// company specific address has to live in the (public) source code.
Future<List<Object>> _serverTarget() async {
  try {
    final custom = bind.mainGetOptionSync(key: 'custom-rendezvous-server');
    final customHost = _hostOf(custom);
    if (customHost.isNotEmpty) {
      return [customHost, _portOf(custom)];
    }
  } catch (_) {}
  try {
    final api = await bind.mainGetApiServer();
    final apiHost = _hostOf(api);
    if (apiHost.isNotEmpty && !apiHost.endsWith('rustdesk.com')) {
      return [apiHost, _kRendezvousPort];
    }
  } catch (_) {}
  return ['', _kRendezvousPort];
}

bool _reporting = false;

/// Sends the health results to the panel, shortly after start and then every
/// six hours.
void startArinaHealthReport() {
  if (_reporting) return;
  _reporting = true;
  Timer(const Duration(minutes: 2), _sendHealth);
  Timer.periodic(const Duration(hours: 6), (_) => _sendHealth());
  Timer(const Duration(minutes: 3), _sendSoftware);
  Timer.periodic(const Duration(hours: 24), (_) => _sendSoftware());
}

Future<void> _sendHealth() async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
  try {
    final target = await _serverTarget();
    final checks = <Map<String, String>>[];
    for (final step in arinaCheckSteps(
        serverHost: target[0] as String, serverPort: target[1] as int)) {
      try {
        for (final c in await step.run().timeout(const Duration(seconds: 20))) {
          checks.add(
              {'title': c.title, 'value': c.value, 'level': c.level.name});
        }
      } catch (_) {}
    }
    final base = await bind.mainGetApiServer();
    final req =
        await client.postUrl(Uri.parse('$base/api/arinadesk/health'));
    req.headers.contentType = ContentType.json;
    req.add(utf8.encode(jsonEncode({
      'id': await bind.mainGetMyId(),
      'uuid': await bind.mainGetUuid(),
      'host': Platform.localHostname,
      'checks': checks,
    })));
    await (await req.close().timeout(const Duration(seconds: 15))).drain();
  } catch (_) {
    // the next round tries again
  } finally {
    client.close(force: true);
  }
}

Future<void> _sendSoftware() async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
  try {
    final items = arinaInstalledSoftware();
    if (items.isEmpty) return;
    final base = await bind.mainGetApiServer();
    final req =
        await client.postUrl(Uri.parse('$base/api/arinadesk/software'));
    req.headers.contentType = ContentType.json;
    req.add(utf8.encode(jsonEncode({
      'id': await bind.mainGetMyId(),
      'uuid': await bind.mainGetUuid(),
      'host': Platform.localHostname,
      'os': arinaWindowsVersion(),
      'items': items,
    })));
    await (await req.close().timeout(const Duration(seconds: 15))).drain();
  } catch (_) {
    // the next round tries again
  } finally {
    client.close(force: true);
  }
}

Future<void> showArinaSystemCheck(BuildContext context) {
  return arinaShowDialog<void>(context, (ctx) => const _HealthDialog());
}

class _HealthDialog extends StatefulWidget {
  const _HealthDialog({Key? key}) : super(key: key);

  @override
  State<_HealthDialog> createState() => _HealthDialogState();
}

class _HealthDialogState extends State<_HealthDialog> {
  List<ArinaCheckStep> _steps = [];
  final List<ArinaLevel> _done = [];
  final List<ArinaCheck> _checks = [];
  bool _finished = false;
  bool _showOk = false;
  final _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    _run();
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _run() async {
    setState(() {
      _done.clear();
      _checks.clear();
      _finished = false;
      _showOk = false;
    });
    final target = await _serverTarget();
    if (!mounted) return;
    setState(() => _steps = arinaCheckSteps(
        serverHost: target[0] as String, serverPort: target[1] as int));
    for (final step in _steps) {
      List<ArinaCheck> found;
      try {
        final work = step.run();
        // long enough to see each step change
        await Future.delayed(const Duration(milliseconds: 220));
        found = await work.timeout(const Duration(seconds: 20));
      } catch (_) {
        found = [
          ArinaCheck(step.title, 'بررسی نشد', level: ArinaLevel.info)
        ];
      }
      if (!mounted) return;
      var worst = ArinaLevel.ok;
      for (final c in found) {
        if (c.level.index > worst.index) worst = c.level;
      }
      setState(() {
        _checks.addAll(found);
        _done.add(worst);
      });
      if (_scroll.hasClients && _done.length > 5) {
        _scroll.animateTo((_done.length - 5) * 36.0,
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOut);
      }
    }
    if (!mounted) return;
    setState(() => _finished = true);
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  Color _color(ArinaColors c, ArinaLevel level) {
    switch (level) {
      case ArinaLevel.ok:
        return c.ok;
      case ArinaLevel.info:
        return c.accent;
      case ArinaLevel.warn:
        return c.wait;
      case ArinaLevel.bad:
        return c.bad;
    }
  }

  IconData _icon(ArinaLevel level) {
    switch (level) {
      case ArinaLevel.ok:
        return Icons.check_circle;
      case ArinaLevel.info:
        return Icons.info;
      case ArinaLevel.warn:
        return Icons.warning_rounded;
      case ArinaLevel.bad:
        return Icons.cancel;
    }
  }

  Widget _progress(ArinaColors c) {
    final total = _steps.isEmpty ? 1 : _steps.length;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        TweenAnimationBuilder<double>(
          tween: Tween<double>(begin: 0, end: _done.length / total),
          duration: const Duration(milliseconds: 300),
          builder: (_, v, __) => ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
                value: v,
                minHeight: 7,
                color: c.accent,
                backgroundColor: c.soft),
          ),
        ),
        const SizedBox(height: 10),
        Flexible(
          child: SingleChildScrollView(
            controller: _scroll,
            child: Column(
              children: [
                for (var i = 0; i < _steps.length; i++)
                  SizedBox(
                    height: 36,
                    child: Row(
                      children: [
                        SizedBox(
                          width: 22,
                          height: 22,
                          child: AnimatedSwitcher(
                            duration: const Duration(milliseconds: 250),
                            transitionBuilder: (w, a) =>
                                ScaleTransition(scale: a, child: w),
                            child: i < _done.length
                                ? Icon(_icon(_done[i]),
                                    key: ValueKey('d$i'),
                                    size: 21,
                                    color: _color(c, _done[i]))
                                : i == _done.length
                                    ? const Padding(
                                        padding: EdgeInsets.all(3),
                                        child: CircularProgressIndicator(
                                            strokeWidth: 2),
                                      )
                                    : Icon(Icons.circle_outlined,
                                        size: 18, color: c.line),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Text(_steps[i].title,
                            style: TextStyle(
                                fontSize: 13,
                                color: i <= _done.length ? null : c.muted)),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _card(ArinaColors c, ArinaCheck check) {
    final color = _color(c, check.level);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: ArinaAppear(
        child: ArinaCard(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(_icon(check.level), size: 20, color: color),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(check.title,
                        style: const TextStyle(
                            fontSize: 13, fontWeight: FontWeight.bold)),
                    Text(check.value,
                        style: TextStyle(fontSize: 12, color: c.muted)),
                    if (check.ratio != null) ...[
                      const SizedBox(height: 6),
                      TweenAnimationBuilder<double>(
                        tween: Tween<double>(begin: 0, end: check.ratio!),
                        duration: const Duration(milliseconds: 700),
                        curve: Curves.easeOutCubic,
                        builder: (_, v, __) => ClipRRect(
                          borderRadius: BorderRadius.circular(6),
                          child: LinearProgressIndicator(
                              value: v,
                              minHeight: 6,
                              color: color,
                              backgroundColor: c.soft),
                        ),
                      ),
                    ],
                    if (check.hint.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(check.hint,
                          style: TextStyle(fontSize: 12, color: color)),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _results(ArinaColors c) {
    final problems = _checks
        .where((x) => x.level == ArinaLevel.bad || x.level == ArinaLevel.warn)
        .toList()
      ..sort((a, b) => b.level.index - a.level.index);
    final ok = _checks.where((x) => x.level == ArinaLevel.ok).toList();
    final info = _checks.where((x) => x.level == ArinaLevel.info).toList();
    final worst = problems.isEmpty ? ArinaLevel.ok : problems.first.level;
    final color = _color(c, worst);
    return SingleChildScrollView(
      controller: _scroll,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ArinaAppear(
            child: Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                  color: color.withOpacity(0.13),
                  borderRadius: BorderRadius.circular(16)),
              child: Row(
                children: [
                  Icon(_icon(worst), size: 34, color: color),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                        problems.isEmpty
                            ? 'سیستم سالم است'
                            : '${problems.length} مورد نیاز به توجه دارد',
                        style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.bold,
                            color: color)),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),
          for (final x in problems) _card(c, x),
          TextButton.icon(
            onPressed: () => setState(() => _showOk = !_showOk),
            icon: Icon(_showOk ? Icons.expand_less : Icons.expand_more),
            label: Text('موارد سالم (${ok.length})'),
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 250),
            alignment: Alignment.topCenter,
            child: _showOk
                ? Column(children: [for (final x in ok) _card(c, x)])
                : const SizedBox(width: double.infinity),
          ),
          for (final x in info) _card(c, x),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = ArinaColors.of(context);
    final height = MediaQuery.of(context).size.height;
    return Dialog(
      insetPadding: arinaDialogInset,
      backgroundColor: c.bg,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: SizedBox(
        width: arinaDialogWidth(context, max: 480),
        height: (height - 40).clamp(320.0, 640.0).toDouble(),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('سلامت سیستم',
                  style:
                      TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
              const SizedBox(height: 12),
              Expanded(child: _finished ? _results(c) : _progress(c)),
              const SizedBox(height: 8),
              Wrap(
                alignment: WrapAlignment.end,
                spacing: 4,
                children: [
                  TextButton(
                    onPressed: _finished ? _run : null,
                    child: const Text('بررسی دوباره'),
                  ),
                  TextButton(
                    onPressed: _finished
                        ? () async {
                            await Clipboard.setData(ClipboardData(
                                text: arinaReportText(_checks)));
                            showToast(
                                'گزارش کپی شد. آن را در تیکت جای‌گذاری کنید.');
                          }
                        : null,
                    child: const Text('کپی گزارش'),
                  ),
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('بستن'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
