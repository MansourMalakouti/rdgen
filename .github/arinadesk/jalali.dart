// Persian (Jalali) dates, Persian digits and Persian names for Zammad values.
// Pure Dart.

const List<String> _faDigits = ['۰', '۱', '۲', '۳', '۴', '۵', '۶', '۷', '۸', '۹'];

/// "123" -> "۱۲۳"
String arinaFaDigits(String s) {
  final b = StringBuffer();
  for (final c in s.runes) {
    if (c >= 0x30 && c <= 0x39) {
      b.write(_faDigits[c - 0x30]);
    } else {
      b.writeCharCode(c);
    }
  }
  return b.toString();
}

/// Gregorian -> Jalali [year, month, day].
List<int> arinaToJalali(int gy, int gm, int gd) {
  const gDm = [0, 31, 59, 90, 120, 151, 181, 212, 243, 273, 304, 334];
  final gy2 = gm > 2 ? gy + 1 : gy;
  var days = 355666 +
      (365 * gy) +
      ((gy2 + 3) ~/ 4) -
      ((gy2 + 99) ~/ 100) +
      ((gy2 + 399) ~/ 400) +
      gd +
      gDm[gm - 1];
  var jy = -1595 + (33 * (days ~/ 12053));
  days %= 12053;
  jy += 4 * (days ~/ 1461);
  days %= 1461;
  if (days > 365) {
    jy += (days - 1) ~/ 365;
    days = (days - 1) % 365;
  }
  final jm = days < 186 ? 1 + days ~/ 31 : 7 + (days - 186) ~/ 30;
  final jd = 1 + (days < 186 ? days % 31 : (days - 186) % 30);
  return [jy, jm, jd];
}

String _two(int n) => n.toString().padLeft(2, '0');

/// "1405/09/07 14:35" in Persian digits, in the computer's local time.
/// Returns '' for null.
String arinaJalaliDateTime(DateTime? dt) {
  if (dt == null) return '';
  final l = dt.toLocal();
  final j = arinaToJalali(l.year, l.month, l.day);
  return arinaFaDigits(
      '${j[0]}/${_two(j[1])}/${_two(j[2])} ${_two(l.hour)}:${_two(l.minute)}');
}

/// Zammad ticket state -> Persian.
String arinaStateFa(String state) {
  switch (state.trim().toLowerCase()) {
    case 'new':
      return 'جدید';
    case 'open':
      return 'باز';
    case 'pending reminder':
      return 'در انتظار یادآوری';
    case 'pending close':
      return 'در انتظار بسته شدن';
    case 'closed':
      return 'بسته شده';
    case 'merged':
      return 'ادغام شده';
    default:
      return state;
  }
}

/// Zammad priority ("2 normal") -> Persian.
String arinaPriorityFa(String priority) {
  final p = priority.trim().toLowerCase();
  if (p.startsWith('1')) return 'کم';
  if (p.startsWith('2')) return 'معمولی';
  if (p.startsWith('3')) return 'بالا';
  return priority;
}
