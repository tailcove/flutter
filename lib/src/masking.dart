/// Masks secrets in a line before it leaves the app, with the same rules and placeholders the Tailcove server uses.
///
/// Two text passes, in this order:
/// - **keys**: credentials known by their shape (JWTs, AWS access key ids, Google API keys, Stripe secret and webhook
///   keys, GitHub and Slack tokens, `-----BEGIN … PRIVATE KEY-----` blocks) become `[key]`;
/// - **secrets**: the value after a key that names a secret (`password=…`, `?token=…`, `"api_key": …`,
///   `Authorization: …`) becomes `[redacted]`. A bare `password: too short` in prose is left alone.
///
/// In a context the key itself is checked too: a key that names a secret loses its whole value (a nested map or list
/// included), unless the value is null or a boolean (`has_password: true` says nothing secret).
///
/// Every scan here is hand-written and linear in the text, with no regular expressions, and each pass first checks
/// for a few substrings so an ordinary line is returned untouched without being scanned.
library;

/// What a secret value becomes.
const String redactedPlaceholder = '[redacted]';

/// What a credential found by its shape becomes.
const String keyPlaceholder = '[key]';

/// The message sent instead when masking itself failed, so nothing unmasked goes out.
const String maskingFailedPlaceholder = '[redacted: masking failed]';

const int _maxKey = 64;
const int _maxSecret = 512;
const int _maxRun = 4096;
const int _maxPem = 16384;
const int _maxHeader = 80;
const int _maxDepth = 32;

/// A key that names a secret holds one of these (case aside); a text with none of them has nothing for `secrets`.
const List<String> _secretHints = [
  'pass',
  'pwd',
  'secret',
  'token',
  'key',
  'auth',
  'cookie',
  'jwt',
  'session',
  'credential',
  'dsn',
  'connection',
  'signature',
];

/// Every shape `keys` knows starts with one of these; a text with none of them has nothing for it.
const List<String> _keyHints = [
  'eyJ',
  'AKIA',
  'ASIA',
  'AGPA',
  'AIDA',
  'AROA',
  'ANPA',
  'ANVA',
  'AIPA',
  'AIza',
  'sk_live_',
  'sk_test_',
  'rk_live_',
  'rk_test_',
  'whsec_',
  'ghp_',
  'gho_',
  'ghu_',
  'ghs_',
  'ghr_',
  'github_pat_',
  'xox',
  '-----BEGIN ',
];

/// Key names (lower case, without `-`, `_`, `.` and spaces) that hold a secret whole.
const Set<String> _secretNames = {
  'pwd',
  'pass',
  'passphrase',
  'auth',
  'cookies',
  'setcookie',
  'jwt',
  'credentials',
  'credential',
  'dsn',
  'connectionstring',
};

/// Key names ending in one of these hold a secret: `db_password`, `x-api-key`, `csrf_token`, `aws_secret_access_key`.
const List<String> _secretSuffixes = [
  'password',
  'passwd',
  'secret',
  'token',
  'apikey',
  'privatekey',
  'secretkey',
  'accesskey',
  'secretaccesskey',
  'authorization',
  'cookie',
  'signature',
];

/// Headers that carry a credential, whose value is taken after a bare `Name: `.
const Set<String> _credentialHeaders = {
  'authorization',
  'proxyauthorization',
  'cookie',
  'setcookie',
  'xapikey',
  'apikey',
  'xauthtoken',
};

const Map<String, int> _prefixedKeys = {
  'sk_live_': 10,
  'sk_test_': 10,
  'rk_live_': 10,
  'rk_test_': 10,
  'whsec_': 20,
  'ghp_': 30,
  'gho_': 30,
  'ghu_': 30,
  'ghs_': 30,
  'ghr_': 30,
};

const Set<String> _awsKinds = {'AKIA', 'ASIA', 'AGPA', 'AIDA', 'AROA', 'ANPA', 'ANVA', 'AIPA'};

