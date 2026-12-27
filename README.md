# Blasto Bots

`blastoinc/bots-mobile` contains the Flutter client for iOS and Android.

[Set up Blasto Bots, pair your workspace, and configure email](docs/SETUP.md)

Open a bot or a recent chat from the menu, or tap **New chat** to start without
earlier messages. The server creates a new chat when you send its first message.
On wide tablets the menu is a sidebar you can hide. Tap a message to reply in a
thread. Preview mode uses in-memory sample data.

A message sent while a bot is replying waits in the queue, where you can remove
it. Search chats, open archived chats and find **Shared chats** in the menu. Hold
a chat and tap **Share chat** to add its bots and one person to a shared chat.

Tap **+** in the message box or a shared chat to add several files or photos at
once. A message can carry up to 10 files and 50 MB, and text is optional. Tap a
file in a message to save it. The Bots server validates and processes uploads
and manages the model context. Uploads need a connected workspace.

Choose **System**, **Light** or **Dark** in **Settings**. System follows the
device. The choice is saved on this device and, when the signed-in
Bots server can reach Blasto Core, synced as `theme_preference`.

**Settings** also has your AI provider keys, the license, and links to Machines
and Blasto Core.

Open **Settings → Voice & Car Mode** to try spoken bot commands in English or
Spanish. See [CarPlay, Siri and Android Auto setup](docs/CAR_VOICE.md) for
preview mode, server requirements and platform testing.

The app is a thin client. Database access and cloud credentials stay on the
server. Chat keeps model and voice choice automatic. Approvals and questions
appear in the conversation.
