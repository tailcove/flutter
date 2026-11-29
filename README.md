<a href="https://tailcove.dev/docs/sending-logs/flutter"><picture><source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/tailcove/.github/main/profile/assets/packages/flutter-dark.svg"><source media="(prefers-color-scheme: light)" srcset="https://raw.githubusercontent.com/tailcove/.github/main/profile/assets/packages/flutter-light.svg"><img alt="tailcove_flutter: Tailcove for Flutter. Version, platforms and license." src="https://raw.githubusercontent.com/tailcove/.github/main/profile/assets/packages/flutter-dark.svg" width="100%"></picture></a>

<p align="center">
  <a href="https://tailcove.dev/docs/sending-logs/flutter">Documentation</a> &nbsp;·&nbsp;
  <a href="https://tailcove.dev/register">Get started free</a> &nbsp;·&nbsp;
  <a href="https://pub.dev/packages/tailcove_flutter">View on pub.dev</a> &nbsp;·&nbsp;
  <a href="https://github.com/tailcove/flutter/issues/new/choose">Report a bug</a>
</p>

<h3 align="center">Send logs and Dart and Flutter errors from your Flutter app to Tailcove.</h3>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/tailcove/.github/main/profile/assets/packages/features-flutter-dark.svg">
  <source media="(prefers-color-scheme: light)" srcset="https://raw.githubusercontent.com/tailcove/.github/main/profile/assets/packages/features-flutter-light.svg">
  <img alt="tailcove_flutter features" src="https://raw.githubusercontent.com/tailcove/.github/main/profile/assets/packages/features-flutter-dark.svg" width="100%">
</picture>

## Install

```bash
flutter pub add tailcove_flutter
```

Works on iOS, Android, macOS, Windows and Linux. On the web it sends, but cannot keep unsent lines across reloads.

## Quick start

