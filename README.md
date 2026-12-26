<p align="center">
  <a href="https://inputsource.pro" target="_blank">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="./imgs/app-icon-dark.png">
      <source media="(prefers-color-scheme: light)" srcset="./imgs/app-icon-light.png">
      <img height="168" src="./imgs/app-icon-light.png" alt="Input Source Pro Logo">
    </picture>
  </a>
</p>

<h1 align="center">Input Source Pro</h1>

<p align="center">Automatic keyboard switching and input source tracking for macOS.</p>

<p align="center">
  <a href="https://inputsource.pro" target="_blank">Website</a> ·
  <a href="https://inputsource.pro/changelog" target="_blank">Releases</a> ·
  <a href="https://github.com/runjuu/InputSourcePro/discussions">Discussions</a> ·
  <a href="#contributors">Contributors</a>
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

Set a default input source for any application, or for specific websites in Safari, Chrome, Chromium, Arc, Dia, Firefox, Zen, Edge, Brave, Vivaldi, Opera, Thorium, Helium, Comet, Aside, Whale, and ego lite. Match URLs by **Domain**, **Domain Suffix**, or **Regular Expression**, set a dedicated layout for the browser address bar, and optionally restore the last layout you used in each context.

### Terminal rules

Switch input sources based on the foreground CLI program (such as `nvim`, `lazygit`, or `claude`) in Ghostty, iTerm2, macOS Terminal, WezTerm, Alacritty, Herdr, and Rex, including panes inside `tmux`, `zellij`, and the Herdr TUI. CLI tools and editor integrations can also switch or push and pop layouts directly by writing to `~/Library/Application Support/Input Source Pro/terminal-control`.

<details>
<summary>Terminal setup and notes (Herdr, Rex)</summary>

- **Herdr**: Enable **Herdr** in Terminal Rules to follow the program in the displayed local terminal. Input Source Pro installs a small mod under `mods/input-source-pro` in that Herdr window's configuration directory and activates it while the window is frontmost. The mod tracks terminals swapped into the same pane. Rules pause when a dialog or an ambiguous layout obscures the terminal. Find shares the rule in a regular pane; opening Find in a terminal peek pauses its rule until Herdr identifies the peek again.
- **Herdr TUI**: For the **Herdr TUI** inside another supported terminal, enable Terminal Rules for the outer terminal. Split panes are supported in a local session with one client, one workspace, one tab, and no enabled remote machines. Other sessions and plugin terminal popups use the rule for the Herdr client itself. Client-local prompts, such as Rename Tab, keep the selected pane's rule.
- **Rex**: Enable **Rex** in Terminal Rules and grant Input Source Pro **Accessibility** access (in Privacy & Security) plus **Automation** access when prompted so it can identify the focused local pane. Remote sessions, Find, the tab filter, and the command palette fall back to the App Rule, as does any pane whose focus cannot be read.

</details>

### On-screen indicator

- **Placement & triggers**: Display the active input source and Caps Lock changes near the text cursor, following the mouse pointer, anchored relative to the window or screen, or as an always-on badge with configurable triggers.
- **Custom styling & Liquid Glass**: Customize content (icon/title), size, spacing, opacity, corner roundness, Liquid Glass style and tint, Caps Lock style, animations, and auto-hide delay.
- **Color schemes**: Follow the system Light/Dark appearance or assign custom colors per input source.

### Per-app punctuation and function keys

- **Force Half-Width Punctuation**: Types standard ASCII symbols (`` ` ~ - _ $ ^ , . ; ' " [ ] ``) in chosen apps like code editors and terminals, even when a CJK or full-width input source is active.
- **Function key mode**: Switches **F1-F12** per app between standard function keys (for IDEs and games) and macOS media keys (brightness, volume, playback), falling back to your system setting when an app has no override.

### Keyboard and modifier shortcuts

Switch input sources or cycle through **Switch Groups** with a standard shortcut, a single modifier, or a modifier combination such as Shift + Command. For a single modifier such as Shift, choose a single press or a double-tap.

### Troubleshooting and settings backup

- **Built-in macOS fixes**: Workarounds for CJKV input source switching glitches, macOS 14+ text cursor lag (`CursorUIViewService`), and hiding the macOS system input source indicator.
- **Backup and restore** saves app preferences, rules, color schemes, and shortcuts as JSON. Update frequency and beta enrollment stay on each Mac. To restore without a confirmation prompt, run `open "inputsourcepro://import?path=/absolute/path/settings.json"` in Terminal with the full path to your backup.

<table>
  <tr>
    <td>
      <a href="https://inputsource.pro">
        <picture>
          <source media="(prefers-color-scheme: dark)" srcset="./imgs/settings-general-dark.png">
          <source media="(prefers-color-scheme: light)" srcset="./imgs/settings-general-light.png">
          <img src="./imgs/settings-general-light.png" alt="General Settings" width="100%">
        </picture>
      </a>
    </td>
    <td>
      <a href="https://inputsource.pro">
        <picture>
          <source media="(prefers-color-scheme: dark)" srcset="./imgs/settings-appearance-dark.png">
          <source media="(prefers-color-scheme: light)" srcset="./imgs/settings-appearance-light.png">
          <img src="./imgs/settings-appearance-light.png" alt="Appearance Settings" width="100%">
        </picture>
      </a>
    </td>
  </tr>
</table>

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

Thanks to everyone who has helped build and improve Input Source Pro!

- **[@runjuu](https://github.com/runjuu)** — Creator & lead maintainer.
- **[@Xicrosoft](https://github.com/Xicrosoft)** — Liquid Glass adaptation & UI/UX redesign.
- **[@fanyange](https://github.com/fanyange)** — Terminal Rules for foreground CLI programs.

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
