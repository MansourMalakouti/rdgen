// ArinaDesk side panel for "incoming only" clients: the window widens and the
// right side shows tickets (status, conversation, images, reply box) or the
// new-request form. No browser needed.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart' hide Dialog;
import 'package:flutter_hbb/models/platform_model.dart';

import 'arina_attach.dart';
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
            ArinaAppear(
              key: ValueKey(req.token),
              child: _PaneBody(request: req),
            ),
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
  Map<int, List<ArinaRemoteFile>> _files = {};
  final Map<int, Future<Uint8List>> _downloads = {};
  final List<ArinaFile> _replyFiles = [];
  final List<ArinaFile> _newFiles = [];
  bool _loading = false;
  bool _sending = false;
  bool _attaching = false;
  bool _listOpen = false;
  bool _details = false;
  String? _error;
  String? _notice;
  String? _formError;
  Timer? _timer;
  final _scroll = ScrollController();

  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _title = TextEditingController();
  final _body = TextEditingController();
  final _reply = TextEditingController();
  late final FocusNode _replyFocus = FocusNode(onKeyEvent: (node, event) {
    // Enter sends, Shift+Enter makes a new line
    if (event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.enter &&
        !HardwareKeyboard.instance.isShiftPressed) {
      _sendReply();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  });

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
    _replyFocus.dispose();
    _name.dispose();
    _phone.dispose();
    _title.dispose();
    _body.dispose();
    _reply.dispose();
    super.dispose();
  }

  Future<ArinaSupportSettings> _loadSettings() =>
      loadArinaSettings(appName: arinaAppName(), defaultUrl: kArinaZammadUrl);

  Future<void> _init() async {
    final s = await _loadSettings();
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
      await _openSettings();
    } else if (_mode == 'view') {
      await _refresh();
    }
  }

  Future<void> _openSettings() async {
    await showArinaSupportSettings(context);
    final s = await _loadSettings();
    if (!mounted) return;
    setState(() {
      _settings = s;
      _error = s.hasCredentials
          ? null
          : 'نام کاربری و رمز عبور سامانه‌ی پشتیبانی را در تنظیمات وارد کنید.';
    });
    if (s.hasCredentials && _mode == 'view') await _refresh();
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
      final grew = articles.length != _articles.length;
      var files = _files;
      if (grew) {
        try {
          files = await arinaListFiles(_settings, id);
        } catch (_) {}
      }
      await arinaSyncTicket(
          info: info, articles: articles, appName: arinaAppName());
      await ArinaTicketWatcher.instance.reload();
      final tickets = await loadArinaTickets(appName: arinaAppName());
      if (!mounted || _selectedId != id) return;
      setState(() {
        _info = info;
        _articles = articles;
        _files = files;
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
        // the chat is reversed: offset 0 is the newest message
        _scroll.animateTo(0,
            duration: const Duration(milliseconds: 300),
            curve: Curves.easeOut);
      }
    });
  }

  void _select(int id) {
    setState(() {
      _listOpen = false;
      if (id == _selectedId) return;
      _selectedId = id;
      _info = null;
      _articles = [];
      _files = {};
      _downloads.clear();
      _replyFiles.clear();
      _reply.clear();
      _notice = null;
      _error = null;
    });
    _refresh();
  }

  void _switchMode(String mode) {
    setState(() {
      _mode = mode;
      _listOpen = false;
      _notice = null;
      _formError = null;
    });
    if (mode == 'view' && _selectedId != null) _refresh();
  }

  Future<void> _attach(List<ArinaFile> target, bool screenshot) async {
    if (_attaching || _sending) return;
    setState(() => _attaching = true);
    try {
      final added = screenshot
          ? [await arinaTakeScreenshot()]
          : await arinaPickImages();
      if (!mounted) return;
      setState(() => target.addAll(added));
    } catch (e) {
      showToast(e.toString());
    } finally {
      if (mounted) setState(() => _attaching = false);
    }
  }

  Future<void> _submitNew() async {
    if (_sending) return;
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
      setState(() => _formError = problem);
      return;
    }
    if (!_settings.hasCredentials) {
      await _openSettings();
      if (!_settings.hasCredentials) return;
    }
    setState(() {
      _sending = true;
      _formError = null;
    });
    try {
      var deviceId = widget.request.deviceId;
      if (deviceId.isEmpty) deviceId = gFFI.serverModel.serverId.text.trim();
      var host = '';
      try {
        host = Platform.localHostname;
      } catch (_) {}
      final t = await arinaSubmitTicket(
        settings: _settings,
        deviceId: deviceId,
        name: name,
        phone: phone,
        title: title,
        text: text,
        host: host,
        attachments: [
          for (final file in _newFiles)
            {
              'filename': file.name,
              'data': base64Encode(file.bytes),
              'mime-type': file.mime,
            }
        ],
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
        _files = {};
        _downloads.clear();
        _replyFiles.clear();
        _notice = 'درخواست شما ثبت شد (تیکت #${arinaFaDigits(t.number)}).';
        _title.clear();
        _body.clear();
        _newFiles.clear();
      });
      await _refresh();
    } catch (e) {
      if (!mounted) return;
      setState(() => _formError = e.toString());
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _sendReply() async {
    final id = _selectedId;
    final text = _reply.text.trim();
    if (_sending || id == null || (text.isEmpty && _replyFiles.isEmpty)) return;
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      if (_replyFiles.isEmpty) {
        await arinaSendReply(
            url: _settings.url,
            user: _settings.user,
            password: _settings.password,
            ticketId: id,
            text: text);
      } else {
        await arinaSendFiles(_settings, id, text, _replyFiles);
      }
      if (!mounted) return;
      _reply.clear();
      _replyFiles.clear();
      await _refresh(silent: true);
      _scrollToEnd();
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  // ------------------------------------------------------------------ UI

  Widget _iconButton(String tip, IconData icon, VoidCallback? onTap) {
    return IconButton(
      tooltip: tip,
      icon: Icon(icon, size: 20),
      splashRadius: 18,
      onPressed: onTap,
    );
  }

  Widget _header(ArinaColors c) {
    return Row(
      children: [
        Container(
          padding: const EdgeInsets.all(7),
          decoration: BoxDecoration(
              color: c.accent, borderRadius: BorderRadius.circular(12)),
          child:
              const Icon(Icons.support_agent, size: 18, color: Colors.white),
        ),
        const SizedBox(width: 8),
        const Expanded(
          child: Text('پشتیبانی آرینت',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
        ),
        if (_mode == 'view' && _tickets.length > 1)
          _iconButton('همه‌ی تیکت‌ها', Icons.list_alt,
              () => setState(() => _listOpen = !_listOpen)),
        if (_mode == 'view')
          _iconButton(
              'تازه‌سازی', Icons.refresh, _loading ? null : () => _refresh()),
        _iconButton('تنظیمات حساب', Icons.settings_outlined, _openSettings),
        _iconButton('بستن', Icons.close, () => ArinaPanel.instance.close()),
      ],
    );
  }

  Widget _tabs(ArinaColors c) {
    Widget tab(String label, String mode) => Expanded(
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: () => _switchMode(mode),
            child: Center(
              child: Text(label,
                  style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.bold,
                      color: _mode == mode ? Colors.white : c.muted)),
            ),
          ),
        );
    return Container(
      height: 40,
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
          color: c.soft, borderRadius: BorderRadius.circular(13)),
      child: Stack(
        children: [
          AnimatedAlign(
            duration: const Duration(milliseconds: 250),
            curve: Curves.easeOutCubic,
            alignment: _mode == 'view'
                ? AlignmentDirectional.centerStart
                : AlignmentDirectional.centerEnd,
            child: FractionallySizedBox(
              widthFactor: 0.5,
              heightFactor: 1,
              child: DecoratedBox(
                decoration: BoxDecoration(
                    color: c.accent, borderRadius: BorderRadius.circular(10)),
              ),
            ),
          ),
          Material(
            type: MaterialType.transparency,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [tab('تیکت من', 'view'), tab('درخواست جدید', 'new')],
            ),
          ),
        ],
      ),
    );
  }

  Widget _banner(String text, Color color) {
    return ArinaAppear(
      child: Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
            color: color.withOpacity(0.12),
            borderRadius: BorderRadius.circular(12)),
        child: Text(text, style: TextStyle(fontSize: 12, color: color)),
      ),
    );
  }

  Widget _infoCard(ArinaColors c, ArinaTicketInfo info) {
    final status = arinaStatusOf(info.state, _articles);
    var color = c.wait;
    var label = 'در انتظار کارشناس';
    var step = 1;
    if (status == kArinaStatusAnswered) {
      color = c.ok;
      label = 'پاسخ داده شد';
      step = 2;
    } else if (status == kArinaStatusClosed) {
      color = c.muted;
      label = 'بسته شد';
      step = 3;
    }
    final agent = arinaAgentName(info, _articles);
    Widget bar(int n, String text) => Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2),
            child: Column(
              children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 450),
                  height: 4,
                  decoration: BoxDecoration(
                      color: step >= n ? color : c.soft,
                      borderRadius: BorderRadius.circular(4)),
                ),
                const SizedBox(height: 3),
                Text(text, style: TextStyle(fontSize: 10, color: c.muted)),
              ],
            ),
          ),
        );
    final details = <String>[
      'وضعیت: ${arinaStateFa(info.state)}',
      if (info.group.isNotEmpty) 'گروه: ${info.group}',
      if (info.priority.isNotEmpty) 'اولویت: ${arinaPriorityFa(info.priority)}',
      if (info.createdAt != null)
        'تاریخ ثبت: ${arinaJalaliDateTime(info.createdAt)}',
      if (info.updatedAt != null)
        'آخرین تغییر: ${arinaJalaliDateTime(info.updatedAt)}',
    ];
    return ArinaCard(
      onTap: () => setState(() => _details = !_details),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(info.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 14, fontWeight: FontWeight.bold)),
              ),
              const SizedBox(width: 8),
              AnimatedContainer(
                duration: const Duration(milliseconds: 350),
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                    color: color.withOpacity(0.14),
                    borderRadius: BorderRadius.circular(20)),
                child: Text(label,
                    style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        color: color)),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
              'تیکت #${arinaFaDigits(info.number)} · کارشناس: ${agent.isEmpty ? 'هنوز تعیین نشده' : agent}',
              style: TextStyle(fontSize: 11, color: c.muted)),
          const SizedBox(height: 8),
          Row(children: [
            bar(1, 'ثبت شد'),
            bar(2, 'پاسخ کارشناس'),
            bar(3, 'بسته شد'),
          ]),
          AnimatedSize(
            duration: const Duration(milliseconds: 220),
            alignment: Alignment.topCenter,
            child: _details
                ? Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(details.join('\n'),
                        style: const TextStyle(fontSize: 11, height: 1.7)),
                  )
                : const SizedBox(width: double.infinity),
          ),
        ],
      ),
    );
  }

  void _showImage(Uint8List bytes) {
    arinaShowDialog<void>(
      context,
      (ctx) => Dialog(
        insetPadding: arinaDialogInset,
        child: Stack(
          children: [
            InteractiveViewer(maxScale: 6, child: Image.memory(bytes)),
            IconButton(
              icon: const Icon(Icons.close),
              onPressed: () => Navigator.of(ctx).pop(),
            ),
          ],
        ),
      ),
    );
  }

  Widget _remoteFile(ArinaColors c, ArinaRemoteFile f) {
    final id = _selectedId;
    if (!f.isImage || id == null) {
      return Text('پیوست: ${f.name}',
          style: TextStyle(fontSize: 11, color: c.muted));
    }
    final future = _downloads.putIfAbsent(
        f.id, () => arinaDownloadFile(_settings, id, f));
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: FutureBuilder<Uint8List>(
        future: future,
        builder: (context, snap) {
          final data = snap.data;
          if (data == null) {
            return Text(
                snap.hasError ? 'تصویر دریافت نشد.' : 'در حال دریافت تصویر…',
                style: TextStyle(fontSize: 11, color: c.muted));
          }
          return InkWell(
            onTap: () => _showImage(data),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: Image.memory(data,
                  width: 180, cacheWidth: 360, gaplessPlayback: true),
            ),
          );
        },
      ),
    );
  }

  Widget _bubble(ArinaColors c, ArinaArticle a) {
    final mine = a.isCustomer;
    final name = arinaCleanName(a.from);
    final who = mine ? 'شما' : (name.isEmpty ? 'کارشناس' : name);
    const big = Radius.circular(16);
    const small = Radius.circular(4);
    return Align(
      alignment: mine
          ? AlignmentDirectional.centerStart
          : AlignmentDirectional.centerEnd,
      child: ArinaAppear(
        key: ValueKey(a.id),
        child: Container(
          constraints: const BoxConstraints(maxWidth: 320),
          margin: const EdgeInsets.symmetric(vertical: 4),
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
          decoration: BoxDecoration(
            color: mine ? c.accent.withOpacity(0.14) : c.soft,
            borderRadius: BorderRadiusDirectional.only(
              topStart: big,
              topEnd: big,
              bottomStart: mine ? small : big,
              bottomEnd: mine ? big : small,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(who,
                  style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                      color: mine ? c.accent : c.ok)),
              SelectableText(a.text.isEmpty ? '(بدون متن)' : a.text,
                  style: const TextStyle(fontSize: 13, height: 1.6)),
              for (final f in _files[a.id] ?? const <ArinaRemoteFile>[])
                _remoteFile(c, f),
              if (a.createdAt != null)
                Text(arinaJalaliDateTime(a.createdAt),
                    style: TextStyle(fontSize: 10, color: c.muted)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _pending(ArinaColors c, List<ArinaFile> files) {
    return AnimatedSize(
      duration: const Duration(milliseconds: 200),
      child: files.isEmpty
          ? const SizedBox(width: double.infinity)
          : Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final f in files)
                    Stack(
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(10),
                          child: Image.memory(f.bytes,
                              width: 72,
                              height: 54,
                              cacheWidth: 144,
                              fit: BoxFit.cover),
                        ),
                        InkWell(
                          onTap: _sending
                              ? null
                              : () => setState(() => files.remove(f)),
                          child: Container(
                            color: c.card,
                            child: Icon(Icons.close, size: 15, color: c.bad),
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            ),
    );
  }

  Widget _spinner() => const SizedBox(
        width: 18,
        height: 18,
        child: CircularProgressIndicator(strokeWidth: 2),
      );

  Widget _replyBox(ArinaColors c, bool closed) {
    if (closed) {
      return _banner(
          'این تیکت بسته شده است. برای موضوع جدید «درخواست جدید» ثبت کنید.',
          c.muted);
    }
    final busy = _sending || _attaching;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _pending(c, _replyFiles),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              _iconButton('انتخاب عکس', Icons.image_outlined,
                  busy ? null : () => _attach(_replyFiles, false)),
              _iconButton('عکس از صفحه', Icons.screenshot_monitor,
                  busy ? null : () => _attach(_replyFiles, true)),
              Expanded(
                child: TextField(
                  controller: _reply,
                  focusNode: _replyFocus,
                  readOnly: _sending,
                  minLines: 1,
                  maxLines: 4,
                  decoration:
                      const InputDecoration(hintText: 'پیام شما…'),
                ),
              ),
              _sending
                  ? Padding(
                      padding: const EdgeInsets.all(10), child: _spinner())
                  : _iconButton('ارسال', Icons.send_rounded, _sendReply),
            ],
          ),
        ],
      ),
    );
  }

  Widget _ticketList(ArinaColors c) {
    return ListView.separated(
      itemCount: _tickets.length,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (context, i) {
        final t = _tickets[i];
        return ArinaAppear(
          child: ArinaCard(
            onTap: () => _select(t.id),
            child: Row(
              children: [
                Icon(Icons.confirmation_number_outlined,
                    size: 18,
                    color: t.id == _selectedId ? c.accent : c.muted),
                const SizedBox(width: 8),
                Expanded(
                  child: Text('#${arinaFaDigits(t.number)}  ${t.title}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12)),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _view(ArinaColors c) {
    if (_selectedId == null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.inbox_outlined, size: 48, color: c.muted),
            const SizedBox(height: 8),
            const Text('هنوز تیکتی از این کامپیوتر ثبت نشده است.'),
            const SizedBox(height: 12),
            ElevatedButton(
              onPressed: () => _switchMode('new'),
              child: const Text('ثبت درخواست جدید'),
            ),
          ],
        ),
      );
    }
    if (_listOpen) return _ticketList(c);
    final info = _info;
    if (info == null) {
      if (_error == null) return const ArinaSkeleton();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _banner(_error!, c.bad),
          ElevatedButton.icon(
            onPressed: _loading ? null : () => _refresh(),
            icon: const Icon(Icons.refresh, size: 18),
            label: const Text('تلاش دوباره'),
          ),
        ],
      );
    }
    final visible = _articles
        .where((a) => !a.internal && (a.isAgent || a.isCustomer))
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_notice != null) _banner(_notice!, c.ok),
        if (_error != null) _banner(_error!, c.bad),
        _infoCard(c, info),
        const SizedBox(height: 8),
        Expanded(
          child: visible.isEmpty
              ? Center(
                  child: Text('هنوز پیامی ثبت نشده است.',
                      style: TextStyle(fontSize: 12, color: c.muted)))
              // all messages are built at once, so images loading above do
              // not make the position jump
              : Scrollbar(
                  controller: _scroll,
                  thumbVisibility: true,
                  child: SingleChildScrollView(
                    controller: _scroll,
                    reverse: true,
                    padding: const EdgeInsets.symmetric(
                        vertical: 4, horizontal: 10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [for (final a in visible) _bubble(c, a)],
                    ),
                  ),
                ),
        ),
        _replyBox(
            c, arinaStatusOf(info.state, _articles) == kArinaStatusClosed),
      ],
    );
  }

  Widget _field(TextEditingController controller, String label,
      {bool ltr = false, int lines = 1}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: TextField(
        controller: controller,
        enabled: !_sending,
        minLines: lines,
        maxLines: lines == 1 ? 1 : lines * 2,
        textDirection: ltr ? TextDirection.ltr : null,
        textAlign: ltr ? TextAlign.left : TextAlign.start,
        decoration:
            InputDecoration(labelText: label, alignLabelWithHint: true),
      ),
    );
  }

  Widget _form(ArinaColors c) {
    final busy = _sending || _attaching;
    return SingleChildScrollView(
      padding: const EdgeInsets.only(top: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_error != null) _banner(_error!, c.bad),
          if (kArinaFieldName.isNotEmpty) _field(_name, 'نام درخواست‌دهنده'),
          if (kArinaFieldPhone.isNotEmpty)
            _field(_phone, 'شماره‌ی تماس', ltr: true),
          _field(_title, 'عنوان مشکل'),
          _field(_body, 'شرح مشکل', lines: 5),
          _pending(c, _newFiles),
          Wrap(
            spacing: 8,
            children: [
              TextButton.icon(
                onPressed: busy ? null : () => _attach(_newFiles, false),
                icon: const Icon(Icons.image_outlined, size: 18),
                label: const Text('انتخاب عکس'),
              ),
              TextButton.icon(
                onPressed: busy ? null : () => _attach(_newFiles, true),
                icon: const Icon(Icons.screenshot_monitor, size: 18),
                label: const Text('عکس از صفحه'),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text('شناسه و نام این کامپیوتر خودکار همراه درخواست ارسال می‌شود.',
              style: TextStyle(fontSize: 11, color: c.muted)),
          const SizedBox(height: 8),
          if (_formError != null) _banner(_formError!, c.bad),
          ElevatedButton(
            onPressed: busy ? null : _submitNew,
            child: _sending ? _spinner() : const Text('ثبت درخواست'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = ArinaColors.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final h = constraints.hasBoundedHeight ? constraints.maxHeight : 640.0;
        return SizedBox(
          height: h,
          child: Material(
            color: c.bg,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _header(c),
                  const SizedBox(height: 10),
                  _tabs(c),
                  const SizedBox(height: 10),
                  Expanded(
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 220),
                      child: KeyedSubtree(
                        key: ValueKey('$_mode$_listOpen'),
                        child: _mode == 'new' ? _form(c) : _view(c),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
