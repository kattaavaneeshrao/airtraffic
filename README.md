<p align="left">
  <img src="airtraffic-icon.png" alt="AirTraffic" width="128" />
</p>

# AirTraffic

A macOS network CLI app that tracks per-app data usage, maintains a persistent history, and supports built-in data limits.

## Requirements

- **macOS 13 or later (Ventura or later)**
- **Homebrew** ([brew.sh](https://brew.sh/))

## Install

```bash
brew trust https://github.com/kattaavaneeshrao/airtraffic
brew tap kattaavaneeshrao/airtraffic https://github.com/kattaavaneeshrao/airtraffic
brew install kattaavaneeshrao/airtraffic/airtraffic
```

If you installed AirTraffic from the old `uvniche/airtraffic` tap, switch taps once. Removing the Homebrew package preserves your AirTraffic history and limits.

```bash
brew trust https://github.com/kattaavaneeshrao/airtraffic
brew tap kattaavaneeshrao/airtraffic https://github.com/kattaavaneeshrao/airtraffic
brew uninstall uvniche/airtraffic/airtraffic
brew untap uvniche/airtraffic
brew install kattaavaneeshrao/airtraffic/airtraffic
```

## Update

```bash
brew upgrade kattaavaneeshrao/airtraffic/airtraffic
```

## Run

```bash
airtraffic <command>
```

## Commands

`help` – shows all usage and limit commands.

`quit` – quits the app without removing its stored data or limits.

### Usage

`status` – shows how long the app has been running.

`live` – shows a live per-app view that refreshes every second.

`today` – shows per-app usage since 12:00 AM today.

`month` – shows per-app usage since 12:00 AM on the first day of the current month.

`since <dd:MM:yyyy HH:mm>` – shows per-app usage since a specific date and time.

`export <today|month|since>` – exports per-app usage as a CSV file.

### Limits

`limit <threshold>` – sets an overall daily data cap and sends a macOS notification when the cap is exceeded.

`limit <app> <threshold>` – sets a daily per-app data cap.

`limits` – shows all active limits with current usage versus the cap.

`limit clear <app|threshold>` – removes a limit.

## Uninstall

Quit AirTraffic and remove its stored data and login item:

```bash
airtraffic uninstall
```

Remove the Homebrew package:

```bash
brew uninstall kattaavaneeshrao/airtraffic/airtraffic
brew untap kattaavaneeshrao/airtraffic
```

## License

MIT
