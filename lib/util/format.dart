String _two(int n) => n.toString().padLeft(2, '0');

const _months = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec', //
];

/// "24 Dec 2026"
String formatDate(DateTime d) => '${d.day} ${_months[d.month - 1]} ${d.year}';

/// A package's build date, "2024-06" or "2024-06-03", the way [formatDate]
/// writes it. Anything else stays as it is.
String formatBuilt(String built) {
  final match = RegExp(r'^(\d{4})-(\d{1,2})(?:-(\d{1,2}))?$').firstMatch(built);
  final month = int.parse(match?.group(2) ?? '0');
  if (match == null || month < 1 || month > 12) return built;
  final day = match.group(3);
  return [
    if (day != null) '${int.parse(day)}',
    _months[month - 1],
    match.group(1),
  ].join(' ');
}

String formatDateTime(int millis) {
  final d = DateTime.fromMillisecondsSinceEpoch(millis);
  return '${formatDate(d)} ${_two(d.hour)}:${_two(d.minute)}';
}

String formatBytes(int bytes) {
  final mb = bytes / (1024 * 1024);
  if (mb >= 1024) return '${(mb / 1024).toStringAsFixed(1)} GB';
  if (mb >= 10) return '${mb.round()} MB';
  if (mb >= 1) return '${mb.toStringAsFixed(1)} MB';
  return '${(bytes / 1024).ceil()} KB';
}
