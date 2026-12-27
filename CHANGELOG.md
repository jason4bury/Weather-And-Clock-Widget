# Changelog

All notable changes to this project are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), with versions numbered
`<major>.<minor>` and a two-digit minor (v1.00, v1.01 ... v1.10) to match the release folder names.

## [Unreleased]

## [1.05] - 2026-12-27

### Changed
- **Help** has a new look, like Download Queue Board's: buttons along the top for each topic (Getting started, The weather and More), a big title for the page, headings in the app's colour, and lists with bullets and numbers so the steps are easier to follow. The wording is the same, just grouped into pages.

## [1.04] - 2026-12-26

### Changed
- Easier-to-see scrollbars in the light look: the scrollbar handle is darker, so it stands out clearly against the page. The dark look is unchanged.

## [1.03] - 2026-12-26

### Changed
- **Finding a place** in Settings no longer freezes the Settings window while Open-Meteo answers. It says Searching..., the Find button waits until the answer is in, and the 15-second time limit still applies. You can close Settings in the middle of a search.
- Tidied the code: the few places where the app deliberately lets a small problem pass (for example when Windows has no light/dark setting to read) now say why. Nothing you see changes.

## [1.02] - 2026-12-26
### Changed
- **Time limit on web look-ups:** getting the forecast and finding a place now stop waiting after 15 seconds if Open-Meteo doesn't answer, and say so in plain words.

## [1.01] - 2026-12-25
### Changed
- **Help** now names every button: the 24-hour (14:30) and 12-hour (2:30 pm) clock choices.

## [1.00] - 2026-12-14
First release.

### Added
- A small desktop panel with no frame: the time and date, the weather now, the next 6 hours and the next 5 days.
- Free forecast from Open-Meteo every 15 minutes, fetched in the background; the last forecast is kept if the internet is down.
- Find your place by name in Settings.
- Drag it anywhere (it remembers where); right-click menu and hover buttons; F1 Help, F5 get the forecast now.
- Click the widget (without dragging) to open Open-Meteo's page for your place, with a chart of the days ahead.
- Settings: °C/°F, mph/km/h/m/s, 24/12-hour clock and seconds, four sizes, background, hide the hours and days, always on top, taskbar button, start with Windows, Light/Dark/same as Windows.
- Drawn weather pictures that suit the light and dark looks; Chocolate colour.
