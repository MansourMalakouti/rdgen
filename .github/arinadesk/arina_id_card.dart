// Customer home: who to give what, as one card.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart' hide Dialog;
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/desktop/pages/desktop_tab_page.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/models/server_model.dart';

import 'arina_ui_common.dart';

class ArinaIdCard extends StatelessWidget {
  const ArinaIdCard({Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final model = gFFI.serverModel;
    return AnimatedBuilder(
        animation: Listenable.merge(
            [model, model.serverId, model.serverPasswd]),
        builder: (context, _) {
          final c = ArinaColors.of(context);
          final oneTime = model.approveMode != 'click' &&
              model.verificationMethod != kUsePermanentPassword;
          return Container(
            margin: const EdgeInsets.fromLTRB(20, 4, 16, 8),
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
            decoration: BoxDecoration(
                color: c.card,
                border: Border.all(color: c.line),
                borderRadius: BorderRadius.circular(14)),
            child: Directionality(
              textDirection: TextDirection.rtl,
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text('این اطلاعات را به کارشناس آرینت بدهید',
                        textAlign: TextAlign.center,
                        style: _font(c.muted, 12)),
                    const SizedBox(height: 8),
                    _row(c, 'آیدی', model.serverId.text, 24, [
                      _icon(c, Icons.copy, 'کپی آیدی',
                          () => _copy(model.serverId.text.replaceAll(' ', ''))),
                      _icon(c, Icons.settings, 'تنظیمات',
                          () => DesktopTabPage.onAddSetting()),
                    ]),
                    Divider(height: 16, color: c.line),
                    _row(c, 'رمز یک‌بارمصرف',
                        oneTime ? model.serverPasswd.text : '—', 18, [
                      if (oneTime) ...[
                        _icon(c, Icons.copy, 'کپی رمز',
                            () => _copy(model.serverPasswd.text)),
                        _icon(c, Icons.refresh, 'رمز تازه',
                            () => bind.mainUpdateTemporaryPassword()),
                      ],
                    ]),
                  ]),
            ),
          );
        });
  }

  static TextStyle _font(Color color, double size, [FontWeight? weight]) =>
      TextStyle(
          fontFamily: kArinaFont,
          fontSize: size,
          fontWeight: weight,
          color: color);

  /// Label and value on the right, actions on the left.
  Widget _row(ArinaColors c, String label, String value, double size,
          List<Widget> actions) =>
      Row(children: [
        Expanded(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: _font(c.muted, 11)),
            // digits keep their left to right order
            Text(value,
                textDirection: TextDirection.ltr,
                maxLines: 1,
                style: TextStyle(fontSize: size, fontWeight: FontWeight.w600)),
          ]),
        ),
        ...actions,
      ]);

  Widget _icon(
          ArinaColors c, IconData icon, String tip, VoidCallback onPressed) =>
      IconButton(
          tooltip: tip,
          visualDensity: VisualDensity.compact,
          iconSize: 17,
          color: c.muted,
          icon: Icon(icon),
          onPressed: onPressed);

  void _copy(String value) {
    Clipboard.setData(ClipboardData(text: value));
    showToast('کپی شد');
  }
}