**1. Get an app key.** In your [Tailcove dashboard](https://tailcove.dev), open your source's **Settings** tab, generate a key under **Mobile apps**, and add your app's iOS bundle id or Android package name (for example `com.acme.shop`, or `com.acme.*` for all of them).

> The app key ships inside your app, so it is **public by design**. It only works for the app ids you allowed, and it has its own rate limit, so a copied key cannot use up your source's quota. It is not the server-side ingest token, which must stay secret.

**2. Wrap `runApp`.** `Tailcove.runApp` sets up Flutter, starts the client and hooks Flutter's error handlers, then runs your app:

```dart
import 'package:flutter/widgets.dart';
import 'package:tailcove_flutter/tailcove_flutter.dart';

void main() {
  Tailcove.runApp(
    const TailcoveOptions(
      appKey: 'tca_your_app_key',
      appId: 'com.acme.shop',
      release: '2.4.0',
      environment: 'production',
    ),
    () => runApp(const MyApp()),
  );
}
```

**3. Log.**

```dart
Tailcove.instance.info('Checkout opened', {'items': 3});
Tailcove.instance.warning('Slow image load', {'ms': 2400});
Tailcove.instance.error('Payment failed', {'provider': 'stripe'});
```

## Errors

Flutter errors (build, layout and paint failures, through `FlutterError.onError`) and uncaught Dart errors (through `PlatformDispatcher.instance.onError`) are reported on their own as `error` lines, with the exception (class, message, location, stack) and the last 20 log calls before it. Tailcove groups them into issues. The handlers you had before keep running, so the red screen and console output in debug builds stay as they were.

Report an error you caught yourself:

```dart
try {
  await placeOrder();
} catch (error, stack) {
  Tailcove.instance.captureException(error, stackTrace: stack, context: {'orderId': orderId});
}
```

Route changes become breadcrumbs with the navigator observer:

```dart
// On your MaterialApp, CupertinoApp or WidgetsApp:
navigatorObservers: [TailcoveNavigatorObserver()],
```

Add a step without sending a line: `Tailcove.instance.addBreadcrumb('Tapped pay')`.

Native crashes in the iOS or Android host code are outside Dart. For those, add the Sentry Flutter SDK and point it at the DSN from your source's **Error tracking** section.

## Users and context

```dart
Tailcove.instance.setUser(user.id);            // only the id is sent, never a name or email
Tailcove.instance.setContext({'plan': 'pro'}); // on every following line
Tailcove.instance.setUser(null);               // on sign-out
```

## Secrets stay in the app

Passwords, tokens and API keys are masked on the device, before a line is queued, so they never cross the network. That covers the message, every string in the context, and errors the client reports for you, stack included.

- A value after a key that names a secret becomes `[redacted]`: `password=hunter2`, `?token=abc123`, `"api_key": "..."`, `Authorization: Bearer ...`, `Cookie: ...`.
- In the context, a key like `password`, `db_password`, `apiKey`, `client_secret` or `cookies` loses its whole value, even a nested map or list. `null` and `true`/`false` stay, so `has_password: true` still reads fine.
- Credentials you can tell by their shape become `[key]` wherever they are: JWTs, AWS access key ids, Stripe secret and webhook keys, GitHub and Slack tokens, Google API keys and private key blocks.

Names like `max_tokens`, `token_count` or `password_changed_at` aren't touched, and neither is a bare `password: too short` in a sentence. The rules are the same ones the Tailcove server uses.

Add your own key names with `secretKeys`. They match whole names, ignoring case, `-`, `_`, `.` and spaces, so `customer_ssn` also catches `customerSsn` and `CUSTOMER-SSN`.

For anything else, `beforeSend` gets each line after masking. Change it and return it, or return `null` to drop it:

```dart
TailcoveOptions(
  appKey: 'tca_your_app_key',
  appId: 'com.acme.shop',
  secretKeys: ['customer_ssn'],
  beforeSend: (line) {
    if (line['level'] == 'debug') return null; // keep debug lines on the device
    (line['context'] as Map<String, Object?>).remove('cart');
    return line;
  },
)
```

If `beforeSend` throws, the line still goes out, masked, and the error goes to `onError`. A dropped line isn't kept as a breadcrumb either.

## What gets added automatically

- `app.id` and `app.version`: your app id and `release`
- `os.name` and `os.version`
- `runtime`: the Dart version
- `environment`: when you set it
- `session_id`: a random id for this launch
- `host`: the OS name (`ios`, `android`, ...)

## Options

- `appKey` (required): the source's app key.
- `appId` (required): the app's bundle id or package name, as allowed in Settings.
- `endpoint`: defaults to `https://ingest.tailcove.dev/api/v1/app/logs`. Change it only if you self-host.
- `release`, `environment`, `context`: added to every line.
- `batchSize`: send once this many lines are waiting. Default `50`.
- `flushInterval`: send this long after the first waiting line. Default 5 seconds.
- `maxQueueSize`: lines kept while offline; past it the oldest go first. Default `1000`.
- `timeout`: how long one delivery attempt may take. Default 10 seconds.
- `storage`: where the queue is kept between launches. Defaults to a file in the app's support directory.
- `persistQueue`: set `false` to keep the queue in memory only.
- `captureErrors`: report Flutter and uncaught Dart errors. Default `true`.
- `traceLimit`: stack frames kept per error. Default `20`.
- `enabled`: set `false` to turn the client off, for example in tests.
- `onError`: called when a batch cannot be sent or is refused. Failures are otherwise silent.
- `maskSecrets`: mask secrets before a line is queued. Default `true`. Set `false` to send lines exactly as written.
- `secretKeys`: extra key names to treat as secret, on top of the built-in ones.
- `beforeSend`: called with each line after masking. Return it (changed or not) to send it, or `null` to drop it.

## How delivery works

Lines wait in a queue and go out in batches, when `batchSize` is reached, `flushInterval` after the first one, or when the app goes to the background. A line leaves the queue only once Tailcove has accepted it. If the device is offline or the server asks it to slow down, the batch stays queued and is tried again with backoff (honouring `Retry-After`), and the queue file means lines written just before the app was killed go out on the next launch. A batch refused for good, for example after the key was revoked, is dropped and reported to `onError`. Nothing the client does throws into your app.

`await Tailcove.instance.flush()` sends now, and `await Tailcove.instance.close()` sends, saves and lets go of the handlers.

## Help and feedback


- **Docs:** [tailcove.dev/docs/sending-logs/flutter](https://tailcove.dev/docs/sending-logs/flutter)
- **Bugs and feature requests:** [open an issue](https://github.com/tailcove/flutter/issues/new/choose)
- **Security problems:** please email **security@tailcove.dev** instead of opening a public issue.

<br>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/tailcove/.github/main/profile/assets/packages/footer-dark.svg">
  <source media="(prefers-color-scheme: light)" srcset="https://raw.githubusercontent.com/tailcove/.github/main/profile/assets/packages/footer-light.svg">
  <img alt="Tailcove." src="https://raw.githubusercontent.com/tailcove/.github/main/profile/assets/packages/footer-dark.svg" width="100%">
</picture>

<p align="center">
  <a href="https://tailcove.dev/docs/sending-logs/flutter">Documentation</a> &nbsp;·&nbsp;
  <a href="https://tailcove.dev/register">Get started free</a> &nbsp;·&nbsp;
  <a href="https://pub.dev/packages/tailcove_flutter">View on pub.dev</a>
</p>
