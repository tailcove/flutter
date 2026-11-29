import 'package:http/http.dart' as http;

import 'storage.dart';

/// Called with each line, after secrets were masked, just before it is queued. Return the line (changed or not) to
/// send it, or null to drop it.
typedef TailcoveBeforeSend = Map<String, Object?>? Function(Map<String, Object?> line);

/// The levels the ingest endpoint understands. Anything else becomes `info`, as on the server.
enum TailcoveLevel { debug, info, notice, warning, error, critical, alert, emergency }

/// How the client is set up. Only [appKey] and [appId] are required.
class TailcoveOptions {
  const TailcoveOptions({
    required this.appKey,
    required this.appId,
    this.endpoint = 'https://ingest.tailcove.dev/api/v1/app/logs',
    this.release,
    this.environment,
    this.context = const {},
    this.batchSize = 50,
    this.flushInterval = const Duration(seconds: 5),
    this.maxQueueSize = 1000,
    this.timeout = const Duration(seconds: 10),
    this.storage,
    this.persistQueue = true,
    this.captureErrors = true,
    this.traceLimit = 20,
    this.enabled = true,
    this.onError,
    this.httpClient,
    this.maskSecrets = true,
    this.secretKeys = const [],
    this.beforeSend,
  });

  /// The source's app key (Settings > Mobile apps). It ships inside the app: public by design.
  final String appKey;

  /// The app's iOS bundle id or Android package name. It must be one of the app ids allowed for the key.
  final String appId;

  /// Where batches go. Change it only if you self-host.
  final String endpoint;

  /// The app version, added to every line as `app.version`.
  final String? release;

  /// `production`, `staging` and the like, added to every line.
  final String? environment;

  /// Merged into every line's context, under the per-call context.
  final Map<String, Object?> context;

  /// Send once this many lines are waiting.
  final int batchSize;

  /// Send this long after the first waiting line.
  final Duration flushInterval;

  /// Lines kept while offline; past it the oldest go first.
  final int maxQueueSize;

  /// How long one delivery attempt may take.
  final Duration timeout;

  /// Where unsent lines are kept between launches. Defaults to a file in the app's support directory.
  final TailcoveStorage? storage;

  /// Set false to keep unsent lines in memory only.
  final bool persistQueue;

  /// Report uncaught Flutter and Dart errors.
  final bool captureErrors;

  /// Stack frames kept per reported error.
  final int traceLimit;

  /// Set false to keep the client silent: nothing is queued or sent.
  final bool enabled;

  /// Called when a batch cannot be sent or is refused. Failures are otherwise silent.
  final void Function(Object error)? onError;

  /// For tests and custom networking.
  final http.Client? httpClient;

  /// Mask passwords, tokens, API keys and similar values in every line before it leaves the app: the value after a
  /// secret key name becomes `[redacted]` and credentials known by their shape (JWTs, AWS, Stripe, GitHub, Slack and
  /// Google keys, private key blocks) become `[key]`. Errors and their stacks are covered too.
  final bool maskSecrets;

  /// Extra key names to treat as secret, on top of the built-in ones. Compared without case, `-`, `_`, `.` or spaces,
  /// as whole names: `customer_ssn` also matches `customerSsn` and `CUSTOMER-SSN`.
  final List<String> secretKeys;

  /// Called with each line after masking, just before it is queued. Return it, changed or not, to send it, or null to
  /// drop it. If it throws, the masked line is sent as it was and the error goes to [onError].
  final TailcoveBeforeSend? beforeSend;
}
