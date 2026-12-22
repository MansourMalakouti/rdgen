// Images on tickets: pick files, take a screenshot (dart:ffi + GDI, no
// PowerShell), upload to Zammad and download for display.
import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:ffi/ffi.dart';
import 'package:file_picker/file_picker.dart';
import 'package:window_manager/window_manager.dart';

import 'support_api.dart';
import 'support_store.dart';

const int kArinaMaxFileBytes = 10 * 1024 * 1024;
const List<String> _extensions = ['png', 'jpg', 'jpeg', 'gif', 'webp', 'bmp'];

/// An image waiting to be sent.
class ArinaFile {
  final String name;
  final Uint8List bytes;
  const ArinaFile(this.name, this.bytes);

  String get mime {
    final ext = name.split('.').last.toLowerCase();
    return ext == 'jpg' ? 'image/jpeg' : 'image/$ext';
  }
}

/// A file already attached to a ticket message.
class ArinaRemoteFile {
  final int articleId;
  final int id;
  final String name;
  const ArinaRemoteFile(this.articleId, this.id, this.name);

  bool get isImage => _extensions.contains(name.split('.').last.toLowerCase());
}

Future<List<ArinaFile>> arinaPickImages() async {
  final result = await FilePicker.platform.pickFiles(
      allowMultiple: true,
      type: FileType.custom,
      allowedExtensions: _extensions);
  final out = <ArinaFile>[];
  if (result == null) return out;
  for (final f in result.files) {
    final path = f.path;
    if (path == null) continue;
    if (f.size > kArinaMaxFileBytes) {
      throw const ArinaSupportException('حجم هر تصویر باید کمتر از ۱۰ مگابایت باشد.');
    }
    out.add(ArinaFile(f.name, await File(path).readAsBytes()));
  }
  return out;
}

/// Minimizes our window, captures all screens and brings the window back.
Future<ArinaFile> arinaTakeScreenshot() async {
  if (!Platform.isWindows) {
    throw const ArinaSupportException('عکس از صفحه فقط در ویندوز ممکن است.');
  }
  try {
    await windowManager.minimize();
    await Future.delayed(const Duration(milliseconds: 700));
    final png = await _capturePng();
    final t = DateTime.now().millisecondsSinceEpoch;
    if (png.length > kArinaMaxFileBytes) {
      throw const ArinaSupportException('حجم عکس صفحه بیش از حد مجاز است.');
    }
    return ArinaFile('screenshot-$t.png', png);
  } finally {
    await windowManager.restore();
    await windowManager.focus();
  }
}

Future<Uint8List> _capturePng() async {
  final user32 = DynamicLibrary.open('user32.dll');
  final gdi32 = DynamicLibrary.open('gdi32.dll');
  final metric = user32.lookupFunction<Int32 Function(Int32),
      int Function(int)>('GetSystemMetrics');
  final getDC = user32
      .lookupFunction<IntPtr Function(IntPtr), int Function(int)>('GetDC');
  final releaseDC = user32.lookupFunction<Int32 Function(IntPtr, IntPtr),
      int Function(int, int)>('ReleaseDC');
  final createDC = gdi32.lookupFunction<IntPtr Function(IntPtr),
      int Function(int)>('CreateCompatibleDC');
  final createBitmap = gdi32.lookupFunction<
      IntPtr Function(IntPtr, Int32, Int32),
      int Function(int, int, int)>('CreateCompatibleBitmap');
  final select = gdi32.lookupFunction<IntPtr Function(IntPtr, IntPtr),
      int Function(int, int)>('SelectObject');
  final bitBlt = gdi32.lookupFunction<
      Int32 Function(
          IntPtr, Int32, Int32, Int32, Int32, IntPtr, Int32, Int32, Uint32),
      int Function(
          int, int, int, int, int, int, int, int, int)>('BitBlt');
  final getBits = gdi32.lookupFunction<
      Int32 Function(IntPtr, IntPtr, Uint32, Uint32, Pointer<Uint8>,
          Pointer<Uint8>, Uint32),
      int Function(int, int, int, int, Pointer<Uint8>, Pointer<Uint8>,
          int)>('GetDIBits');
  final deleteObject = gdi32
      .lookupFunction<Int32 Function(IntPtr), int Function(int)>(
          'DeleteObject');
  final deleteDC = gdi32
      .lookupFunction<Int32 Function(IntPtr), int Function(int)>('DeleteDC');

  // virtual screen = all monitors
  final x = metric(76), y = metric(77), w = metric(78), h = metric(79);
  if (w <= 0 || h <= 0) {
    throw const ArinaSupportException('گرفتن عکس از صفحه ممکن نشد.');
  }
  final screen = getDC(0);
  final mem = createDC(screen);
  final bitmap = createBitmap(screen, w, h);
  final info = calloc<Uint8>(44);
  final pixels = calloc<Uint8>(w * h * 4);
  final Uint8List copy;
  try {
    final old = select(mem, bitmap);
    final ok = bitBlt(mem, 0, 0, w, h, screen, x, y, 0x40CC0020);
    select(mem, old);
    final header = info.asTypedList(44).buffer;
    final d = ByteData.view(header, info.asTypedList(44).offsetInBytes, 44);
    d.setUint32(0, 40, Endian.little);
    d.setInt32(4, w, Endian.little);
    d.setInt32(8, -h, Endian.little);
    d.setUint16(12, 1, Endian.little);
    d.setUint16(14, 32, Endian.little);
    if (ok == 0 || getBits(mem, bitmap, 0, h, pixels, info, 0) == 0) {
      throw const ArinaSupportException('گرفتن عکس از صفحه ممکن نشد.');
    }
    copy = Uint8List.fromList(pixels.asTypedList(w * h * 4));
  } finally {
    calloc.free(info);
    calloc.free(pixels);
    deleteObject(bitmap);
    deleteDC(mem);
    releaseDC(0, screen);
  }
  for (var i = 3; i < copy.length; i += 4) {
    copy[i] = 255;
  }
  final done = Completer<ui.Image>();
  ui.decodeImageFromPixels(
      copy, w, h, ui.PixelFormat.bgra8888, done.complete,
      targetWidth: w > 2560 ? 2560 : null);
  final image = await done.future;
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  if (data == null) {
    throw const ArinaSupportException('ساخت تصویر ممکن نشد.');
  }
  return data.buffer.asUint8List();
}