const int _space = 0x20;
const int _tab = 0x09;
const int _lf = 0x0A;
const int _cr = 0x0D;
const int _doubleQuote = 0x22;
const int _singleQuote = 0x27;
const int _backslash = 0x5C;
const int _equals = 0x3D;
const int _colon = 0x3A;
const int _dot = 0x2E;
const int _dash = 0x2D;
const int _underscore = 0x5F;
const int _comma = 0x2C;
const int _semicolon = 0x3B;
const int _ampersand = 0x26;
const int _closeBrace = 0x7D;
const int _closeBracket = 0x5D;
const int _closeParen = 0x29;

/// Masks secrets in messages and contexts. Pure Dart, safe to share, and cheap on a line with nothing to mask.
class SecretMasker {
  /// [secretKeys] are extra key names to treat as secret, compared the same way as the built-in ones and matched as
  /// whole names.
  SecretMasker([Iterable<String> secretKeys = const []]) {
    for (final key in secretKeys) {
      final name = _normalize(key);

      if (name.isEmpty) {
        continue;
      }

      _extraNames.add(name);

      // The last word of the name, so `customer_ssn` is still looked for in `customerSsn=…` or `CUSTOMER-SSN: …`.
      final hint = _lastWord(key);
      _extraHints.add(hint.isEmpty ? name : hint);
    }
  }

  final Set<String> _extraNames = {};
  final Set<String> _extraHints = {};

  /// Whether [key] names a secret: compared without case, `-`, `_`, `.` or spaces, against whole names and endings, so
  /// `DB_PASSWORD`, `x-api-key`, `aws.secret_access_key` and `Set-Cookie` count and `max_tokens`, `token_count` or
  /// `password_changed_at` do not.
  bool isSecretKey(String key) {
    if (key.isEmpty || key.length > _maxKey || _utf8Length(key) > _maxKey) {
      return false;
    }

    final name = _normalize(key);

    if (_secretNames.contains(name) || _extraNames.contains(name)) {
      return true;
    }

    for (final suffix in _secretSuffixes) {
      if (name.endsWith(suffix)) {
        return true;
      }
    }

    return false;
  }

  /// Masks a message or any other text: credentials known by their shape first, then values after secret keys.
  String maskText(String text) {
    if (text.isEmpty) {
      return text;
    }

    return _secrets(_keys(text));
  }

  /// A masked copy of [context]; the map passed in is never changed.
  Map<String, Object?> maskContext(Map<String, Object?> context) {
    final masked = _walk(context, 1);

    return masked is Map<String, Object?> ? masked : Map<String, Object?>.from(masked as Map);
  }

  Object? _walk(Object? node, int depth) {
    if (node is String) {
      return maskText(node);
    }

    // Past the depth cap a level is passed on as it is.
    if (depth > _maxDepth) {
      return node;
    }

    if (node is Map) {
      final copy = node is Map<String, Object?> ? <String, Object?>{} : <Object?, Object?>{};

      node.forEach((key, value) {
        if (key is String && value != null && value is! bool && isSecretKey(key)) {
          copy[key] = redactedPlaceholder;
        } else {
          copy[key] = _walk(value, depth + 1);
        }
      });

      return copy;
    }

    if (node is List) {
      return [for (final item in node) _walk(item, depth + 1)];
    }

    return node;
  }

  bool _mayHoldSecret(String text) {
    final lower = text.toLowerCase();

    for (final hint in _secretHints) {
      if (lower.contains(hint)) {
        return true;
      }
    }

    for (final hint in _extraHints) {
      if (lower.contains(hint)) {
        return true;
      }
    }

    return false;
  }

