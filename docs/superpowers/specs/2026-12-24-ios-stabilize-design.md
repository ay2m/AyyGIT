# Finish the iPhone app

## Intent
One solid app out of the two local copies: the iPhone app in `ios/`, on the `VoiceStudio` server.
`Documents/AyyGIT` is an older copy with nothing unique, so there is nothing to merge in.

## Goals
- Commit the pending iPhone work and push branch `ios-app-and-cleanup` to GitHub.
- Build it, run its tests, and try recording, cloning, speaking, history and dictation
  in Arabic and English against a running server. Fix what fails.

## Non-goals
New features. Changes to `Documents/AyyGIT`. Code from `VoiceStudio-Integrated`.

## Approaches
- A (picked): keep the client of `VoiceStudio`. Real cloning.
- B: build on `VoiceStudio-Integrated`. Stock voices only.
