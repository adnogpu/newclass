abstract final class AcademicTerm {
  static final _pattern = RegExp(r'^(\d{4})-(\d{4})-([12])$');

  static String current(DateTime instant) {
    final beijing = instant.toUtc().add(const Duration(hours: 8));
    final year = beijing.month >= 8 ? beijing.year : beijing.year - 1;
    final term = beijing.month >= 2 && beijing.month <= 7 ? 2 : 1;
    return _format(year, term);
  }

  static bool valid(String semester) {
    final match = _pattern.firstMatch(semester);
    return match != null && int.parse(match[2]!) == int.parse(match[1]!) + 1;
  }

  static String shift(String semester, int delta) {
    if (!valid(semester)) throw ArgumentError.value(semester, 'semester');
    final year = int.parse(semester.substring(0, 4));
    final index = year * 2 + int.parse(semester[10]) - 1 + delta;
    if (index < 0 || index >= 9999 * 2) throw RangeError.value(delta, 'delta');
    return _format(index ~/ 2, index % 2 + 1);
  }

  static String label(String semester) {
    if (!valid(semester)) return semester;
    return '${semester.substring(0, 9)} 学年${semester.endsWith('1') ? '上' : '下'}学期';
  }

  static String _format(int year, int term) =>
      '${year.toString().padLeft(4, '0')}-${(year + 1).toString().padLeft(4, '0')}-$term';
}