  /// `key=value`, `"key": "value"` and `Authorization: value` where the key names a secret. One pass: each word is
  /// read once, and a value once.
  String _secrets(String text) {
    if (!_mayHoldSecret(text)) {
      return text;
    }

    final length = text.length;
    StringBuffer? out;
    var offset = 0;
    var i = 0;

    while (i < length) {
      while (i < length && !_isWordChar(text.codeUnitAt(i))) {
        i++;
      }

      if (i >= length) {
        break;
      }

      final start = i;

      while (i < length && _isWordChar(text.codeUnitAt(i))) {
        i++;
      }

      if (i - start > _maxKey) {
        continue;
      }

      final key = text.substring(start, i);

      if (!isSecretKey(key)) {
        continue;
      }

      final before = start > 0 ? text.codeUnitAt(start - 1) : 0;
      final keyQuoted = before == _doubleQuote || before == _singleQuote;
      var j = i;

      if (keyQuoted && j < length && text.codeUnitAt(j) == before) {
        j++;
      }

      while (j < length && text.codeUnitAt(j) == _space) {
        j++;
      }

      if (j >= length || (text.codeUnitAt(j) != _equals && text.codeUnitAt(j) != _colon)) {
        continue;
      }

      final colon = text.codeUnitAt(j) == _colon;
      j++;

      while (j < length && text.codeUnitAt(j) == _space) {
        j++;
      }

      final next = j < length ? text.codeUnitAt(j) : 0;
      final quote = next == _doubleQuote || next == _singleQuote ? next : null;
      final header = _credentialHeaders.contains(_normalize(key));

      // A colon in prose ("password: too short") is not a value; JSON, quoted values and credential headers are.
      if (colon && !keyQuoted && quote == null && !header) {
        continue;
      }

      final valueStart = quote == null ? j : j + 1;
      var valueEnd = valueStart;

      // Already masked (by an earlier pass, or by the app): left exactly as it is, so masking twice changes nothing.
      final masked = text.startsWith(redactedPlaceholder, valueStart)
          ? redactedPlaceholder
          : (text.startsWith(keyPlaceholder, valueStart) ? keyPlaceholder : null);

      if (masked != null) {
        final skipTo = valueStart + masked.length;

        if (skipTo > i) {
          i = skipTo;
        }

        continue;
      }

      if (quote != null) {
        while (valueEnd < length && valueEnd - valueStart < _maxSecret && text.codeUnitAt(valueEnd) != quote) {
          valueEnd += text.codeUnitAt(valueEnd) == _backslash && valueEnd + 1 < length ? 2 : 1;
        }
      } else {
        // A header's scheme word ("Bearer abc", "Basic abc") goes with its credential.
        if (header) {
          final scheme = _asciiLower(text.substring(valueStart, _min(valueStart + 7, length)));

          if (scheme.startsWith('bearer ')) {
            valueEnd += 7;
          } else if (scheme.startsWith('basic ')) {
            valueEnd += 6;
          }
        }

        while (
            valueEnd < length && valueEnd - valueStart < _maxSecret && !_endsValue(text.codeUnitAt(valueEnd), header)) {
          valueEnd++;
        }
      }

      valueEnd = _min(valueEnd, length);

      if (valueEnd > valueStart) {
        (out ??= StringBuffer())
          ..write(text.substring(offset, valueStart))
          ..write(redactedPlaceholder);
        offset = valueEnd;
      }

      if (valueEnd > i) {
        i = valueEnd;
      }
    }

    if (out == null) {
      return text;
    }

    out.write(text.substring(offset));

    return out.toString();
  }

  /// Credentials known by their shape, and private key blocks.
  String _keys(String input) {
    if (!_containsAny(input, _keyHints)) {
      return input;
    }

    final text = _pemBlocks(input);
    final length = text.length;
    StringBuffer? out;
    var offset = 0;
    var i = 0;

    while (i < length) {
      while (i < length && !_isWordChar(text.codeUnitAt(i))) {
        i++;
      }

      if (i >= length) {
        break;
      }

      final start = i;

      while (i < length && _isWordChar(text.codeUnitAt(i))) {
        i++;
      }

      var end = i;

      // A full stop or a dash that ends a sentence is not part of the key.
      while (end > start && (text.codeUnitAt(end - 1) == _dot || text.codeUnitAt(end - 1) == _dash)) {
        end--;
      }

      if (end - start > _maxRun) {
        continue;
      }

      // An unsigned JWT ends in its own dot (an empty signature): give it back.
      if (end < i && text.codeUnitAt(end) == _dot && text.startsWith('eyJ', start) && _dots(text, start, end) == 1) {
        end++;
      }

      if (end - start <= _maxRun && _isKnownKey(text.substring(start, end))) {
        (out ??= StringBuffer())
          ..write(text.substring(offset, start))
          ..write(keyPlaceholder);
        offset = end;
      }
    }

    if (out == null) {
      return text;
    }

    out.write(text.substring(offset));

    return out.toString();
  }
}

