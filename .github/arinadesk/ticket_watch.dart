// Checks the tickets created from this computer against Zammad and reports
// what changed (new agent reply, ticket closed). Pure Dart, no Flutter.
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
    final updated = t.copyWith(
      title: info.title.isEmpty ? t.title : info.title,
      status: arinaStatusOf(info.state, articles),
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
