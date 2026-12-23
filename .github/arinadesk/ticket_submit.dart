// Builds and sends a new support ticket (used by the side panel and the dialog).
// Pure Dart.
import 'arina_config.dart';
import 'support_api.dart';
import 'support_store.dart';

/// Creates the ticket: the form fields go into the configured custom fields,
/// the ArinaDesk ID goes in without spaces, and the text only gets the
/// computer name at the end.
Future<ArinaTicket> arinaSubmitTicket({
  required ArinaSupportSettings settings,
  required String deviceId,
  required String name,
  required String phone,
  required String title,
  required String text,
  String host = '',
  List<Map<String, String>> attachments = const [],
}) {
  final main = text.trim().isEmpty ? title : text.trim();
  final body = host.isEmpty ? main : '$main\n\n--\nComputer: $host';
  final extra = <String, Object>{...kArinaZammadExtraFields};
  if (kArinaFieldName.isNotEmpty) extra[kArinaFieldName] = name;
  if (kArinaFieldPhone.isNotEmpty) extra[kArinaFieldPhone] = phone;
  final plainId = deviceId.replaceAll(RegExp(r'\s+'), '');
  if (kArinaFieldDeviceId.isNotEmpty && plainId.isNotEmpty) {
    extra[kArinaFieldDeviceId] = plainId;
  }
  return arinaCreateTicket(
    url: settings.url,
    user: settings.user,
    password: settings.password,
    group: kArinaZammadGroup,
    title: title,
    body: body,
    extra: extra,
    attachments: attachments,
  );
}