bool _isKnownKey(String run) {
  final length = run.length;

  if (length < 16) {
    return false;
  }

  // A JWT: three base64url parts, the first two at least 10 long, the header starting `eyJ` ({").
  if (run.startsWith('eyJ')) {
    final parts = run.split('.');

    return parts.length == 3 &&
        parts[0].length >= 10 &&
        parts[1].length >= 10 &&
        _isBase64Url(parts[0]) &&
        _isBase64Url(parts[1]) &&
        (parts[2].isEmpty || _isBase64Url(parts[2]));
  }

  // An AWS access key id: a four-letter kind and 16 upper-case letters or digits.
  if (length == 20 && _awsKinds.contains(run.substring(0, 4))) {
    for (var i = 4; i < length; i++) {
      final c = run.codeUnitAt(i);

      if (!_isUpper(c) && !_isDigit(c)) {
        return false;
      }
    }

    return true;
  }

  // A Google API key: AIza and 35 more.
  if (length == 39 && run.startsWith('AIza')) {
    return _isBase64Url(run.substring(4));
  }

  for (final entry in _prefixedKeys.entries) {
    if (run.startsWith(entry.key)) {
      final rest = run.substring(entry.key.length);

      return rest.length >= entry.value && _isAlnum(rest, const {});
    }
  }

  if (run.startsWith('github_pat_')) {
    final rest = run.substring(11);

    return rest.length >= 40 && _isAlnum(rest, const {_underscore});
  }

  // A Slack token: xoxb-, xoxp-, xoxa-, xoxr-, xoxs-.
  if (run.startsWith('xox') && 'bpars'.contains(run[3]) && run.codeUnitAt(4) == _dash) {
    return _isAlnum(run.substring(5), const {_dash});
  }

  return false;
}

bool _isBase64Url(String part) => _isAlnum(part, const {_dash, _underscore});

/// Whether [text] is ASCII letters and digits, with the [allowed] extras, and holds at least one letter or digit.
bool _isAlnum(String text, Set<int> allowed) {
  var any = false;

  for (var i = 0; i < text.length; i++) {
    final c = text.codeUnitAt(i);

    if (_isUpper(c) || _isLowerCase(c) || _isDigit(c)) {
      any = true;
    } else if (!allowed.contains(c)) {
      return false;
    }
  }

  return any;
}

/// `-----BEGIN … PRIVATE KEY-----` up to its END line (or up to 16 KiB when it has none) becomes `[key]`.
String _pemBlocks(String text) {
  const begin = '-----BEGIN ';

  if (!text.contains(begin)) {
    return text;
  }

  final length = text.length;
  final out = StringBuffer();
  var offset = 0;
  int at;

  while ((at = text.indexOf(begin, offset)) != -1) {
    final headerFrom = at + begin.length;
    final header = text.substring(headerFrom, _min(headerFrom + _maxHeader, length)).indexOf('-----');
    final headerEnd = header == -1 ? -1 : headerFrom + header;

    if (headerEnd == -1 || !text.substring(at, headerEnd).endsWith('PRIVATE KEY')) {
      out.write(text.substring(offset, headerFrom));
      offset = headerFrom;

      continue;
    }

    final windowFrom = headerEnd + 5;
    final window = text.substring(windowFrom, _min(windowFrom + _maxPem, length));
    final endAt = window.indexOf('-----END ');
    final close = endAt == -1 ? -1 : window.indexOf('-----', endAt + 9);
    final stop = close == -1 ? windowFrom + window.length : windowFrom + close + 5;

    out
      ..write(text.substring(offset, at))
      ..write(keyPlaceholder);
    offset = stop;
  }

  out.write(text.substring(offset));

  return out.toString();
}

