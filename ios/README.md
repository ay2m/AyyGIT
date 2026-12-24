# VoiceStudio for iPhone

Record, import or design a voice, make it speak, and dictate text, using a `VoiceStudio` server
on your computer. Rename and delete voices, and play, star, share or delete earlier speech.
Arabic and English. iOS 18 or later.

## Run it

1. Open `VoiceStudio.xcodeproj` in Xcode.
2. For a real iPhone, choose your team under *Signing & Capabilities*.
3. Press Run.

## Connect

On the computer, open VoiceStudio and turn on **Share on your network**. In the app, enter the
address and PIN it shows. Both devices need the same Wi-Fi. The connection is plain HTTP, so use
it only on a network you trust.

## Develop

`project.yml` is the source of the Xcode project. After adding or removing files, run `xcodegen`
(this overwrites changes made to project settings in Xcode).

```sh
xcodebuild test -project VoiceStudio.xcodeproj -scheme VoiceStudio \
  -destination 'platform=iOS Simulator,name=<your simulator>'
```
