#if canImport(CarPlay)
import CarPlay

class CarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate {
  private var controller: CPInterfaceController?

  func templateApplicationScene(_ scene: CPTemplateApplicationScene,
                                didConnect interfaceController: CPInterfaceController) {
    controller = interfaceController
    BlastoVoice.shared.refresh = { [weak self] in self?.reload() }
    reload()
  }

  func templateApplicationScene(_ scene: CPTemplateApplicationScene,
                                didDisconnectInterfaceController interfaceController: CPInterfaceController) {
    BlastoVoice.shared.refresh = nil
    controller = nil
  }

  private func reload() {
    BlastoVoice.shared.invoke("template", source: "carPlay", retries: 0) { [weak self] value in
      guard let self, let controller = self.controller else { return }
      let items = value as? [[String: String]] ?? []
      let es = (items.first?["locale"] ?? String(Locale.preferredLanguages.first?.prefix(2) ?? "en")) == "es"
      let prompt = es ? "Diga un comando" : "Speak a command"
      let entries = items.isEmpty
        ? [["title": es ? "Abra Blasto Bots al estacionar" : "Open Blasto Bots when parked"]]
        : [["title": prompt, "command": "listen"]] + items
      let rows = entries.map { entry in
        let row = CPListItem(text: entry["title"], detailText: nil)
        row.handler = { [weak self, weak row, weak controller] _, done in
          done()
          guard let controller, let command = entry["command"] else { self?.reload(); return }
          let state = CPVoiceControlState(identifier: "voice", titleVariants: [entry["title"] ?? prompt],
                                          image: nil, repeats: false)
          let voice = CPVoiceControlTemplate(voiceControlStates: [state])
          controller.presentTemplate(voice, animated: true) { shown, _ in
            guard shown else { return }
            voice.activateVoiceControlState(withIdentifier: "voice")
            BlastoVoice.shared.invoke("command", source: "carPlay", command: command) { answer in
              row?.setDetailText(answer as? String)
              controller.dismissTemplate(animated: true, completion: nil)
            }
          }
        }
        return row
      }
      let list = CPListTemplate(title: "Blasto Bots", sections: [CPListSection(items: rows)])
      controller.setRootTemplate(list, animated: false, completion: nil)
    }
  }
}
#endif