Future<Uint8List> _call(
    ArinaSupportSettings s, String method, String path,
    [Map<String, dynamic>? body]) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
  try {
    final req = await client
        .openUrl(method, Uri.parse('${arinaNormalizeUrl(s.url)}$path'))
        .timeout(const Duration(seconds: 15));
    final cred = base64Encode(utf8.encode('${s.user}:${s.password}'));
    req.headers.set(HttpHeaders.authorizationHeader, 'Basic $cred');
    if (body != null) {
      req.headers.contentType =
          ContentType('application', 'json', charset: 'utf-8');
      req.add(utf8.encode(jsonEncode(body)));
    }
    final resp = await req.close().timeout(const Duration(seconds: 90));
    final bytes = await resp
        .fold<BytesBuilder>(BytesBuilder(), (b, chunk) => b..add(chunk))
        .timeout(const Duration(seconds: 90));
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw ArinaSupportException(
          'ارسال یا دریافت تصویر ناموفق بود (کد ${resp.statusCode}).',
          code: resp.statusCode);
    }
    return bytes.takeBytes();
  } on ArinaSupportException {
    rethrow;
  } catch (_) {
    throw const ArinaSupportException('ارتباط با سامانه‌ی پشتیبانی برقرار نشد.');
  } finally {
    client.close(force: true);
  }
}

/// Adds a customer message with images to a ticket.
Future<void> arinaSendFiles(ArinaSupportSettings s, int ticketId, String text,
    List<ArinaFile> files) async {
  await _call(s, 'POST', '/api/v1/ticket_articles', {
    'ticket_id': ticketId,
    'body': text.isEmpty ? 'تصویر پیوست شد.' : text,
    'type': 'web',
    'internal': false,
    'content_type': 'text/plain',
    'attachments': [
      for (final f in files)
        {
          'filename': f.name,
          'data': base64Encode(f.bytes),
          'mime-type': f.mime,
        }
    ],
  });
}

/// Attachments of a ticket, grouped by message id.
Future<Map<int, List<ArinaRemoteFile>>> arinaListFiles(
    ArinaSupportSettings s, int ticketId) async {
  final bytes =
      await _call(s, 'GET', '/api/v1/ticket_articles/by_ticket/$ticketId');
  final j = jsonDecode(utf8.decode(bytes));
  final out = <int, List<ArinaRemoteFile>>{};
  if (j is! List) return out;
  for (final a in j) {
    if (a is! Map || a['id'] is! int || a['attachments'] is! List) continue;
    final articleId = a['id'] as int;
    for (final f in a['attachments'] as List) {
      if (f is! Map || f['id'] is! int) continue;
      out.putIfAbsent(articleId, () => []).add(ArinaRemoteFile(
          articleId, f['id'] as int, (f['filename'] ?? 'file').toString()));
    }
  }
  return out;
}

Future<Uint8List> arinaDownloadFile(
        ArinaSupportSettings s, int ticketId, ArinaRemoteFile f) =>
    _call(s, 'GET',
        '/api/v1/ticket_attachment/$ticketId/${f.articleId}/${f.id}');
