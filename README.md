# AyyGIT

My versions of the repositories I like.

| Folder | What it is |
|---|---|
| [`ios/`](ios/) | VoiceStudio for iPhone, a client for the `VoiceStudio` server |
| [`VoiceStudio/`](VoiceStudio/) | Copy of [debpalash/VoiceStudio](https://github.com/debpalash/VoiceStudio): voice cloning, dubbing and dictation (AGPL-3.0) |
| [`VoiceStudio-Integrated/`](VoiceStudio-Integrated/) | My Arabic/English voice server and screen designs. It uses stock voices and does not clone |
| [`references/`](references/) | 17 upstream projects, pinned as git submodules |
| [`docs/`](docs/) | Designs and plans |

## References

They are not downloaded by a normal clone. Fetch the ones you need:

```sh
git submodule update --init --depth 1 references/whisper
```

`references/rasa` is skipped: its pinned commit is not in the public RasaHQ/rasa repository.
