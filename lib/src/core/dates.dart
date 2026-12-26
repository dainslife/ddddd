/// `YYYY-MM-DD` 글자로 된 날짜 계산. 시간대와 시계는 쓰지 않아요.
///
/// 네 자리 연도만 받으므로 글자 순서가 곧 날짜 순서예요.
library;

final _pattern = RegExp(r'^\d{4}-\d{2}-\d{2}$');

/// 달력에 실제로 있는 날짜인지 봐요. `2026-02-30`은 거짓이에요.
bool isValidDate(String text) {
  if (!_pattern.hasMatch(text)) return false;
  final parsed = DateTime.tryParse('${text}T00:00:00Z');
  if (parsed == null || parsed.year < 1900 || parsed.year > 2999) return false;
  return _format(parsed) == text;
}

/// [date]에서 [days]일 뒤의 날짜예요. 음수면 앞으로 가요.
String addDays(String date, int days) =>
    _format(DateTime.parse('${date}T00:00:00Z').add(Duration(days: days)));

bool isBefore(String a, String b) => a.compareTo(b) < 0;

String laterOf(String a, String b) => isBefore(a, b) ? b : a;

String _format(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-'
    '${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';
