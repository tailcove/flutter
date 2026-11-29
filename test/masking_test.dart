import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:tailcove_flutter/src/masking.dart';

/// Shared cases, kept word for word in step with the Tailcove server's masking rules.
const secretVectors = {
  'GET /reset?email=a&token=abc123&x=1': 'GET /reset?email=a&token=[redacted]&x=1',
  'level=info db_password=hunter2 user=ada': 'level=info db_password=[redacted] user=ada',
  '{"user":"ada","password":"hunter 2","ok":true}': '{"user":"ada","password":"[redacted]","ok":true}',
  '{"api_key": 12345, "n": 1}': '{"api_key": [redacted], "n": 1}',
  r'{"secret":"a\"b","n":1}': '{"secret":"[redacted]","n":1}',
  'Authorization: Bearer abc.def': 'Authorization: [redacted]',
  'Cookie: session=abc; theme=dark': 'Cookie: [redacted]; theme=dark',
  'X-Api-Key: k_123': 'X-Api-Key: [redacted]',
  'AWS_SECRET_ACCESS_KEY=wJalrXUtnFEMI/K7MDENG': 'AWS_SECRET_ACCESS_KEY=[redacted]',
  'password: too short': 'password: too short',
  'max_tokens=300 token_count=12': 'max_tokens=300 token_count=12',
  'notpassword=1 xpassword': 'notpassword=[redacted] xpassword',
};

const keyVectors = {
  'jwt eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NSJ9.c2lnbmF0dXJl.': 'jwt [key].',
  'eyJhbGciOiJub25lIn0.eyJzdWIiOiIxMjM0NSJ9.': '[key]',
  'key AKIAIOSFODNN7EXAMPLE used': 'key [key] used',
  'sk_live_51Hx2abcDEF123ghiJKL and whsec_abcdefghij1234567890XYZ': '[key] and [key]',
  'ghp_aBcDeFgHiJkLmNoPqRsTuVwXyZ0123456789': '[key]',
  'github_pat_11ABCDEFG0123456789_abcdefghijklmnopqrstuvwxyzABCDEFGHIJ': '[key]',
  'xoxb-1234567890-abcdefghij': '[key]',
  'AIzaSyA1234567890abcdefghijklmnopqrstuv': '[key]',
  'k=-----BEGIN RSA PRIVATE KEY-----\nMIIEow\nIBAAK\n-----END RSA PRIVATE KEY----- done': 'k=[key] done',
  '-----BEGIN PUBLIC KEY-----\nMIIB\n-----END PUBLIC KEY-----':
      '-----BEGIN PUBLIC KEY-----\nMIIB\n-----END PUBLIC KEY-----',
  'pk_live_51Hx2abcDEF123ghiJKL': 'pk_live_51Hx2abcDEF123ghiJKL',
  'eyJ is not a token, AKIA too short, sk_live_x': 'eyJ is not a token, AKIA too short, sk_live_x',
};

