# Blasto Bots

`blastoinc/bots-mobile` contains the Flutter client for iOS and Android.

[Set up Blasto Bots, pair your workspace, and configure email](docs/SETUP.md)

Open a bot or a recent chat from the menu, or tap **New chat** to start without
earlier messages. The server creates a new chat when you send its first message.
On wide tablets the menu is a sidebar you can hide. Tap a message to reply in a
thread. Preview mode uses in-memory sample data.

Tap **+** in the message box or a Shared Space to add several files or photos at
once. A message can carry up to 10 files and 50 MB, and text is optional. Tap a
file in a message to save it. The Bots server validates and processes uploads
and manages the model context. Uploads need a connected workspace.

Choose **System**, **Light** or **Dark** from the menu or in **Settings**. System
follows the device. The choice is saved on this device and, when the signed-in
Bots server can reach Blasto Core, synced as `theme_preference`.

Open **Settings → Voice & Car Mode** to try spoken bot commands in English or
Spanish. See [CarPlay, Siri and Android Auto setup](docs/CAR_VOICE.md) for
preview mode, server requirements and platform testing.

The app is a thin client. Database access and cloud credentials stay on the
server.

## Hidden features

The app keeps chat in front. These surfaces are built and tested but hidden.
Change their default in [`lib/features.dart`](lib/features.dart) to show them.

| Flag | Shows |
| --- | --- |
| `liveBrowser` | **Live Browser**: watch the active session, take control and hand it back to the AI |
| `opsPanel` | **Worker System Info**, fleet health and recovery, server storage labels and Cloudflare Email administration |
| `vcsPanel` | **Source Control (VCS)**: pipelines, checks, review comments and merges for GitHub, Bitbucket and Origin. Every merge requires **Confirm Merge**. |
| `secrets` | 1Password and Core Secrets metadata |
| `worksheets` | Planning worksheets in Settings. Worksheets sent in a chat always open. |
| `systemContext` | System-wide learned context |
| `vibeBar` | Link a chat to a **Blasto Vibe** project, create tasks and sync context |
| `contextMeter` | The context usage reported by the server |
| `modelDetails` | Family, provider and speed on the closed model picker |
| `replyLinks` | A **Reply** label under every message |
| `botBubbles` | Tinted bubbles with the sender on bot messages |
| `sidebarDetails` | Pinned section, pin buttons and scope badges in the menu |
