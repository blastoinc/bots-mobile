# Blasto Bots mobile

Keep phone, Apple CarPlay, Siri AppIntents and Android Auto commands in parity.
Ship English and Spanish prompts, labels and localized shortcut phrases together.
Follow spec/service.json and docs/CAR_VOICE.md. Require a fresh, explicit spoken
confirmation for every approval, pause or resume. Never accept a caller-supplied
confirmation or queue offline writes. Cover both languages in test/car_voice_test.dart.
Keep replies within two sentences and 220 characters.

Use existing Flutter dependencies. Leave Flutter, Dart, Xcode and Gradle
execution to CI. Check native registration and localization with source changes.

# Blasto Bots localization

- Follow `spec/i18n.json` on every PR. Use generated `AppLocalizations` for all UI copy. Add non-empty English and Spanish translations with identical keys and placeholders in both `lib/l10n/app_*.arb` catalogs.
- Format all displayed dates and times with `lib/core/i18n/date_time_format.dart` and the active locale. Never hardcode English formats, month names, AM/PM or raw ISO output.
- Preserve explicit preferences and device or weighted Accept-Language negotiation with English fallback. Keep API language fields optional and additive.
- Run `flutter gen-l10n`, `flutter analyze` and `flutter test` in CI. The parity and date checks in `test/i18n_test.dart` must pass.

# Blasto Bots mobile: agent guide

For Claude Code, Codex and every other coding agent. This is the thin Flutter app for iOS and Android.

## Before any change

Read [`spec/service.json`](spec/service.json). It defines what the app consumes from `blastoinc/bots` and the invariants. A declared contract is a target, not proof that the app or server implements it: check `lib/` for the calls actually shipped.

## Contracts

- Preserve every `provides` and `consumes` contract and strict backward compatibility.
- API changes are additive, with sensible defaults. Never remove or rename an endpoint, field or capability, or change a response shape or type. Un-updated apps must keep working, including on shipped calls the spec does not list yet.
- Ignore unknown response fields and default missing ones. Keep offline Preview mode working.
- Change the spec in the **same PR** as any change to an API, contract, capability, storage rule or invariant.

Validate from the repo root, with `BLASTO`, `BOTS`, `VIBE` and `CORE` pointing at checkouts of `blastoinc/blasto`, `blastoinc/bots`, `blastoinc/vibe` and `blastoinc/core`:

```sh
node "$BLASTO/spec/contracts.mjs" check spec/service.json

# Cross-repo contracts
node "$BLASTO/spec/contracts.mjs" check spec/service.json "$BOTS/spec/service.json" "$VIBE/spec/service.json" "$CORE/spec/service.json" --strict-all

# Breaking changes against main (skip only while main has no spec)
git fetch origin main && base=$(mktemp) && git show origin/main:spec/service.json > "$base" &&
  node "$BLASTO/spec/contracts.mjs" check spec/service.json --against "$base"
```

## App parity

When a feature or API changes, keep the Flutter app in step with its web counterpart: `blastoinc/bots-mobile` with `blastoinc/bots`, and `blastoinc/vibe-mobile` with `blastoinc/vibe`.

## Collaboration

- **Tenancy:** each user's tenant is isolated by default. Share projects only explicitly, with RBAC checked on the server. Bot `system_wide` scope is opt-in only.
- **Identity:** shared spaces clearly tell humans from bots. Bot activity and item or milestone marks reach Vibe with server-side attribution.
- **Setup:** keep the guided setup walkthrough current. Follow [`spec/setup.blastospec`](spec/setup.blastospec). After a successful sign-in, acknowledge mobile pairing once with `{"client":"bots-mobile"}`. Never let that call block login.
- **Email:** Cloudflare Email Sending, with user preferences.

## Branding

Use only: Blasto, Blasto Core, Blasto Vibe, Blasto Bots, Blasto Inc, blastoinc, blasto.dev. Never use personal GitHub handles or legacy foreman branding in user-facing surfaces.

## Standing rules

- Write clean, minimal code. No bloat and no unrequested refactoring.
- Never commit secrets.
- Never run Playwright or browser smoke tests locally; rely on GitHub Actions CI.
- Work on a separate branch and open a ready-for-review PR. Never push directly to `main`.

## Theme

Follow [`spec/theme.blastospec`](spec/theme.blastospec). Light mode is
Warm Light and dark mode is Focused Dark. Support `theme_preference`
as `system` (default), `light` or `dark`, persist it locally, and sync it
through Bots `/api/profile/theme` when Core profile sync exists. Cover both
languages in `test/theme_test.dart`.

## Chat-first layout

Keep the main screen to the menu, title, New chat, transcript and composer.
Put any other surface behind a flag in `lib/features.dart` that defaults to
`false`, and pass the flag in its tests. Show chat progress as one short phrase
with `ChatStatus`. A new chat never reuses an existing conversation. Cover
layout changes in `test/layout_test.dart` in both languages and both themes.

## Mobile help

Keep the six frozen guides in both ARB catalogs aligned with the app release
and the Bots article IDs in `spec/service.json`. Accept server docs only for
the matching API version. Route questions through Bots, keep history in memory
for the current Help screen and session, and preserve offline citations.
Cover both languages in `test/help_test.dart`.

## Scheduled tasks

Follow [`spec/schedules.blasto.json`](spec/schedules.blasto.json) for the
workspace Schedules view and optional chat timezone. Keep scheduling in
Blasto Core through Bots and cover both locales in `test/schedules_test.dart`.

## Shared Blasto Core sign-in

Follow [`spec/core-sso.blasto.json`](spec/core-sso.blasto.json) and keep the flow in
`lib/core_sso.dart`.
Use the system browser with PKCE S256 and `blasto-bots://auth/callback`. Check the
issuer, state and nonce. Keep tokens in secure storage and out of logs, and send
only the access token to Blasto Bots. Sign-out must end the Core session. Keep
password and token sign-in unchanged. Cover changes in `test/core_sso_test.dart`.

## Attachments and context

- `ATTACHMENT_POLICY` in `blastoinc/bots` (`src/attachments.ts`) is the only source of upload rules. Mirror it in `lib/attachments.dart`, prefer `GET /api/attachments/policy` at runtime, and let the server repeat every check.
- Allow up to 10 files and 50 MB per message and reject empty files. Limits per file: images 10 MB, PDF 25 MB, documents and spreadsheets 15 MB, text and source 5 MB, audio, video and archives 25 MB. Keep programs, scripts, active markup, macro files, shortcuts and disk images blocked.
- Upload with `Api.uploadAttachment`, then send `attachment_ids` in chats and Shared Spaces. Text is optional with files. Download through the authenticated `Api` and never put a session in a URL.
- Context budgeting is server-managed. Only display the returned `context_usage`. Never build prompts, count tokens or summarize messages in Flutter.
- Keep `attachments`, `attachment_ids` and `context_usage` optional. Sync changes with `blastoinc/bots` and `blastoinc/bots-desktop`.
- Inject the picker in widget tests. Cover both features in `test/attachments_test.dart`.