void main() {
  final masker = SecretMasker();

  group('isSecretKey', () {
    for (final key in [
      'DB_PASSWORD',
      'x-api-key',
      'apiKey',
      'aws.secret_access_key',
      'Set-Cookie',
      'csrf_token',
      'client_secret',
      'privateKey',
      'pwd',
      'cookies',
    ]) {
      test('$key is secret', () => expect(masker.isSecretKey(key), isTrue));
    }

    for (final key in [
      'max_tokens',
      'token_count',
      'password_changed_at',
      'user',
      'secretary',
      'tokens',
      'has_password_reset',
      'session_id',
      'sessionId',
      '',
    ]) {
      test('"$key" is not secret', () => expect(masker.isSecretKey(key), isFalse));
    }

    test('a name longer than 64 characters is not secret', () {
      expect(masker.isSecretKey('${'a' * 57}_password'), isFalse);
      expect(masker.isSecretKey('${'a' * 56}password'), isTrue);
    });
  });

  group('secrets in text', () {
    secretVectors.forEach((input, expected) {
      test(input, () => expect(masker.maskText(input), expected));
    });
  });

  group('already masked values', () {
    test('are left as they are', () {
      expect(masker.maskText('GET /reset?token=[redacted]&x=1'), 'GET /reset?token=[redacted]&x=1');
      expect(masker.maskText('api_key=[key] next'), 'api_key=[key] next');
      expect(masker.maskText('{"password":"[redacted]","n":1}'), '{"password":"[redacted]","n":1}');
    });

    test('masking twice changes nothing, over every shared case', () {
      for (final input in [...secretVectors.keys, ...keyVectors.keys, 'GET /login?token=abc123']) {
        final once = masker.maskText(input);

        expect(masker.maskText(once), once, reason: input);
      }
    });
  });

  group('keys in text', () {
    keyVectors.forEach((input, expected) {
      test(input.replaceAll('\n', r'\n'), () => expect(masker.maskText(input), expected));
    });

    test('a private key block without an END line is taken up to 16 KiB', () {
      final text = 'k=-----BEGIN PRIVATE KEY-----\n${'A' * 20000}';

      expect(masker.maskText(text), 'k=[key]${'A' * (20000 - 16383)}');
    });
  });

  group('context', () {
    test('the shared context case', () {
      final context = jsonDecode('{"request":{"headers":{"Authorization":"Bearer abc","Accept":"json"},'
          '"cookies":{"sid":"x","theme":"dark"}},"user":{"id":7,"DB_PASSWORD":1234,"has_password":true,'
          '"api_key":null},"note":"key sk_live_51Hx2abcDEF123ghiJKL here","max_tokens":300}') as Map<String, Object?>;
      final before = jsonEncode(context);

      expect(masker.maskText('GET /login?token=abc123'), 'GET /login?token=[redacted]');
      expect(
        jsonEncode(masker.maskContext(context)),
        '{"request":{"headers":{"Authorization":"[redacted]","Accept":"json"},"cookies":"[redacted]"},'
        '"user":{"id":7,"DB_PASSWORD":"[redacted]","has_password":true,"api_key":null},'
        '"note":"key [key] here","max_tokens":300}',
      );
      expect(jsonEncode(context), before, reason: 'the caller\'s map is never changed');
    });

    test('lists are walked, and their strings get the text rules', () {
      final masked = masker.maskContext({
        'trace': ['at login (token=abc123)', 42, null, true],
        'items': [
          {'password': 'x', 'name': 'ada'},
        ],
      });

      expect(masked['trace'], ['at login (token=[redacted])', 42, null, true]);
      expect(masked['items'], [
        {'password': '[redacted]', 'name': 'ada'},
      ]);
    });

    test('a secret key loses numbers, maps and lists whole, and keeps null and booleans', () {
      expect(
        masker.maskContext({
          'token': 12,
          'secret': {'a': 1},
          'api_keys': 'x',
          'passwords': ['a'],
          'client_secret': ['a', 'b'],
          'password': false,
          'jwt': null,
        }),
        {
          'token': '[redacted]',
          'secret': '[redacted]',
          'api_keys': 'x',
          'passwords': ['a'],
          'client_secret': '[redacted]',
          'password': false,
          'jwt': null,
        },
      );
    });

    test('levels past a depth of 32 are passed on as they are', () {
      Map<String, Object?> nest(int levels) {
        Map<String, Object?> node = {'password': 'deep', 'note': 'token=abc'};
        for (var i = 0; i < levels; i++) {
          node = {'n': node};
        }
        return node;
      }

      Map<String, Object?> leaf(Map<String, Object?> node) {
        var current = node;
        while (current['n'] != null) {
          current = current['n'] as Map<String, Object?>;
        }
        return current;
      }

      expect(leaf(masker.maskContext(nest(31))), {'password': '[redacted]', 'note': 'token=[redacted]'});
      expect(leaf(masker.maskContext(nest(32))), {'password': 'deep', 'note': 'token=abc'});
    });

    test('copyLine makes a deep copy', () {
      final line = <String, Object?>{
        'message': 'm',
        'context': {
          'a': [
            {'b': 1},
          ],
        },
      };
      final copy = copyLine(line);
      (((copy['context'] as Map)['a'] as List).first as Map)['b'] = 2;

      expect((((line['context'] as Map)['a'] as List).first as Map)['b'], 1);
    });
  });

  group('extra secret keys', () {
    final custom = SecretMasker(['customer_ssn']);

    test('are matched as whole names in any spelling', () {
      expect(custom.isSecretKey('customer_ssn'), isTrue);
      expect(custom.isSecretKey('customerSsn'), isTrue);
      expect(custom.isSecretKey('CUSTOMER-SSN'), isTrue);
      expect(custom.isSecretKey('old_customer_ssn'), isFalse);
      expect(custom.isSecretKey('ssn'), isFalse);
    });

    test('are masked in a context and in text', () {
      expect(custom.maskContext({'customer_ssn': '123-45-6789', 'id': 1}), {'customer_ssn': '[redacted]', 'id': 1});
      expect(custom.maskText('customer_ssn=123-45-6789 ok'), 'customer_ssn=[redacted] ok');
      expect(custom.maskText('customerSsn=123-45-6789 ok'), 'customerSsn=[redacted] ok');
      expect(masker.maskText('customer_ssn=123-45-6789 ok'), 'customer_ssn=123-45-6789 ok');
    });
  });

  group('hostile input', () {
    final inputs = {
      'password=': 'password=',
      '"token": "': '"token": "',
      'eyJ': 'eyJ',
      '-----BEGIN ': '-----BEGIN ',
      'BEGIN RSA PRIVATE KEY': '-----BEGIN RSA PRIVATE KEY-----',
      'Authorization: Bearer ': 'Authorization: Bearer ',
    };

    inputs.forEach((name, unit) {
      test('200 KB of $name finishes in well under a second', () {
        final text = unit * (200 * 1024 ~/ unit.length);
        final watch = Stopwatch()..start();

        masker.maskText(text);
        masker.maskContext({
          'note': text,
          'list': [text]
        });

        expect(watch.elapsedMilliseconds, lessThan(1000));
      });
    });
  });

  test('an ordinary line comes back as the same string', () {
    const line = 'GET /api/orders 200 in 12ms for user 42';

    expect(identical(masker.maskText(line), line), isTrue);
  });
}
