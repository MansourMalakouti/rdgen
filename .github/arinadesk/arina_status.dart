// Status card under the home page (server link / connected technician).
//
// Incoming connections are only known to the connection-manager process, so
// it writes them to a small file every second and the main window reads it.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart' hide Dialog;
import 'package:flutter_hbb/desktop/pages/connection_page.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/models/state_model.dart';
import 'package:get/get.dart';

import 'arina_notes.dart';
import 'arina_rating.dart';
import 'arina_ui_common.dart';
import 'jalali.dart';
import 'support_store.dart';
import 'system_check_ui.dart';

File _sessionFile() => arinaDataFile(arinaAppName(), 'arina_session.json');
File _closeFile() => arinaDataFile(arinaAppName(), 'arina_close');

/// Runs in the connection-manager process.
void arinaStartSessionReporter() {
  final since = <int, int>{};
  Timer.periodic(const Duration(seconds: 1), (_) {
    try {
      final now = DateTime.now().millisecondsSinceEpoch;
      final active = gFFI.serverModel.clients
          .where((c) => c.authorized && !c.disconnected)
          .toList();
      final close = _closeFile();
      if (close.existsSync()) {
        close.deleteSync();
        for (final c in active) {
          bind.cmCloseConnection(connId: c.id);
        }
      }
      final file = _sessionFile();
      file.parent.createSync(recursive: true);
      file.writeAsStringSync(jsonEncode({
        'ts': now,
        'clients': [
          for (final c in active)
            {
              'name': c.name,
              'peerId': c.peerId,
              'since': since.putIfAbsent(c.id, () => now),
            }
        ],
      }));
    } catch (_) {}
  });
}

class _Session {
  final String name;
  final String peerId;
  final int since;
  const _Session(this.name, this.peerId, this.since);
}

_Session? _readSession() {
  try {
    final j = jsonDecode(_sessionFile().readAsStringSync());
    // the connection manager quits with the last connection: old = over
    if (DateTime.now().millisecondsSinceEpoch - (j['ts'] as int) > 4000) {
      return null;
    }
    final list = j['clients'] as List;
    if (list.isEmpty) return null;
    final c = list.first;
    return _Session('${c['name']}', '${c['peerId']}', c['since'] as int);
  } catch (_) {
    return null;
  }
}

enum _State { ready, connecting, offline, stopped, session }

/// Takes the place of RustDesk's "Ready" line.
class ArinaStatusBar extends StatefulWidget {
  final VoidCallback? onSvcStatusChanged;
  const ArinaStatusBar({Key? key, this.onSvcStatusChanged}) : super(key: key);

  @override
  State<ArinaStatusBar> createState() => _ArinaStatusBarState();
}

