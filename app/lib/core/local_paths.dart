enum LocalFolderManager { explorer, totalCommander }

typedef LocalPathMatch = ({int start, int end, String target});

final _drive = RegExp(r'^[a-z]:[\\/]', caseSensitive: false);
final _unc = RegExp(r'^\\\\[^\\]+\\[^\\]+');
final _invalid = RegExp(r'[\x00-\x1f<>"|?*:]', unicode: true);
final _device = RegExp(
  r'^(?:CON|PRN|AUX|NUL|COM[1-9¹²³]|LPT[1-9¹²³])(?:\.|$)',
  caseSensitive: false,
);
final _candidate = RegExp(
  r'"(?:[a-z]:[\\/]|\\\\|file://)[^"\r\n]+"|'
  r'file://[^\s<>"]+|(?:[a-z]:[\\/]|\\\\)[^\s<>"|?*:]*',
  caseSensitive: false,
);

/// Parse an absolute Windows path or its file URI representation.
String? localPathTarget(String raw) {
  var target = raw.trim();
  if (target.startsWith('"') && target.endsWith('"') && target.length > 1) {
    target = target.substring(1, target.length - 1);
  }
  if (target.toLowerCase().startsWith('file://')) {
    final uri = Uri.tryParse(target);
    if (uri == null || uri.hasQuery || uri.hasFragment || uri.userInfo.isNotEmpty ||
        uri.hasPort) return null;
    try {
      target = uri.toFilePath(windows: true);
    } on UnsupportedError {
      return null;
    } on ArgumentError {
      return null;
    } on FormatException {
      return null;
    }
  }
  target = target.replaceAll('/', '\\');
  final drive = _drive.hasMatch(target);
  if (!drive && !_unc.hasMatch(target)) return null;
  final components = target.substring(drive ? 3 : 2).split('\\');
  for (final part in components) {
    if (_invalid.hasMatch(part) || _device.hasMatch(part) ||
        (part.isNotEmpty && (part.trimRight() != part ||
            (part.endsWith('.') && part != '.' && part != '..')))) return null;
  }
  if (!drive && components.take(2).any((part) => part == '.' || part == '..')) {
    return null;
  }
  return target;
}

/// A pasted path can occupy a line by itself, including spaces. In running
/// text, quote a path containing spaces to distinguish it from prose.
Iterable<LocalPathMatch> localPathsIn(String text) sync* {
  var offset = 0;
  for (final line in text.split('\n')) {
    final trimmed = line.trim();
    final whole = localPathTarget(trimmed);
    if (whole != null) {
      final start = offset + line.indexOf(trimmed);
      yield (start: start, end: start + trimmed.length, target: whole);
    } else {
      for (final match in _candidate.allMatches(line)) {
        // Skip partial matches inside URLs, device paths and words.
        if (match.start != 0 &&
            !RegExp(r'[\s(\[=]').hasMatch(line[match.start - 1])) continue;
        if (match.end < line.length && RegExp(r'[:?*|]').hasMatch(line[match.end])) continue;
        final value = match[0]!.replaceFirst(RegExp(r'[.,;)\]]+$'), '');
        final target = localPathTarget(value);
        if (target != null) {
          yield (start: offset + match.start, end: offset + match.start + value.length,
            target: target);
        }
      }
    }
    offset += line.length + 1;
  }
}

Iterable<String> localPathsInContent(Object? value) sync* {
  if (value is String) {
    yield* localPathsIn(value).map((match) => match.target);
  } else if (value is List) {
    for (final item in value) {
      yield* localPathsInContent(item);
    }
  } else if (value is Map) {
    for (final item in value.values) {
      yield* localPathsInContent(item);
    }
  }
}
