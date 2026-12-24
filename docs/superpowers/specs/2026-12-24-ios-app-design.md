# VoiceStudio iOS and folder cleanup

## Intent
A native iPhone app for making and using voices (Arabic and English), driven by a
`VoiceStudio` server running on the owner's computer. Plus a tidier repository.

## Goals
- SwiftUI app in `ios/`, generated with XcodeGen, styled from `VoiceStudio-Integrated/ui`.
- Connect (server address + PIN), browse and play voices, record a new voice with
  consent confirmation, speak text and share the audio, dictate to text.
- Arabic with right-to-left layout.
- Empty submodule entries moved to `references/` with download addresses in `.gitmodules`.
- Root `README.md` explains every folder.

## Non-goals
Merge, dubbing, audiobooks, on-device models, App Store submission.
No files deleted. Both VoiceStudio folders stay where they are. No code copied from
`VoiceStudio` (AGPL).

## Approaches
- A (picked): client of `VoiceStudio`. Real cloning; needs a running computer.
- B: client of `VoiceStudio-Integrated`. Has merge; no real cloning.
- C: on-device with Apple speech. Works anywhere; no merge, limited cloning.
