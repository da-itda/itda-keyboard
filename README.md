<p align="center"><img src=".github/readme/icon.png" width="88" alt="keyboard-itda icon"></p>

<h1 align="center">keyboard-itda</h1>

<p align="center"><b>Type Korean and English on your Mac without pressing the language key.</b></p>

<p align="center">
  <a href="#install">Install</a> ·
  macOS 14+ ·
  <a href="#privacy">Privacy</a> ·
  <a href="#troubleshooting">Help</a> ·
  <a href="README.ko.md">한국어</a>
</p>

<p align="center"><img src=".github/readme/demo.webp" width="100%" alt="The same keys typed twice with the input source left on Korean. Without keyboard-itda the line reads 님차에서 랴흠 링크 보낼게요. With it, the line becomes slack에서 figma 링크 보낼게요 and the input source switches by itself."></p>

Keep typing, whichever input source is on. keyboard-itda works out which language you meant, rewrites the word and switches the input source for you.

> **Early version (0.1.0).** It is in daily testing. The app's menus are in Korean.

## Why

If you write in two languages, you know this one: you look up and `안녕하세요` came out as `dkssudgktpdy`, or `hello` as `ㅗ디ㅣㅐ`. You delete it, press the language key and type it again.

- **Not another language key.** Other tools make switching faster. This one is for not switching at all.
- **Your typing stays on your Mac.** The app has no network code.
- **You have the last word.** Press right ⌘ to undo a change or fix a word it missed, and it remembers.

## What you get

- **Words fixed as you type.** A clear word changes within a few keys. Others change when you press Space.
- **Mixed words in one go.** `slackdptj` becomes `slack에서`, with the English name and the Korean ending each in the right script.
- **Your app names stay English.** Names of installed apps and command-line tools are recognized.
- **It learns from your fixes.** Corrected words work right away, and a daily review drops likely slips. You can see and delete them all.
- **A small label by the cursor.** It shows how a word reads in the other language. Show it when needed, always, or never.
- **Tab to finish Korean words.** When the ending is clear, press Tab to complete it.
- **Off where you want it.** Turn it off per app from the menu bar, or pause it with ⌃⌥⌘P.

## Install

1. Download `keyboard-itda-0.1.0.dmg` from the [latest release](https://github.com/da-itda/itda-keyboard/releases/latest). Open it, drag keyboard-itda to **Applications**, and open it from there. It is signed and notarized by Apple.

2. Follow the guide that opens, and allow **Accessibility** and **Input Monitoring** in System Settings. The app needs them to follow your keys and rewrite a word.

3. Type in any app. Try `dkssudgktpdy` with the English input source on.

It opens at login by default. You can change that in the app's settings.

<details>
<summary><b>Requirements</b></summary>

- macOS 14 or later. It is developed and used on macOS 27; versions 14 and 15 have not been tested.
- An Apple silicon or Intel Mac. It has not been used on an Intel Mac yet.
- The **2-Set Korean** input source, plus **ABC** or **U.S.** 3-Set Korean and third-party input methods such as Gureum are not supported.

</details>

<details>
<summary><b>Update or remove</b></summary>

The app does not check for updates. To update, quit keyboard-itda from its menu, then download the new version and drag it to Applications again. Your settings and learned words stay.

To remove it, quit it and delete it from Applications. Its data is in `~/Library/Application Support/keyboard-itda`.

</details>

<details>
<summary><b>Build it yourself</b></summary>

You need Xcode 16 or later (Swift 6) and Python 3. This puts the app in `~/Applications`:

```sh
git clone https://github.com/da-itda/itda-keyboard.git
cd itda-keyboard
python3 Tools/build_app.py --sign-identity - --install --open
```

This build is signed only for your Mac, so macOS may ask for both permissions again after each build.

</details>

## Troubleshooting

<details>
<summary><b>Nothing changes when I type</b></summary>

Open the menu bar icon and check that it is not paused or turned off for this app. Then check that both permissions are on in System Settings → Privacy & Security.

If they are on but it still does nothing, clear them and allow them again:

```sh
tccutil reset Accessibility com.keyboarditda.mac
tccutil reset ListenEvent com.keyboarditda.mac
```

</details>

<details>
<summary><b>It changed a word I typed correctly</b></summary>

Press right ⌘ on its own. The word goes back, and the app remembers your choice. To forget it later, open the learned words list from the menu.

</details>

<details>
<summary><b>It does nothing in a game, a remote desktop or a password field</b></summary>

That is intended. It leaves games, remote desktops, virtual machines, password fields and the lock screen alone.

</details>

<details>
<summary><b>Typing feels stuck or the language is out of step</b></summary>

Press ⌃⌥⌘R to reset it.

</details>

<details>
<summary><b>The macOS language indicator by the cursor is gone</b></summary>

keyboard-itda hides it while running, because frequent switching could make that macOS service use a full CPU core. It comes back when you quit the app normally.

</details>

Still stuck? Open an issue at https://github.com/da-itda/itda-keyboard/issues with your macOS version, the app you were typing in, what you typed and what you got. Leave out anything private.

## Privacy

The app sends nothing anywhere. Your current line is kept in memory only, and before changing a word it reads a few characters near the cursor to check the screen.

It saves the words you fix by hand. For words that read both ways, such as `sms` and `는`, it also saves the words next to them. Saving the Korean words you type, for better completion, is optional and off by default. It keeps no log of what you type. The logs used in development are not in the app you download.

Every file is listed in [docs/privacy.md](docs/privacy.md) (Korean).

## More

[Development guide](docs/development.md) · [Plan and progress](docs/PLAN.md) · [Third-party notices](docs/THIRD_PARTY_NOTICES.md) (mostly Korean)

Free to use, change and share under the [MIT License](LICENSE). The language data in `LangPacks`, and the word tables made from it in `docs` and `windows/tests`, are CC BY-SA 4.0; see the [sources](LangPacks/ko-en/SOURCES.md).
