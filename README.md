<p align="center">
  <img src="assets/Weather-And-Clock-Widget.png" alt="Weather and Clock Widget icon" width="128">
</p>

# Weather and Clock Widget

A small desktop panel with the time, the date and a free weather forecast.

![Version](https://img.shields.io/badge/version-v1.03-blue) ![Platform](https://img.shields.io/badge/platform-Windows-0078D6) ![PowerShell](https://img.shields.io/badge/PowerShell-5.1-5391FE) ![Licence](https://img.shields.io/badge/licence-MIT-green) ![Last commit](https://img.shields.io/github/last-commit/jason4bury/Weather-And-Clock-Widget)

## ✨ Features

Weather and Clock Widget is a PowerShell/WPF tool that puts a small panel on your desktop with the time, the date and the weather where you are.

- **Clock and date**: big and easy to read, 24-hour or 12-hour, with or without seconds.
- **The weather now**: a picture of the weather, the temperature, what it feels like, the wind, the humidity and today's highest and lowest. Hover over the place for sunrise and sunset.
- **The next 6 hours and 5 days**: each with its picture and temperature, and the chance of rain when it's 10% or more. Hover over any of them for more.
- **Free forecast, no key**: from [Open-Meteo.com](https://open-meteo.com/) every 15 minutes, in the background so the clock never stops. If the internet is down it keeps the last forecast and says how old it is.
- **Find your place by name**: type a town, press Find and pick the right one (the county or state and country tell same-named places apart).
- **Drag it anywhere**: it opens in the same place next time. Right-click for the menu; small buttons show when the mouse is over it.
- **Click for more**: a click opens Open-Meteo's page for your place, with a chart of the temperature and chance of rain for the days ahead.
- **Your way**: °C or °F; mph, km/h or m/s; four sizes; how see-through it is; hide the hours and days for a smaller panel; always on top; a taskbar button or not; start with Windows.
- **Light or dark**: Light, Dark or the same as Windows.

## 🖼️ Screenshots

![Weather and Clock Widget, light look](docs/screenshots/main-window.png)

![Weather and Clock Widget, dark look](docs/screenshots/dark.png)

## 📋 Requirements

- Windows 10 or 11.
- Windows PowerShell 5.1 (built into Windows) with .NET Framework 4.7.2 or later.
- An internet connection for the forecast (the clock works without one).

## 📦 Installation

1. Download `Weather-and-Clock-Widget-v1.03.zip` from the [latest release](../../releases/latest) and unzip it wherever you like to keep it.
2. Double-click **Weather and Clock Widget.cmd** in the unzipped folder. It makes a **Weather and Clock Widget** shortcut there and in the Start menu, and starts the tool. From then on, use the shortcut, the Start menu or a pinned taskbar button.

Nothing is installed and no Windows settings are changed. The shortcut runs the script with PowerShell's execution policy bypassed for that run only.

**From the repo:** clone it and double-click **Start Weather and Clock Widget.cmd**.

### Why no exe

Home tools used to ship as PS2EXE exes, and antivirus programs (ESET among them) kept flagging those exes as generic trojans by mistake. A plain script and a shortcut give the same one-click start without the false alarms, and you can read exactly what runs.

### Build a release

Double-click **Build.cmd** in the repo folder. It reads `build.json`, checks every script for syntax errors and that `$script:AppVersion` matches the newest `CHANGELOG.md` entry (if the version lives in a file of its own, add `"VersionFile": "src\\<file>.ps1"` to `build.json`; that file can call it `$script:<Name>Version`), runs PSScriptAnalyzer if it's installed, copies the release files into `..\Builds\Weather and Clock Widget v<version>\`, zips that folder for the GitHub release, refreshes `..\Builds\Weather and Clock Widget.lnk` (what the Home Launcher starts) and scans the result with ESET's command-line scanner if it's installed.

## 🚀 Usage

1. Start Weather and Clock Widget (the shortcut, the Start menu, or **Weather and Clock Widget.cmd**).
2. The first time, Settings opens: type your town or city, press **Find**, pick the right one and press **Save**, then **Close**.
3. Drag the widget where you want it. Click it (without moving it) to open Open-Meteo's page for your place. Right-click it (or use the small buttons at the bottom) for Settings, Help, About, hiding the next hours and days, always on top, and Close.
4. **F5** gets the forecast now and **F1** opens Help.

## ⚙️ Configuration

Everything is set in **Settings**: your place, the units, the clock, the size, the background, what it shows, always on top, the taskbar button, starting with Windows and the look. Starting with Windows puts a shortcut in your Startup folder; untick it to take it away.

**Where settings live:** `%APPDATA%\Weather and Clock Widget\` holds `settings.json` and `forecast.json` (the last forecast). It stays on your PC and is never inside the repo or the `Builds\` folder, so rebuilding or updating can't touch it.

**What's sent where:** only your place's map position, to Open-Meteo, to get the forecast (and the name you type in Find, to Open-Meteo's place search). No account or key.

### Data credit

Weather data by [Open-Meteo.com](https://open-meteo.com/), under the [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) licence. It isn't covered by this repo's MIT licence, and this app isn't linked with Open-Meteo.

## 📝 Changelog

See [CHANGELOG.md](CHANGELOG.md).

## 📄 Licence

[MIT](LICENSE). Copyright (c) 2026 Jason Rhodes.

Created by Jason Rhodes, built with Claude (Anthropic).