bool _containsAny(String text, List<String> needles) {
  for (final needle in needles) {
    if (text.contains(needle)) {
      return true;
    }
  }

  return false;
}

int _dots(String text, int start, int end) {
  var count = 0;

  for (var i = start; i < end; i++) {
    if (text.codeUnitAt(i) == _dot) {
      count++;
    }
  }

  return count;
}

bool _endsValue(int c, bool header) {
  switch (c) {
    case _space || _tab || _cr || _lf || _comma || _semicolon || _ampersand || _doubleQuote || _singleQuote:
      return true;
    case _closeBrace || _closeBracket || _closeParen:
      return !header;
    default:
      return false;
  }
}

/// Lower case (ASCII only) without `-`, `_`, `.` and spaces: `X-Api-Key` and `x_api_key` both become `xapikey`.
String _normalize(String key) {
  final units = <int>[];

  for (var i = 0; i < key.length; i++) {
    final c = key.codeUnitAt(i);

    if (c == _dash || c == _underscore || c == _dot || c == _space) {
      continue;
    }

    units.add(_isUpper(c) ? c + 32 : c);
  }

  return String.fromCharCodes(units);
}

/// The last word of a key name, split at `-`, `_`, `.`, spaces and lower-to-upper case changes, in lower case.
String _lastWord(String key) {
  var end = key.length;

  while (end > 0 && _isSeparator(key.codeUnitAt(end - 1))) {
    end--;
  }

  var start = end;

  while (start > 0) {
    final c = key.codeUnitAt(start - 1);

    if (_isSeparator(c)) {
      break;
    }

    start--;

    if (_isUpper(c) && start > 0 && _isLowerCase(key.codeUnitAt(start - 1))) {
      break;
    }
  }

  return _asciiLower(key.substring(start, end));
}

String _asciiLower(String text) {
  for (var i = 0; i < text.length; i++) {
    if (_isUpper(text.codeUnitAt(i))) {
      return String.fromCharCodes([
        for (var k = 0; k < text.length; k++)
          _isUpper(text.codeUnitAt(k)) ? text.codeUnitAt(k) + 32 : text.codeUnitAt(k),
      ]);
    }
  }

  return text;
}

/// The length of [text] in UTF-8 bytes, as the server measures a key.
int _utf8Length(String text) {
  var bytes = 0;

  for (var i = 0; i < text.length; i++) {
    final c = text.codeUnitAt(i);

    if (c < 0x80) {
      bytes += 1;
    } else if (c < 0x800) {
      bytes += 2;
    } else if (c >= 0xD800 && c <= 0xDFFF) {
      // Each half of a surrogate pair: four bytes for the pair.
      bytes += 2;
    } else {
      bytes += 3;
    }
  }

  return bytes;
}

bool _isSeparator(int c) => c == _dash || c == _underscore || c == _dot || c == _space;

bool _isWordChar(int c) => _isUpper(c) || _isLowerCase(c) || _isDigit(c) || c == _underscore || c == _dash || c == _dot;

bool _isUpper(int c) => c >= 0x41 && c <= 0x5A;

bool _isLowerCase(int c) => c >= 0x61 && c <= 0x7A;

bool _isDigit(int c) => c >= 0x30 && c <= 0x39;

int _min(int a, int b) => a < b ? a : b;

/// A deep copy of a line (maps and lists, down to the depth cap), so a `beforeSend` hook that changes the line and then
/// throws cannot change what is sent.
Map<String, Object?> copyLine(Map<String, Object?> line) => _copy(line, 1) as Map<String, Object?>;

Object? _copy(Object? node, int depth) {
  if (depth > _maxDepth) {
    return node;
  }

  if (node is Map) {
    final copy = node is Map<String, Object?> ? <String, Object?>{} : <Object?, Object?>{};
    node.forEach((key, value) => copy[key] = _copy(value, depth + 1));

    return copy;
  }

  if (node is List) {
    return [for (final item in node) _copy(item, depth + 1)];
  }

  return node;
}
