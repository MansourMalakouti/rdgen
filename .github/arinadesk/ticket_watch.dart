// Checks the tickets created from this computer against Zammad and reports
// what changed (new agent reply, ticket closed), and raises Windows
// notifications. Pure Dart, no Flutter.
import 'dart:async';
import 'dart:ffi';
import 'dart:io';

import 'support_api.dart';
import 'support_store.dart';
import 'ticket_store.dart';

const String kArinaEventAnswered = 'answered';
const String kArinaEventClosed = 'closed';

class ArinaTicketEvent {
  final ArinaTrackedTicket ticket;
  final String kind; // kArinaEvent*
  final String preview; // short text of the newest agent reply, may be ''
  const ArinaTicketEvent(this.ticket, this.kind, this.preview);
}

/// One polling round. Network or login problems never throw: the stored state
/// is simply kept and the next round tries again.
Future<List<ArinaTicketEvent>> arinaPollTickets({
  required ArinaSupportSettings settings,
  required String appName,
  String? baseDir,
}) async {
  final list = await loadArinaTickets(appName: appName, baseDir: baseDir);
  final events = <ArinaTicketEvent>[];
  final out = <ArinaTrackedTicket>[];
  var changed = false;

  for (final t in list) {
    if (t.status == kArinaStatusClosed) {
      out.add(t);
      continue;
    }
    final ArinaTicketInfo info;
    try {
      info = await arinaGetTicket(
        url: settings.url,
        user: settings.user,
        password: settings.password,
        id: t.id,
      );
    } on ArinaSupportException catch (e) {
      if (e.code == 404) {
        changed = true; // ticket is gone: stop tracking it
      } else {
        out.add(t);
      }
      continue;
    } catch (_) {
      out.add(t);
      continue;
    }

    final List<ArinaArticle> articles;
    try {
      articles = await arinaGetArticles(
        url: settings.url,
        user: settings.user,
        password: settings.password,
        id: t.id,
      );
    } catch (_) {
      out.add(t);
      continue;
    }

    final status = arinaStatusOf(info.state, articles);
    final agentId = arinaLastAgentArticleId(articles);
    final closedNow =
        status == kArinaStatusClosed && t.status != kArinaStatusClosed;
    final newReply = agentId > t.lastAgentArticleId && status != kArinaStatusClosed;
    final kind = closedNow
        ? kArinaEventClosed
        : (newReply ? kArinaEventAnswered : '');

    final updated = t.copyWith(
      title: info.title.isEmpty ? t.title : info.title,
      status: status,
      lastAgentArticleId: agentId > t.lastAgentArticleId ? agentId : null,
      unseen: t.unseen || kind.isNotEmpty,
    );
    if (updated.status != t.status ||
        updated.lastAgentArticleId != t.lastAgentArticleId ||
        updated.title != t.title ||
        updated.unseen != t.unseen) {
      changed = true;
    }
    out.add(updated);

    if (kind.isNotEmpty) {
      _notifyTicket(updated, closedNow, agentId);
      events.add(ArinaTicketEvent(updated, kind, arinaAgentPreview(articles)));
    }
  }

  if (changed) {
    await saveArinaTickets(out, appName: appName, baseDir: baseDir);
  }
  return events;
}

/// Called when the ticket was just looked at in the app: brings the stored
/// state up to date and clears "unseen", so no notification repeats it.
Future<void> arinaSyncTicket({
  required ArinaTicketInfo info,
  required List<ArinaArticle> articles,
  required String appName,
  String? baseDir,
}) async {
  final list = await loadArinaTickets(appName: appName, baseDir: baseDir);
  var changed = false;
  for (var i = 0; i < list.length; i++) {
    final t = list[i];
    if (t.id != info.id) continue;
    final agentId = arinaLastAgentArticleId(articles);
    final status = arinaStatusOf(info.state, articles);
    // the open panel may see a reply or a close before the polling round does
    final closedNow =
        status == kArinaStatusClosed && t.status != kArinaStatusClosed;
    if (closedNow || agentId > t.lastAgentArticleId) {
      _notifyTicket(t, closedNow, agentId);
    }
    final updated = t.copyWith(
      title: info.title.isEmpty ? t.title : info.title,
      status: status,
      lastAgentArticleId: agentId > t.lastAgentArticleId ? agentId : null,
      unseen: false,
    );
    if (updated.status != t.status ||
        updated.lastAgentArticleId != t.lastAgentArticleId ||
        updated.title != t.title ||
        updated.unseen != t.unseen) {
      list[i] = updated;
      changed = true;
    }
  }
  if (changed) await saveArinaTickets(list, appName: appName, baseDir: baseDir);
}

// ---------------------------------------------------------------- customer

final Set<String> _notified = {};

void _notifyTicket(ArinaTrackedTicket t, bool closed, int articleId) {
  // the poll and the panel can both find the same change
  if (!_notified.add('${t.id}:${closed ? 'closed' : articleId}')) return;
  arinaWindowsNotify(
      closed ? 'تیکت #${t.number} بسته شد' : 'پاسخ کارشناس آرینت',
      closed ? t.title : 'تیکت #${t.number}: ${t.title}');
}

// -------------------------------------------------------------- technician

final Map<int, int> _queueSeen = {}; // ticket id -> newest customer article
bool _queueReady = false; // the first list is only remembered

