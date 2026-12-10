Display-aware menu bar, and one-click bug reports.

- **Display layout change detection** — unplugging an external display can
  leave menu bar icons overlapping or misaligned: icons that get re-created
  during the reconfiguration re-read the spacing settings, so they render
  differently from icons that were there before. Gapbar now watches for
  display reconfigurations, re-checks the spacing keys immediately, and shows
  a menu hint — "Display layout changed — relaunch affected apps?" — that
  opens the relaunch picker, so re-spacing the affected icons is one click.
  The hint only appears when Gapbar's own spacing is in play.
- **Copy Debug Info** — a new menu item copies a complete diagnostic report
  to the clipboard: OS and capability verdict, spacing keys per domain,
  desired-vs-actual with the drift verdict, display topology, the Bartender
  conflict check, and the last hour of Gapbar's own log lines.
  `gapbar doctor` prints the exact same report, so reports from the menu and
  from the terminal are comparable.