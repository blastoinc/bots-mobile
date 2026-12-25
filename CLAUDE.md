# Blasto Bots

Follow AGENTS.md. Every change to hands-free interaction must maintain English
and Spanish parity on the phone, Apple CarPlay, Siri AppIntents and Android Auto.
Keep the spoken confirmation gate, driving limits, platform registrations and
tests aligned with spec/service.json and docs/CAR_VOICE.md.

# Blasto Bots localization

- Follow `spec/i18n.json` on every PR. Use generated `AppLocalizations` for all UI copy. Add non-empty English and Spanish translations with identical keys and placeholders in both `lib/l10n/app_*.arb` catalogs.
- Format all displayed dates and times with `lib/core/i18n/date_time_format.dart` and the active locale. Never hardcode English formats, month names, AM/PM or raw ISO output.
- Preserve explicit preferences and device or weighted Accept-Language negotiation with English fallback. Keep API language fields optional and additive.
- Run `flutter gen-l10n`, `flutter analyze` and `flutter test` in CI. The parity and date checks in `test/i18n_test.dart` must pass.

# Blasto Bots mobile

@AGENTS.md

Read `spec/service.json` before making any change.

## Guided setup

Follow [`spec/setup.blastospec`](spec/setup.blastospec). After a successful sign-in, acknowledge mobile pairing once with `{"client":"bots-mobile"}`. Never let that call block login.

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
