<p align="center">
  <a href="https://inputsource.pro" target="_blank">
    <img height="200" src="https://inputsource.pro/img/app-icon.png" alt="Input Source Pro Logo">
  </a>
</p>

<h1 align="center">Input Source Pro</h1>

<p align="center">Automatic keyboard switching and input source tracking for macOS.</p>

<p align="center">
  <a href="https://inputsource.pro" target="_blank">Website</a> ·
  <a href="https://inputsource.pro/changelog" target="_blank">Releases</a> ·
  <a href="https://github.com/runjuu/InputSourcePro/discussions">Discussions</a>
</p>

Input Source Pro is a free, open-source macOS utility for multilingual typing. It switches keyboard layouts automatically by app, website, or terminal program, and shows your active input source right where you are working.

<table>
  <tr>
    <td>
      <a href="https://inputsource.pro">
        <img src="./imgs/switch-keyboard-base-on-app.gif" alt="Switch Keyboard Based on App" width="100%">
      </a>
    </td>
    <td>
      <a href="https://inputsource.pro">
        <img src="./imgs/switch-keyboard-base-on-browser.gif" alt="Switch Keyboard Based on Browser" width="100%">
      </a>
    </td>
  </tr>
</table>

<hr />

<p align="center">
  <a href="https://refine.sh?utm_source=github&utm_medium=readme&utm_campaign=inputsourcepro" target="_blank">
    <img src="https://refine.sh/banner.png" width="800" alt="Refine, a local Grammarly alternative for macOS" />
  </a>
</p>

<p align="center">
  Also by me: <a href="https://refine.sh?utm_source=github&utm_medium=readme&utm_campaign=inputsourcepro" target="_blank"><strong>Refine</strong></a>, a local Grammarly alternative for macOS that runs 100% offline.
</p>

<hr />

## Installation

Install with Homebrew:

```bash
brew install --cask input-source-pro
```

Or download the latest `.dmg` from the [Releases page](https://inputsource.pro/changelog).

## Features

### App and website rules

Set a default input source for any application, or for specific websites in Safari, Chrome, Chromium, Arc, Dia, Firefox, Zen, Edge, Brave, Vivaldi, Opera, Thorium, Helium, Comet, Aside, and Whale. Input Source Pro switches layouts automatically as you move between apps and browser tabs, and can optionally restore the last layout you used in each context.

### Terminal rules

Switch input sources based on the foreground CLI program (such as `nvim`, `lazygit`, or `claude`) in Ghostty, iTerm2, macOS Terminal, WezTerm, Alacritty, and Herdr, including panes inside `tmux`, `zellij`, and the Herdr TUI. CLI tools and editor integrations can also switch or push and pop layouts directly by writing to `~/Library/Application Support/Input Source Pro/terminal-control`.

<details>
<summary>Herdr setup and notes</summary>

Enable **Herdr** in Terminal Rules to follow the program in the displayed local terminal. Input Source Pro installs a small mod under `mods/input-source-pro` in that Herdr window's configuration directory and activates it while the window is frontmost. The mod tracks terminals swapped into the same pane. Rules pause when a dialog or an ambiguous layout obscures the terminal. Find shares the rule in a regular pane. Opening Find in a terminal peek pauses its rule until Herdr identifies the peek again.

For the **Herdr TUI** inside another supported terminal, enable Terminal Rules for the outer terminal. Split panes are supported in a local session with one client, one workspace, one tab, and no enabled remote machines. Other sessions and plugin terminal popups use the rule for the Herdr client itself. Client-local prompts, such as Rename Tab, keep the selected pane's rule.

</details>

### On-screen indicator

Display the active input source and Caps Lock changes near the text cursor, when switching apps or layouts, or as an always-on badge. Indicator size, alignment, and per-keyboard colors are all configurable.

### Per-app punctuation and function keys

- **Force English Punctuation.** Types standard ASCII symbols (`` ` ~ - _ $ ^ , . ; ' " [ ] ``) in chosen apps like code editors and terminals, even when a CJK or localized input source is active.
- **Function key mode.** Switches **F1-F12** per app between standard function keys (for IDEs and games) and macOS media keys (brightness, volume, playback), falling back to your system setting when an app has no override.

### Keyboard and modifier shortcuts

Switch input sources or cycle custom groups with standard key combinations, or assign single and combined modifier keys (such as Shift, Command, or Shift + Command) triggered on a single press or double-tap.

<p align="center">
  <a href="https://inputsource.pro">
    <img width="892" alt="Input Source Pro features overview" src="https://github.com/user-attachments/assets/351e2ac9-27d8-402e-8739-21c3f604a3c1" />
  </a>
</p>

## Building and contributing

Clone the repository and open `Input Source Pro.xcodeproj` in Xcode 27 or later (Swift 6.4 or later):

```bash
git clone git@github.com:runjuu/InputSourcePro.git
```

Swift Package Manager resolves dependencies automatically when the project opens; press `Cmd+B` to build.

Bug reports go in [GitHub Issues](https://github.com/runjuu/InputSourcePro/issues) (check existing issues first), and feature ideas or questions belong in [GitHub Discussions](https://github.com/runjuu/InputSourcePro/discussions). Before opening a pull request, read the [Contributing Guidelines](CONTRIBUTING.md) and [Code of Conduct](CODE_OF_CONDUCT.md).

## Sponsors

This project is made possible by all the sponsors supporting my work:

<p align="center">
  <a href="https://github.com/sponsors/runjuu">
    <img src="https://github.com/runjuu/runjuu/raw/refs/heads/main/sponsorkit/sponsors.svg" alt="Logos from Sponsors" />
  </a>
</p>

## Contributors

Thanks to all the people who have contributed to Input Source Pro:

<p align="center">
  <a href="https://github.com/runjuu/InputSourcePro/graphs/contributors">
    <img src="https://contrib.rocks/image?repo=runjuu/InputSourcePro" alt="Contributors" />
  </a>
</p>

## Star history

<p align="center">
  <a href="https://www.star-history.com/#runjuu/InputSourcePro&type=date&legend=bottom-right">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="https://api.star-history.com/svg?repos=runjuu/InputSourcePro&type=date&theme=dark&legend=bottom-right" />
      <source media="(prefers-color-scheme: light)" srcset="https://api.star-history.com/svg?repos=runjuu/InputSourcePro&type=date&legend=bottom-right" />
      <img alt="Star History Chart" src="https://api.star-history.com/svg?repos=runjuu/InputSourcePro&type=date&legend=bottom-right" />
    </picture>
  </a>
</p>

## License

Input Source Pro is licensed under the [GPL-3.0 License](LICENSE).
