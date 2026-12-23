// Controls the ArinaDesk side panel (ticket tracking + new request) of an
// "incoming only" client: opens it, widens the window, closes it again.
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:window_manager/window_manager.dart';

import 'arina_ui_common.dart';

/// Width added to the window while the panel is open.
const double kArinaPanelWidth = 500;

class ArinaPanelRequest {
  final String mode; // 'view' or 'new'
  final int? ticketId; // ticket to show (null = newest)
  final String deviceId; // this computer's ArinaDesk ID
  final int token; // changes with every open() so the panel reloads
  const ArinaPanelRequest(this.mode, this.ticketId, this.deviceId, this.token);
}

class ArinaPanel {
  ArinaPanel._();
  static final ArinaPanel instance = ArinaPanel._();

  /// null = panel closed.
  final ValueNotifier<ArinaPanelRequest?> request = ValueNotifier(null);

  int _token = 0;
  String _deviceId = '';
  Timer? _keepWide;
  double _moved = 0; // how far the window went left when it got wider

  bool get isOpen => request.value != null;

  Future<void> open(
      {String mode = 'view', int? ticketId, String deviceId = ''}) async {
    if (deviceId.isNotEmpty) _deviceId = deviceId;
    if (!isOpen) await _setWide(true);
    request.value = ArinaPanelRequest(mode, ticketId, _deviceId, ++_token);
  }

  Future<void> close() async {
    request.value = null;
    await _setWide(false);
  }

  Size _wideSize() {
    final home = getIncomingOnlyHomeSize();
    return Size(home.width + kArinaPanelWidth, math.max(home.height, 640));
  }

  Future<void> _setWide(bool wide) async {
    arinaPanelWide = wide;
    try {
      if (wide) {
        // the panel is on the left: grow to the left, the home pane stays put
        final pos = await windowManager.getPosition();
        var x = pos.dx - kArinaPanelWidth;
        if (pos.dx >= 0 && x < 0) x = 0;
        _moved = pos.dx - x;
        await windowManager.setPosition(Offset(x, pos.dy));
        await windowManager.setSize(_wideSize());
        // RustDesk re-fits the window to its left column whenever that column
        // changes height (for example when a new ticket status line appears);
        // put our width back if that happens.
        _keepWide?.cancel();
        _keepWide = Timer.periodic(const Duration(milliseconds: 1500), (_) async {
          if (!isOpen) return;
          try {
            final size = await windowManager.getSize();
            if (size.width < getIncomingOnlyHomeSize().width + 100) {
              await windowManager.setSize(_wideSize());
            }
          } catch (_) {}
        });
      } else {
        _keepWide?.cancel();
        _keepWide = null;
        await windowManager.setSize(getIncomingOnlyHomeSize());
        final pos = await windowManager.getPosition();
        await windowManager.setPosition(Offset(pos.dx + _moved, pos.dy));
        _moved = 0;
      }
    } catch (_) {}
  }
}
