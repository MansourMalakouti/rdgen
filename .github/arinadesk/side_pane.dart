// ArinaDesk side panel for "incoming only" clients: the window widens and the
// right side shows the newest ticket (status, agent, details, conversation, a
// box to write a message) or the new-request form. No browser needed.
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/models/platform_model.dart';

import 'arina_config.dart';
import 'arina_ui_common.dart';
import 'jalali.dart';
import 'panel_controller.dart';
import 'support_api.dart';
import 'support_store.dart';
import 'support_ui.dart';
import 'ticket_store.dart';
import 'ticket_submit.dart';
import 'ticket_ui.dart';
import 'ticket_watch.dart';

/// "Request support" button. Incoming-only clients get the side panel, other
/// clients keep the small dialog.
Future<void> arinaOpenRequest(BuildContext context, String deviceId) async {
  if (bind.isIncomingOnly()) {
    await ArinaPanel.instance.open(mode: 'new', deviceId: deviceId);
  } else {
    await showArinaSupportRequest(context, deviceId);
  }
}

/// "Track tickets" button. Incoming-only clients get the side panel, other
/// clients open the helpdesk site.
Future<void> arinaOpenTrack(BuildContext context, String deviceId) async {
  if (bind.isIncomingOnly()) {
    await ArinaPanel.instance.open(mode: 'view', deviceId: deviceId);
  } else {
    await openArinaSupportPortal(context);
  }
}

/// Goes into the home page Row; takes no space while the panel is closed.
class ArinaSidePane extends StatelessWidget {
  const ArinaSidePane({Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ArinaPanelRequest?>(
      valueListenable: ArinaPanel.instance.request,
      builder: (context, req, _) {
        if (req == null) return const SizedBox.shrink();
        return Expanded(
          child: arinaThemed(
            context,
            _PaneBody(key: ValueKey(req.token), request: req),
          ),
        );
      },
    );
  }
}

class _PaneBody extends StatefulWidget {
  final ArinaPanelRequest request;
  const _PaneBody({Key? key, required this.request}) : super(key: key);

  @override
  State<_PaneBody> createState() => _PaneBodyState();
}

class _PaneBodyState extends State<_PaneBody> {
  String _mode = 'view'; // 'view' or 'new'
  ArinaSupportSettings _settings = const ArinaSupportSettings();
  List<ArinaTrackedTicket> _tickets = [];
  int? _selectedId;
  ArinaTicketInfo? _info;
  List<ArinaArticle> _articles = [];
  bool _loading = false;
  String? _error;
  String? _notice;
  Timer? _timer;
  final _scroll = ScrollController();

  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _title = TextEditingController();
  final _body = TextEditingController();
  final _reply = TextEditingController();
  bool _sending = false;
  String? _formError;

  @override
  void initState() {
    super.initState();
    _mode = widget.request.mode;
    _init();
    _timer = Timer.periodic(const Duration(seconds: 20), (_) {
      if (_mode == 'view') _refresh(silent: true);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _scroll.dispose();
    _name.dispose();
    _phone.dispose();
    _title.dispose();
    _body.dispose();
    _reply.dispose();
    super.dispose();
  }

  Future<void> _init() async {
    final s = await loadArinaSettings(
        appName: arinaAppName(), defaultUrl: kArinaZammadUrl);
    final tickets = await loadArinaTickets(appName: arinaAppName());
    if (!mounted) return;
    setState(() {
      _settings = s;
      _tickets = tickets;
      _name.text = s.requesterName;
      _phone.text = s.phone;
      _selectedId =
          widget.request.ticketId ?? (tickets.isEmpty ? null : tickets.first.id);
      if (_mode == 'view' && _selectedId == null) _mode = 'new';
    });
    if (!s.hasCredentials) {
      await _askCredentials();
    } else if (_mode == 'view') {
      await _refresh();
    }
  }

  Future<void> _askCredentials() async {
    final saved = await showArinaSupportSettings(context);
    final s = await loadArinaSettings(
        appName: arinaAppName(), defaultUrl: kArinaZammadUrl);
    if (!mounted) return;
    setState(() {
      _settings = s;
      if (!s.hasCredentials) {
        _error =
            'برای استفاده، نام کاربری و رمز عبور سامانه‌ی پشتیبانی را در تنظیمات وارد کنید.';
      } else {
        _error = null;
      }
    });
    if (saved && s.hasCredentials && _mode == 'view') await _refresh();
  }

  Future<void> _refresh({bool silent = false}) async {
    final id = _selectedId;
    if (id == null || !_settings.hasCredentials) return;
    if (!silent) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final info = await arinaGetTicket(
          url: _settings.url,
          user: _settings.user,
          password: _settings.password,
          id: id);
      final articles = await arinaGetArticles(
          url: _settings.url,
          user: _settings.user,
          password: _settings.password,
          id: id);
      await arinaSyncTicket(
          info: info, articles: articles, appName: arinaAppName());
      await ArinaTicketWatcher.instance.reload();
      final tickets = await loadArinaTickets(appName: arinaAppName());
      if (!mounted || _selectedId != id) return;
      final grew = articles.length != _articles.length;
      setState(() {
        _info = info;
        _articles = articles;
        _tickets = tickets;
        _loading = false;
        _error = null;
      });
      if (grew) _scrollToEnd();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        if (!silent) _error = e.toString();
      });
    }
  }

