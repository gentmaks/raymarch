# Raymarch 

Raycast lite, declerative toml config, no electron, no accounts
no AI features, fully customizable UI. 

![Apps and commands](docs/screenshots/apps.png)

Medians from `make bench` on an Apple silicon Mac with 111 apps 

| Operation | Time |
| --- | --- |
| Search one query | 5 µs (8 µs) |
| Keystroke to drawn frame | 0.5 ms (0.7 ms) |
| Move the selection to drawn frame | 0.08 ms (0.4 ms) |
| Page down, every row new | 0.45 ms (0.76 ms) |
| Open the panel | 0.42 ms (0.57 ms) |

Run `make bench` to measure against your own apps and PR the result.

## Install

```sh
brew tap sylvanfranklin/raymarch
brew trust sylvanfranklin/raymarch   # newer Homebrew only loads casks from trusted taps
brew install --cask raymarch
```

Apple Silicon, macOS 13 or later. `make release` publishes a new version to the tap.

## Usage

```sh
make run     # start the launcher (default hotkey: alt+space; clipboard history: alt+v)
make check   # validate the config and print where it lives
make test    # run the unit tests
make bench   # time searching, typing, moving the selection and opening against your own apps
make install # build Raymarch.app, install it to ~/Applications and (re)start it
make watch   # reinstall automatically whenever the sources change
```

The config is `$XDG_CONFIG_HOME/raymarch/config.toml` 

## Transcription

Plugin: [raymarch-transcribe](https://github.com/SylvanFranklin/raymarch-transcribe), a separate project
that records the microphone and transcribes it on device with NVIDIA Parakeet.

```sh
brew install sylvanfranklin/raymarch/raymarch-transcribe
```

`[extensions.transcribe]` runs it. `transcribe:toggle` starts and stops recording, then pastes the
text; `transcribe:history` lists past transcriptions.

The models (460 MB, and 100 MB more with a vocabulary) are fetched the first time. Until they are ready
nothing records: a record command opens `transcribe:models`, which lists each model and its download
progress. A row at the top of the search and the menu bar show the progress too.
