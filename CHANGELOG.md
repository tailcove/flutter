## 0.2.0

- Secrets are masked on the device before a line is queued, with the same rules as the Tailcove server: values after
  secret keys (`password=`, `token=`, `Authorization:`, `"api_key":`) become `[redacted]`, and JWTs, AWS, Stripe,
  GitHub, Slack and Google keys and private key blocks become `[key]`. Captured errors and their stacks are covered.
  On by default; turn it off with `maskSecrets: false`.
- `secretKeys` adds your own key names to mask.
- `beforeSend` lets you change or drop a line after masking, before it is queued.

## 0.1.0

- First release: batched logs with an offline queue kept across launches, retries with backoff, Flutter and Dart error
  capture with breadcrumbs, route breadcrumbs, user id and context.
