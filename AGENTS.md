# Blasto Bots mobile

Keep phone, Apple CarPlay, Siri AppIntents and Android Auto commands in parity.
Ship English and Spanish prompts, labels and localized shortcut phrases together.
Follow spec/service.json and docs/CAR_VOICE.md. Require a fresh, explicit spoken
confirmation for every approval, pause or resume. Never accept a caller-supplied
confirmation or queue offline writes. Cover both languages in test/car_voice_test.dart.
Keep replies within two sentences and 220 characters.

Use existing Flutter dependencies. Leave Flutter, Dart, Xcode and Gradle
execution to CI. Check native registration and localization with source changes.