class _ArinaStatusBarState extends State<ArinaStatusBar>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 800))
    ..repeat(reverse: true);
  Timer? _timer;
  _State _state = _State.connecting;
  _Session? _session;
  String? _ratePeer;

  @override
  void initState() {
    super.initState();
    if (bind.isIncomingOnly()) {
      startArinaHealthReport();
    } else {
      startArinaNotePrompt();
    }
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _update());
  }

  @override
  void dispose() {
    _timer?.cancel();
    _pulse.dispose();
    super.dispose();
  }

  void _update() {
    if (!mounted) return;
    final session = _readSession();
    var state = _State.ready;
    if (session != null) {
      state = _State.session;
    } else if (Get.find<RxBool>(tag: 'stop-service').value) {
      state = _State.stopped;
    } else if (stateGlobal.svcStatus.value == SvcStatus.connecting) {
      state = _State.connecting;
    } else if (stateGlobal.svcStatus.value == SvcStatus.notReady) {
      state = _State.offline;
    }
    var changed = state != _state;
    final previous = _session;
    if (session != null) {
      if (_ratePeer != null) changed = true;
      _ratePeer = null;
    } else if (previous != null &&
        DateTime.now().millisecondsSinceEpoch - previous.since >
            kArinaRateAfterMs) {
      _ratePeer = previous.peerId;
      changed = true;
    }
    setState(() {
      _state = state;
      _session = session;
    });
    if (changed) {
      // let the home page resize the window to the new height
      WidgetsBinding.instance.addPostFrameCallback(
          (_) => widget.onSvcStatusChanged?.call());
    }
  }

  String _duration(int since) {
    final d = Duration(
        milliseconds: DateTime.now().millisecondsSinceEpoch - since);
    String two(int v) => v.toString().padLeft(2, '0');
    final h = d.inHours > 0 ? '${d.inHours}:' : '';
    return arinaFaDigits(
        '$h${two(d.inMinutes % 60)}:${two(d.inSeconds % 60)}');
  }

  Widget _dot(Color color, {bool pulse = false}) {
    final dot = Container(
        width: 10,
        height: 10,
        decoration: BoxDecoration(color: color, shape: BoxShape.circle));
    return pulse
        ? FadeTransition(
            opacity: Tween<double>(begin: 0.3, end: 1).animate(_pulse),
            child: dot)
        : dot;
  }

  Widget _button(String label, Color color, VoidCallback onTap) {
    return InkWell(
      borderRadius: BorderRadius.circular(9),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        decoration: BoxDecoration(
            border: Border.all(color: color.withOpacity(0.6)),
            borderRadius: BorderRadius.circular(9)),
        child: Text(label,
            style: TextStyle(
                fontFamily: kArinaFont, fontSize: 11, color: color)),
      ),
    );
  }

  Widget _card(BuildContext context) {
    final c = ArinaColors.of(context);
    late final Color color;
    late final Widget lead;
    late final String title;
    late final String subtitle;
    Widget? action;
    switch (_state) {
      case _State.ready:
        color = c.ok;
        lead = _dot(color);
        title = 'آماده‌ی دریافت پشتیبانی';
        subtitle = 'ارتباط با سرور آرینت برقرار است';
        break;
      case _State.connecting:
        color = c.wait;
        lead = _dot(color, pulse: true);
        title = 'در حال برقراری ارتباط…';
        subtitle = 'چند لحظه صبر کنید';
        break;
      case _State.offline:
        color = c.bad;
        lead = Icon(Icons.wifi_off, size: 20, color: color);
        title = 'ارتباط برقرار نیست';
        subtitle = 'اینترنت خود را بررسی کنید';
        action = _button('بررسی', color, () => showArinaSystemCheck(context));
        break;
      case _State.stopped:
        color = c.bad;
        lead = Icon(Icons.power_settings_new, size: 20, color: color);
        title = 'سرویس پشتیبانی خاموش است';
        subtitle = 'برای دریافت پشتیبانی آن را روشن کنید';
        action = _button('روشن کردن', color, () => start_service(true));
        break;
      case _State.session:
        final s = _session!;
        color = c.accent;
        lead = FadeTransition(
            opacity: Tween<double>(begin: 0.4, end: 1).animate(_pulse),
            child: Icon(Icons.headset_mic, size: 22, color: color));
        title = 'کارشناس آرینت متصل است';
        subtitle = '${s.name} · ${s.peerId} · ${_duration(s.since)}';
        action = _button('قطع اتصال', color, () {
          try {
            _closeFile().writeAsStringSync('1');
          } catch (_) {}
        });
        break;
    }
    return AnimatedContainer(
      key: ValueKey(_state),
      duration: const Duration(milliseconds: 300),
      margin: const EdgeInsets.fromLTRB(14, 6, 14, 10),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      decoration: BoxDecoration(
          color: color.withOpacity(0.13),
          borderRadius: BorderRadius.circular(14)),
      child: Row(
        children: [
          lead,
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(title,
                    style: TextStyle(
                        fontFamily: kArinaFont,
                        fontSize: 13,
                        fontWeight: FontWeight.bold,
                        color: color)),
                Text(subtitle,
                    style: TextStyle(
                        fontFamily: kArinaFont,
                        fontSize: 11,
                        color: color.withOpacity(0.85))),
              ],
            ),
          ),
          if (action != null) action,
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // technician builds keep RustDesk's own status line
    if (!bind.isIncomingOnly()) {
      return OnlineStatusWidget(
          onSvcStatusChanged: widget.onSvcStatusChanged);
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // hidden, but still the one that polls the service status
        Offstage(
            child: OnlineStatusWidget(
                onSvcStatusChanged: widget.onSvcStatusChanged)),
        Directionality(
          textDirection: TextDirection.rtl,
          child: Material(
            type: MaterialType.transparency,
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 300),
              child: _ratePeer == null
                  ? _card(context)
                  : ArinaRatingCard(
                      key: const ValueKey('rating'),
                      peerId: _ratePeer!,
                      onDone: () {
                        setState(() => _ratePeer = null);
                        WidgetsBinding.instance.addPostFrameCallback(
                            (_) => widget.onSvcStatusChanged?.call());
                      }),
            ),
          ),
        ),
      ],
    );
  }
}
