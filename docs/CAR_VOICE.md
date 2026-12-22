# Blasto Bots voice and car mode

## Try it while parked

Open a workspace or Local preview, then **Settings → Voice & Car Mode**.
Select English or Spanish and tap **Speak a command**. Grant speech and
microphone access on the phone before connecting a car. The platform name
indicates the native channel answered. It does not detect a connected vehicle.
Keep the phone workspace running. Car sessions reuse its Flutter engine and
credentials. There is no separate headless login. Background microphone and
audio routing depend on the OS and host.

| English | Spanish |
| --- | --- |
| Ask my bot what changed | Preguntar a mi bot qué cambió |
| Read active bot status | Leer estado de bots activos |
| Check pending approvals | Revisar aprobaciones pendientes |
| Pause bot | Pausar bot |
| Resume bot | Reanudar bot |

Select a row to try it directly. Ask prompts for a question. Approval review
offers one specific pending item. Say **confirm** or **confirmar** only after
hearing the action and target. Any other response cancels. A failed prompt,
denied microphone or recognition timeout blocks execution. Disabling readout
keeps required prompts audible. Siri delivers its own final dialog. Preview
changes only in-memory Atlas state and resets with the workspace.

## Proposed Worker contract

This mobile repository does not implement the server endpoint. Use the signed-in
API session to POST JSON to `/api/car/voice` with `locale` and `command`.
The Worker must enforce the following rules before enabling live actions.

* `ask` includes `question`. It must be read-only, including any tool use.
  It and `status` return localized `reply` text.
* `approvals` returns a localized `reply` for an empty queue. For one pending
  item return a concise, unambiguous `target` and opaque `token`. The read-only
  `preparePause` and `prepareResume` requests use the same target and token
  response. Use a trusted label of at most 64 characters without sentence
  punctuation, line breaks or instructions. Resolve the default bot on the
  server and reject ambiguous targets.
* Only after separate speech recognition does the client submit `approve`,
  `pause` or `resume` with `confirmToken`. Recheck authorization and atomically
  consume a short-lived token bound to the account, target, revision and
  operation. Return localized `reply`. Reject missing, stale or reused tokens.
  Speech is consent, not identity verification.
* Failed reads show a labelled sample. A failed write has unknown outcome.
  Verify actual state while parked. No automatic retry or offline queue.

## Apple

1. Request the voice-based conversational app category via [Apple CarPlay](https://developer.apple.com/carplay/).
   Check the [CarPlay Developer Guide](https://developer.apple.com/download/files/CarPlay-Developer-Guide.pdf)
   for the applicable com.apple.developer.carplay-* key. For iOS 26.4 or later,
   request `com.apple.developer.carplay-voice-based-conversation`. After approval,
   enable the capability for the App ID, regenerate provisioning profiles and
   add the matching entitlement to Runner. Preserve push signing. No restricted
   entitlement is claimed in this checkout.
2. Verify the Runner target includes both Swift files, Spanish strings and the
   CarPlay scene. Check allowed templates for the approved category before
   distribution. Test list selection, voice overlay dismissal, audio interruptions,
   disconnect and reconnect with a signed device and CarPlay simulator.
3. On iOS 16 or later enable Siri, install the app and verify all five actions
   in Shortcuts under Blasto Bots. The AppShortcuts provider supplies phrases
   automatically. Set Siri and device language to match the app voice setting.
   Try “Ask Blasto Bots”, “Check Blasto Bots approvals”, “Preguntar a Blasto Bots”
   and “Revisar aprobaciones de Blasto Bots”. Intents open the phone app so
   the workspace can initialize. Verify only one final spoken dialog.

## Android Auto

Install the Android Auto Desktop Head Unit from SDK Manager. On a test phone
enable USB debugging and Android Auto developer mode, start the head unit
server and connect over USB. Run `adb forward tcp:5277 tcp:5277`, then start
`desktop-head-unit` from the SDK's extras/google/auto directory. Follow
[Google's DHU instructions](https://developer.android.com/training/cars/testing/dhu)
for pairing and test app installation.

The manifest declares a template service without claiming a Google Play
category. A host may hide it. Verify eligibility against [supported categories](https://developer.android.com/training/cars)
and add a matching category only if eligible. A general bot assistant may
not qualify. The phone preview remains available independently.

### Google Play Auto review checklist

- Verify category eligibility, service discovery, trusted host signatures,
  minimum car API and template constraints against [car app quality requirements](https://developer.android.com/develop/adaptive-apps/quality-guidelines/car-app-quality).
- Exercise each row and the microphone in both languages, day and night,
  on multiple DHU sizes. Check audio focus loss and restoration.
- Test cancellation, timeouts, rejected permission, lost network, duplicate
  commands, expired sessions and disconnect during confirmation. Verify
  zero unconfirmed writes in Worker logs without logging transcripts or tokens.
- Check privacy disclosures, microphone use and data safety answers. Include
  reviewer access, test instructions and car screenshots in Play Console.
