# Blasto Bots

`blastoinc/bots-mobile` contains the Flutter client for iOS and Android.

[Set up Blasto Bots, pair your workspace, and configure email](docs/SETUP.md)

Open **Source Control (VCS)** in the workspace header to select GitHub,
Bitbucket, or Origin (Cursor/Grok) and a repository in the Blasto organization
(`blastoinc/core`, `blastoinc/vibe`, or `blastoinc/bots`). Re-run CI pipelines,
inspect checks and review comments, and choose squash, merge commit, or rebase.
Every merge requires **Confirm Merge**.

Preview mode uses in-memory sample data. Connected workspaces use the signed-in
Worker’s `/api/vcs` endpoints. The Worker manages provider credentials and
self-hosted routing. List responses should contain a `pipelines` or `pulls`
array with camelCase fields.

Open **Live Browser** from the workspace header to watch the active session.
Choose **Take control** to navigate, tap the frame, or send text. Choose
**Hand back to AI** to release control. **Worker System Info** shows worker
status, available disk and RAM, CPU load, uptime, platform, and tool versions.

In a conversation, link a **Blasto Vibe** project to share its context with chat.
Use **Create in Vibe** to review and send a task drafted from recent messages,
or **Sync context** to refresh the linked thread.

Tap **Attach files** in a conversation or Shared Space to add several files or
photos at once. A message can carry up to 10 files and 50 MB, and text is
optional. Tap a file in a message to save it. The Bots server validates and
processes uploads and manages the model context. **Context** above the message
box shows the usage it reports. Uploads need a connected workspace.

In **Settings**, choose **System**, **Light** or **Dark**. System follows the
device appearance. Light is Iridescent Horizon and Dark is Dusk Atelier. The
choice is saved on this device and, when the signed-in Bots server can reach
Blasto Core, synced as `theme_preference`.

In **Settings**, inspect fleet health and request a remote recovery check.
**Remote Server Storage Config** edits mode, backend, isolation and retention
label on the connected Blasto Bots server. The app is a thin client. Database access
and cloud credentials stay on the server. Preview actions use sample data.

Open **Settings → Voice & Car Mode** to try spoken bot commands in English or
Spanish. See [CarPlay, Siri and Android Auto setup](docs/CAR_VOICE.md) for
preview mode, server requirements and platform testing.
