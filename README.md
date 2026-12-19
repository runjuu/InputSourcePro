<p align="center">
    <a href="https://inputsource.pro" target="_blank">
        <picture>
            <source media="(prefers-color-scheme: dark)" srcset="./imgs/app-icon-dark.png">
            <source media="(prefers-color-scheme: light)" srcset="./imgs/app-icon-light.png">
            <img height="200" src="./imgs/app-icon-light.png" alt="Input Source Pro Logo">
        </picture>
    </a>
</p>

<h1 align="center">Input Source Pro</h1>

<p align="center">Switch and track your input sources with ease ✨</p>

<p align="center">
    <a href="https://inputsource.pro" target="_blank">Website</a> ·
    <a href="https://inputsource.pro/changelog" target="_blank">Releases</a> ·
    <a href="https://github.com/runjuu/InputSourcePro/discussions">Discussions</a>
</p>

> **Input Source Pro** is a free and open-source macOS utility designed for multilingual users who frequently switch input sources. It automates input source switching based on the active application — or even the specific website you're browsing — significantly boosting your productivity and typing experience.

<table>
    <tr>
        <td>
            <a href="https://inputsource.pro">
                <img src="./imgs/switch-keyboard-base-on-app.gif"  alt="Switch Keyboard Based on App" width="100%">
            </a>
        </td>
        <td>
            <a href="https://inputsource.pro">
                <img src="./imgs/switch-keyboard-base-on-browser.gif"  alt="Switch Keyboard Based on Browser" width="100%">
            </a>
        </td>
    </tr>
</table>

<hr />

<p align="center">
  <a href="https://refine.sh?utm_source=github&utm_medium=readme&utm_campaign=inputsourcepro">
    <img src="https://refine.sh/banner.png" width="800" />
  </a>
</p>

<p align="center">
    🙌 Meet my new app: <a href="https://refine.sh/" target="_blank">Refine</a>, a local Grammarly alternative that runs 100% offline 🤩
</p>

<hr />

## Features

### ⌨️ Custom Shortcuts (Hot Keys)
Switch input sources effortlessly via:
- **Keyboard Shortcuts**: Standard key combinations.
- **Modifier Shortcuts**: Single or combined modifier keys (e.g., Shift, Command, or Shift + Command), triggered on a single press or double-tap.
- **Switch Groups**: Cycle through multiple selected input sources using a single hotkey.

### 🥷 App Rules
Automate per-application input behavior with fine-grained overrides:
- **Default Input Source & Restore Strategy**: Set a default input source per application, or restore the previously used one when switching back.
- **✍️ Force Half-Width Punctuation**: Automatically type standard ASCII symbols (`` ` ~ - _ $ ^ , . ; ' " [ ] ``) in specific apps (such as code editors or terminals) even when using a CJK/full-width input source.
- **🎛️ Function Keys (F1–F12)**: Automatically switch per app between **Standard Function Keys** (ideal for IDEs and games) and **Media Keys** (brightness, volume, playback), falling back to your global setting when unset.

### 🌐 Browser Rules
Switch input sources automatically based on the website you're browsing:
- Match URLs by **Domain**, **Domain Suffix**, or **Regular Expression**.
- Set a dedicated default input source for the browser address bar.
- Supports Safari, Chrome, Arc, Edge, Vivaldi, Opera, Brave, Firefox, Zen, Dia, and more.

### 💻 Terminal Rules
Context-aware input source switching inside your terminal:
- Automatically switch based on the foreground program running in the focused pane (e.g., `vim`, `nvim`, CLI tools).
- Works with **Terminal**, **iTerm2**, **Ghostty**, **WezTerm**, **Alacritty**, **Herdr**, and **Rex**.
- Inspects focused panes inside terminal multiplexers including **tmux**, **Zellij**, and **Herdr TUI**.
- Supports per-pane programmatic control by sending commands for supported terminals.
- **Herdr notes**: Enabling Herdr installs a small mod (`mods/input-source-pro`) to track pane focus; for Herdr TUI inside another terminal, enable Terminal Rules for the outer terminal (local single-client sessions without remote machines).
- **Rex notes**: Enabling Rex requires **Accessibility** and **Automation** permissions to identify the focused local pane (remote sessions, Find, the tab filter, and the command palette fall back to the App Rule).

### 🐈‍⬛ Input Source Indicator
Keep track of your active input source without getting in the way:
- **Flexible Positioning**: Display near the text input cursor, follow the mouse pointer, or anchor relative to the app window or screen.
- **Always-On & Triggers**: Customize when the indicator appears (app switch, input source switch, focus change, Caps Lock change, or long-press left mouse).
- **Custom Appearance**: Configure icon/title display, size, opacity, and light/dark color schemes (including per-input-source colors).

### 🛠️ Troubleshooting & Settings Backup
- **Built-in macOS Fixes**: Includes workarounds for CJKV input source switching glitches and macOS 14+ text cursor lag (`CursorUIViewService`).
- **Backup & Restore**: Export and import all settings, rules, color schemes, and shortcuts as JSON — or restore on a new Mac in one command via `inputsourcepro://import`.

### 😎 And Much More...

<a href="https://inputsource.pro">
    <img width="892" alt="image" src="https://github.com/user-attachments/assets/351e2ac9-27d8-402e-8739-21c3f604a3c1" />
</a>


## Installation

### Using Homebrew

```bash
brew install --cask input-source-pro
```

### Manual Download
Download the latest release from the [Releases page](https://inputsource.pro/changelog).

## Sponsors

This project is made possible by all the sponsors supporting my work:

<p align="center">
  <a href="https://github.com/sponsors/runjuu">
    <img src="https://github.com/runjuu/runjuu/raw/refs/heads/main/sponsorkit/sponsors.svg" alt="Logos from Sponsors" />
  </a>
</p>

## Contributing

Contributions are highly welcome! Whether you have a bug report, a feature suggestion, or want to contribute code, your help is appreciated.

* For detailed contribution steps, setup, and code guidelines, please read our [**Contributing Guidelines**](CONTRIBUTING.md).
* **Bug Reports:** Please submit bug reports via [**GitHub Issues**](https://github.com/runjuu/InputSourcePro/issues). Check existing issues first!
* **Feature Requests & Questions:** For suggesting new features, asking questions, or general discussion, please use [**GitHub Discussions**](https://github.com/runjuu/InputSourcePro/discussions).
* **Code of Conduct:** Please note that this project adheres to our [**Code of Conduct**](CODE_OF_CONDUCT.md). By participating, you are expected to uphold this code.

## Building from Source
Clone the repository and build it using Xcode 27 or later (Swift 6.4 or later):

```bash
git clone git@github.com:runjuu/InputSourcePro.git
```

Then open the project in Xcode and hit Build. 🍻

## Star History

<a href="https://www.star-history.com/#runjuu/InputSourcePro&type=date&legend=bottom-right">
 <picture>
   <source media="(prefers-color-scheme: dark)" srcset="https://api.star-history.com/svg?repos=runjuu/InputSourcePro&type=date&theme=dark&legend=bottom-right" />
   <source media="(prefers-color-scheme: light)" srcset="https://api.star-history.com/svg?repos=runjuu/InputSourcePro&type=date&legend=bottom-right" />
   <img alt="Star History Chart" src="https://api.star-history.com/svg?repos=runjuu/InputSourcePro&type=date&legend=bottom-right" />
 </picture>
</a>

## License
Input Source Pro is licensed under the [GPL-3.0 License](LICENSE).