/// Call with every list of open tickets read from the panel server.
void arinaNotifyQueue(List<Map<String, dynamic>> tickets) {
  final added = <Map<String, dynamic>>[];
  final replied = <Map<String, dynamic>>[];
  for (final t in tickets) {
    final id = int.tryParse('${t['id']}');
    if (id == null) continue;
    // -1 or missing: the server could not read the messages this time
    final article = int.tryParse('${t['customer_article']}') ?? -1;
    final old = _queueSeen[id];
    if (old == null) {
      added.add(t);
    } else if (old >= 0 && article > old) {
      replied.add(t);
    }
    if (old == null || article > old) _queueSeen[id] = article;
  }
  if (!_queueReady) {
    _queueReady = true;
    return;
  }
  void show(String one, String many, List<Map<String, dynamic>> list) {
    if (list.isEmpty) return;
    final t = list.first;
    final company = '${t['organization'] ?? ''}'.trim();
    arinaWindowsNotify(
        list.length == 1 ? one : '${list.length} $many',
        '${company.isEmpty ? '' : '$company - '}#${t['number']} ${t['title']}');
  }

  show('تیکت جدید', 'تیکت جدید', added);
  show('پاسخ جدید مشتری', 'پاسخ جدید از مشتریان', replied);
}

// ------------------------------------------------------ Windows notification
// Shell_NotifyIcon through dart:ffi (no PowerShell): Windows 10/11 shows the
// balloon of a tray icon as a normal notification.

Future<void> _lastNotice = Future.value();

/// Shows notifications one after another; never throws.
void arinaWindowsNotify(String title, String body) {
  if (!Platform.isWindows || sizeOf<IntPtr>() != 8) return;
  _lastNotice = _lastNotice.then((_) => _balloon(title, body)).catchError((_) {});
}

typedef _AllocC = Pointer<Uint8> Function(Uint32, IntPtr);
typedef _Alloc = Pointer<Uint8> Function(int, int);

Future<void> _balloon(String title, String body) async {
  final kernel = DynamicLibrary.open('kernel32.dll');
  final user = DynamicLibrary.open('user32.dll');
  final shell = DynamicLibrary.open('shell32.dll');
  final alloc = kernel.lookupFunction<_AllocC, _Alloc>('LocalAlloc');
  final free = kernel.lookupFunction<Pointer<Uint8> Function(Pointer<Uint8>),
      Pointer<Uint8> Function(Pointer<Uint8>)>('LocalFree');
  final findWindow = user.lookupFunction<
      IntPtr Function(IntPtr, IntPtr, Pointer<Uint8>, Pointer<Uint8>),
      int Function(int, int, Pointer<Uint8>, Pointer<Uint8>)>('FindWindowExW');
  final windowPid = user.lookupFunction<
      Uint32 Function(IntPtr, Pointer<Uint32>),
      int Function(int, Pointer<Uint32>)>('GetWindowThreadProcessId');
  final loadIcon = user.lookupFunction<IntPtr Function(IntPtr, IntPtr),
      int Function(int, int)>('LoadIconW');
  final module = kernel.lookupFunction<IntPtr Function(IntPtr),
      int Function(int)>('GetModuleHandleW');
  final notify = shell.lookupFunction<Int32 Function(Uint32, Pointer<Uint8>),
      int Function(int, Pointer<Uint8>)>('Shell_NotifyIconW');

  const zeroed = 0x40; // LMEM_ZEROINIT
  const size = 976; // sizeof(NOTIFYICONDATAW), 64-bit
  final data = alloc(zeroed, size);
  final name = alloc(zeroed, 128);
  final owner = alloc(zeroed, 4);

  void put32(int offset, int value) =>
      Pointer<Uint32>.fromAddress(data.address + offset).value = value;
  void put64(int offset, int value) =>
      Pointer<IntPtr>.fromAddress(data.address + offset).value = value;
  void text(Pointer<Uint8> at, String s, int max) {
    final units = s.codeUnits;
    var n = units.length < max ? units.length : max - 1;
    // do not cut a surrogate pair in half
    if (n > 0 && n < units.length && (units[n - 1] & 0xFC00) == 0xD800) n--;
    final out = at.cast<Uint16>();
    for (var i = 0; i < n; i++) {
      out[i] = units[i];
    }
  }

  var added = false;
  try {
    // the Flutter window of this process owns the icon
    text(name, 'FLUTTER_RUNNER_WIN32_WINDOW', 64);
    var window = 0;
    do {
      window = findWindow(0, window, name, nullptr);
      if (window == 0) return;
      windowPid(window, owner.cast<Uint32>());
    } while (owner.cast<Uint32>().value != pid);

    var icon = loadIcon(module(0), 101); // the app icon of the runner
    if (icon == 0) icon = loadIcon(0, 32512); // IDI_APPLICATION

    put32(0, size);
    put64(8, window);
    put32(16, 0x41524E); // our icon id
    put32(20, 0x02 | 0x04 | 0x10); // NIF_ICON | NIF_TIP | NIF_INFO
    put64(32, icon);
    text(Pointer.fromAddress(data.address + 40), 'ArinaDesk', 128);
    text(Pointer.fromAddress(data.address + 304), body.isEmpty ? title : body,
        256);
    text(Pointer.fromAddress(data.address + 820), title, 64);
    put32(948, 0x04 | 0x20); // NIIF_USER | NIIF_LARGE_ICON
    put64(968, icon);

    added = notify(0, data) != 0; // NIM_ADD
    if (added) await Future.delayed(const Duration(seconds: 8));
  } finally {
    if (added) notify(2, data); // NIM_DELETE
    free(data);
    free(name);
    free(owner);
  }
}
