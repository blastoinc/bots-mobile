/// Surfaces outside the core chat. All are hidden by default, and their code,
/// API clients and tests stay in place. Change a default to bring one back.
class Features {
  const Features({
    this.liveBrowser = false,
    this.opsPanel = false,
    this.vcsPanel = false,
    this.secrets = false,
    this.worksheets = false,
    this.systemContext = false,
    this.vibeBar = false,
    this.contextMeter = false,
    this.modelDetails = false,
    this.replyLinks = false,
    this.botBubbles = false,
    this.sidebarDetails = false,
  });

  /// Everything on, for tests and internal builds.
  static const all = Features(
    liveBrowser: true,
    opsPanel: true,
    vcsPanel: true,
    secrets: true,
    worksheets: true,
    systemContext: true,
    vibeBar: true,
    contextMeter: true,
    modelDetails: true,
    replyLinks: true,
    botBubbles: true,
    sidebarDetails: true,
  );

  /// Live Browser button in the top bar.
  final bool liveBrowser;

  /// Worker info, fleet health, storage and email administration.
  final bool opsPanel;

  /// Source control button in the top bar.
  final bool vcsPanel;

  /// 1Password and Core Secrets in Settings.
  final bool secrets;

  /// Planning worksheets in Settings. Worksheets sent in chat always open.
  final bool worksheets;

  /// System-wide learned context in Settings.
  final bool systemContext;

  /// Blasto Vibe project bar above the chat.
  final bool vibeBar;

  /// Context usage above the composer.
  final bool contextMeter;

  /// Family, provider and speed on the closed model picker.
  final bool modelDetails;

  /// A Reply label under messages that have no replies yet.
  final bool replyLinks;

  /// Tinted bubbles with the sender on every bot message.
  final bool botBubbles;

  /// Pinned section, pin buttons and scope badges in the drawer.
  final bool sidebarDetails;
}