  void _scrollToEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.jumpTo(_scroll.position.maxScrollExtent);
      }
    });
  }

  void _switchMode(String mode) {
    setState(() {
      _mode = mode;
      _notice = null;
      _formError = null;
    });
    if (mode == 'view' && _selectedId != null) _refresh();
  }

  Future<void> _openSettings() async {
    final saved = await showArinaSupportSettings(context);
    if (!saved) return;
    final s = await loadArinaSettings(
        appName: arinaAppName(), defaultUrl: kArinaZammadUrl);
    if (!mounted) return;
    setState(() {
      _settings = s;
      _error = null;
    });
    if (_mode == 'view') await _refresh();
  }

  String _hostName() {
    try {
      return Platform.localHostname;
    } catch (_) {
      return '';
    }
  }

  Future<void> _submitNew() async {
    final title = _title.text.trim();
    final text = _body.text.trim();
    final name = _name.text.trim();
    final phone = _phone.text.trim();
    String? problem;
    if (kArinaFieldName.isNotEmpty && name.isEmpty) {
      problem = 'نام درخواست‌دهنده را بنویسید.';
    } else if (kArinaFieldPhone.isNotEmpty && phone.isEmpty) {
      problem = 'شماره‌ی تماس را بنویسید.';
    } else if (title.isEmpty) {
      problem = 'عنوان مشکل را بنویسید.';
    }
    if (problem != null) {
      setState(() {
        _formError = problem;
      });
      return;
    }
    if (!_settings.hasCredentials) {
      await _askCredentials();
      if (!_settings.hasCredentials) return;
    }
    setState(() {
      _sending = true;
      _formError = null;
    });
    try {
      var deviceId = widget.request.deviceId;
      if (deviceId.isEmpty) {
        deviceId = gFFI.serverModel.serverId.text.trim();
      }
      final t = await arinaSubmitTicket(
        settings: _settings,
        deviceId: deviceId,
        name: name,
        phone: phone,
        title: title,
        text: text,
        host: _hostName(),
      );
      try {
        await ArinaTicketWatcher.instance.onTicketCreated(ArinaTrackedTicket(
          id: t.id,
          number: t.number,
          title: title,
          createdAt: DateTime.now().toUtc().toIso8601String(),
        ));
      } catch (_) {}
      try {
        final updated = ArinaSupportSettings(
          url: _settings.url,
          user: _settings.user,
          password: _settings.password,
          requesterName: name,
          phone: phone,
        );
        await saveArinaSettings(updated, appName: arinaAppName());
        _settings = updated;
      } catch (_) {}
      final tickets = await loadArinaTickets(appName: arinaAppName());
      if (!mounted) return;
      setState(() {
        _tickets = tickets;
        _selectedId = t.id;
        _mode = 'view';
        _info = null;
        _articles = [];
        _error = null;
        _notice = 'درخواست شما ثبت شد (تیکت #${arinaFaDigits(t.number)}).';
        _title.clear();
        _body.clear();
      });
      await _refresh();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _formError = e.toString();
      });
    } finally {
      if (mounted) {
        setState(() {
          _sending = false;
        });
      }
    }
  }

  Future<void> _sendReply() async {
    final id = _selectedId;
    final text = _reply.text.trim();
    if (id == null || text.isEmpty) return;
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      await arinaSendReply(
        url: _settings.url,
        user: _settings.user,
        password: _settings.password,
        ticketId: id,
        text: text,
      );
      _reply.clear();
      await _refresh(silent: true);
      _scrollToEnd();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
      });
    } finally {
      if (mounted) {
        setState(() {
          _sending = false;
        });
      }
    }
  }

  // ------------------------------------------------------------------ UI

  Widget _header() {
    return Row(
      children: [
        const Expanded(
          child: Text(
            'پیگیری و ثبت تیکت',
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
          ),
        ),
        IconButton(
          tooltip: 'تازه‌سازی',
          icon: const Icon(Icons.refresh, size: 20),
          onPressed: (_mode == 'view' && !_loading) ? () => _refresh() : null,
        ),
        IconButton(
          tooltip: 'تنظیمات حساب',
          icon: const Icon(Icons.settings, size: 20),
          onPressed: _openSettings,
        ),
        IconButton(
          tooltip: 'بستن',
          icon: const Icon(Icons.close, size: 20),
          onPressed: () => ArinaPanel.instance.close(),
        ),
      ],
    );
  }

  Widget _tab(String label, String mode) {
    final selected = _mode == mode;
    final child = Text(label);
    return selected
        ? ElevatedButton(onPressed: () => _switchMode(mode), child: child)
        : OutlinedButton(onPressed: () => _switchMode(mode), child: child);
  }

  Widget _tabs() {
    return Row(
      children: [
        Expanded(child: _tab('تیکت من', 'view')),
        const SizedBox(width: 8),
        Expanded(child: _tab('درخواست جدید', 'new')),
      ],
    );
  }

  Widget _kv(String k, String v) {
    return Padding(
      padding: const EdgeInsets.only(top: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('$k: ',
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
          Expanded(child: Text(v, style: const TextStyle(fontSize: 12))),
        ],
      ),
    );
  }

  Widget _infoCard() {
    final info = _info;
    if (info == null) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 16),
        child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
      );
    }
    final status = arinaStatusOf(info.state, _articles);
    final Color color;
    final String statusText;
    switch (status) {
      case kArinaStatusAnswered:
        color = Colors.green;
        statusText = 'پاسخ داده شد';
        break;
      case kArinaStatusClosed:
        color = Colors.grey;
        statusText = 'بسته شد';
        break;
      default:
        color = Colors.orange;
        statusText = 'در انتظار پاسخ کارشناس';
    }
    final agent = arinaAgentName(info, _articles);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        border: Border.all(color: color.withOpacity(0.6)),
        borderRadius: BorderRadius.circular(8),
        color: color.withOpacity(0.06),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Text('وضعیت تیکت: ',
                  style: TextStyle(fontWeight: FontWeight.bold)),
              Container(
                width: 10,
                height: 10,
                decoration: BoxDecoration(color: color, shape: BoxShape.circle),
              ),
              const SizedBox(width: 6),
              Text(statusText, style: const TextStyle(fontWeight: FontWeight.bold)),
              const SizedBox(width: 6),
              Text('(${arinaStateFa(info.state)})',
                  style: const TextStyle(fontSize: 11)),
            ],
          ),
          const SizedBox(height: 6),
          _kv('کارشناس', agent.isEmpty ? 'هنوز تعیین نشده' : agent),
          const SizedBox(height: 10),
          const Text('سایر اطلاعات',
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
          _kv('شماره تیکت', arinaFaDigits(info.number)),
          _kv('عنوان', info.title),
          if (info.group.isNotEmpty) _kv('گروه', info.group),
          if (info.priority.isNotEmpty) _kv('اولویت', arinaPriorityFa(info.priority)),
          if (info.createdAt != null)
            _kv('تاریخ ثبت', arinaJalaliDateTime(info.createdAt)),
          if (info.updatedAt != null)
            _kv('آخرین تغییر', arinaJalaliDateTime(info.updatedAt)),
        ],
      ),
    );
  }

  Widget _bubble(ArinaArticle a) {
    final mine = a.isCustomer;
    final color = mine ? Colors.blue : Colors.green;
    final name = arinaCleanName(a.from);
    final who = mine ? 'شما' : (name.isEmpty ? 'کارشناس' : 'کارشناس ($name)');
    return Align(
      alignment:
          mine ? AlignmentDirectional.centerStart : AlignmentDirectional.centerEnd,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 380),
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 4),
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: color.withOpacity(0.14),
            border: Border.all(color: color.withOpacity(0.5)),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(who,
                  style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
              const SizedBox(height: 4),
              SelectableText(a.text.isEmpty ? '(بدون متن)' : a.text,
                  style: const TextStyle(fontSize: 13)),
              if (a.createdAt != null) ...[
                const SizedBox(height: 4),
                Text(arinaJalaliDateTime(a.createdAt),
                    style: const TextStyle(fontSize: 10)),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _chat() {
    final visible = _articles
        .where((a) => !a.internal && (a.isAgent || a.isCustomer))
        .toList();
    return Container(
      decoration: BoxDecoration(
        border: Border.all(color: Colors.grey.withOpacity(0.5)),
        borderRadius: BorderRadius.circular(10),
      ),
      child: visible.isEmpty
          ? const Center(
              child: Text('هنوز پیامی ثبت نشده است.',
                  style: TextStyle(fontSize: 12)))
          : ListView.builder(
              controller: _scroll,
              padding: const EdgeInsets.all(8),
              itemCount: visible.length,
              itemBuilder: (context, i) => _bubble(visible[i]),
            ),
    );
  }

  Widget _replyBox(bool closed) {
    if (closed) {
      return const Padding(
        padding: EdgeInsets.only(top: 8),
        child: Text(
          'این تیکت بسته شده است. برای موضوع جدید، یک «درخواست جدید» ثبت کنید.',
          style: TextStyle(fontSize: 12),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: TextField(
              controller: _reply,
              enabled: !_sending,
              minLines: 1,
              maxLines: 4,
              decoration: const InputDecoration(
                hintText: 'پیام شما...',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
          ),
          const SizedBox(width: 8),
          ElevatedButton(
            onPressed: _sending ? null : _sendReply,
            child: _sending
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Text('ارسال'),
          ),
        ],
      ),
    );
  }

  Widget _picker() {
    final value = _tickets.any((t) => t.id == _selectedId) ? _selectedId : null;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: DropdownButton<int>(
        isExpanded: true,
        value: value,
        hint: const Text('انتخاب تیکت'),
        items: [
          for (final t in _tickets)
            DropdownMenuItem<int>(
              value: t.id,
              child: Text(
                '#${arinaFaDigits(t.number)}  ${t.title}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
        ],
        onChanged: (v) {
          if (v == null) return;
          setState(() {
            _selectedId = v;
            _info = null;
            _articles = [];
            _notice = null;
            _error = null;
          });
          _refresh();
        },
      ),
    );
  }

  Widget _view() {
    if (_selectedId == null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('هنوز تیکتی از این کامپیوتر ثبت نشده است.'),
            const SizedBox(height: 10),
            ElevatedButton(
              onPressed: () => _switchMode('new'),
              child: const Text('ثبت درخواست جدید'),
            ),
          ],
        ),
      );
    }
    final closed = _info != null &&
        arinaStatusOf(_info!.state, _articles) == kArinaStatusClosed;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_tickets.length > 1) _picker(),
        if (_notice != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(_notice!,
                style: const TextStyle(color: Colors.green, fontSize: 13)),
          ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(_error!,
                style: const TextStyle(color: Colors.red, fontSize: 13)),
          ),
        _infoCard(),
        const SizedBox(height: 10),
        const Text('گفتگوهای مربوط به تیکت',
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
        const SizedBox(height: 4),
        Expanded(child: _chat()),
        _replyBox(closed),
      ],
    );
  }

  Widget _form() {
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(_error!,
                  style: const TextStyle(color: Colors.red, fontSize: 13)),
            ),
          if (kArinaFieldName.isNotEmpty) ...[
            TextField(
              controller: _name,
              enabled: !_sending,
              decoration: const InputDecoration(labelText: 'نام درخواست‌دهنده'),
            ),
            const SizedBox(height: 8),
          ],
          if (kArinaFieldPhone.isNotEmpty) ...[
            TextField(
              controller: _phone,
              enabled: !_sending,
              textDirection: TextDirection.ltr,
              textAlign: TextAlign.left,
              keyboardType: TextInputType.phone,
              decoration: const InputDecoration(labelText: 'شماره‌ی تماس'),
            ),
            const SizedBox(height: 8),
          ],
          TextField(
            controller: _title,
            enabled: !_sending,
            maxLength: 120,
            decoration: const InputDecoration(
              labelText: 'عنوان مشکل',
              counterText: '',
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _body,
            enabled: !_sending,
            minLines: 6,
            maxLines: 12,
            decoration: const InputDecoration(
              labelText: 'شرح مشکل',
              alignLabelWithHint: true,
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 8),
          const Text(
            'شناسه و نام این کامپیوتر خودکار همراه درخواست ارسال می‌شود.',
            style: TextStyle(fontSize: 11),
          ),
          if (_formError != null) ...[
            const SizedBox(height: 8),
            Text(_formError!,
                style: const TextStyle(color: Colors.red, fontSize: 13)),
          ],
          const SizedBox(height: 12),
          ElevatedButton(
            onPressed: _sending ? null : _submitNew,
            child: _sending
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Text('ثبت درخواست'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final h = constraints.hasBoundedHeight ? constraints.maxHeight : 640.0;
        return SizedBox(
          height: h,
          child: Container(
            decoration: BoxDecoration(
              border: Border(
                left: BorderSide(color: Colors.grey.withOpacity(0.4)),
              ),
            ),
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _header(),
                const SizedBox(height: 6),
                _tabs(),
                const SizedBox(height: 10),
                Expanded(child: _mode == 'new' ? _form() : _view()),
              ],
            ),
          ),
        );
      },
    );
  }
}
