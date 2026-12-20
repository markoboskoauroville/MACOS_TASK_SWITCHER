**State 20.12.2026, v19: the APPLICATION SWITCHER** (Marko: "this button when it's pressed invites Application Switcher ... open in full screen on Mac and then my remote viewer is going to focus on this"; full words in momentaryupdates.md). app/Switchboard.swift: `AppHistory` (every regular app: open now / closed, `used` and `closed` times, in ~/.config/dock.json "history", cap 60, updated on activate/launch/terminate) and `Switchboard` (a full-screen non-activating panel, level popUpMenu, titled "Application Switcher", on the screen the phone views; a column in the phone's shape (aspect from the phone) in the middle: title strip, square tiles three across with no gaps, icon + name; open apps first, the last used top left lit amber; a strip "OPEN BEFORE, CLOSED NOW", then the closed ones, last closed first, dimmed; drag or wheel scrolls; a click picks: a Dock app opens as the square opens it (companions), another is activated or started; a click beside the column or ESC closes). Doors on :8861: `/switcher/open?aspect=&px=&py=` (answers the column in VNC picture pixels + tw/th), `/switcher/close`, `/switcher/state` ({open, seq, picked}), `/switcher/list`. Distributed notification `community.auroville.dockswitcher.switcher` toggles it. The ⌃ square is untouched. Proof docs/proof/application_switcher_v19.png (the panel only, `screencapture -l <id>`: wincap takes layer 0 windows only and this panel is above them).

# TAKEOVER: macOS Task Switcher

**31.10.2026, v11: TOP on the first row.** Marko: *"Each needs to have the same user interface elements. On, off and top"*.
TopWord beside ✕ (green = settings window `.floating`, UserDefaults `onTop`, applied at launch); OFF, TOP, PERMISSIONS, ✕
are Accessibility buttons (`off`, `top`, `permissions`, `close`). `DockSwitcher --shot <png>`: a picture of the window
without starting the switcher, the window held behind everything 4 s for an Accessibility check.

Two generations side by side until Marko confirms the second:

- **Lua** (switcher.lua, grid.lua, weather.lua, calendar.lua), loaded by MANTRA_STAR `apps/dock.lua` in Hammerspoon.
- **Swift**, `Dock Switcher (Mantra).app`, from `app/`:
  - `Store.swift`: `~/.config/dock.json`, read fresh and written whole, unknown keys kept (`enabled` is the Lua one's and is not touched).
  - `Dock.swift`: the Dock's persistent-apps through CFPreferences (the plist file as fallback), Finder first, icons from NSWorkspace; mru / use / order; the learned order and "back".
  - `Grid.swift`: one non-activating NSPanel per screen at the popUpMenu level (the square: drawing, hover, click, drag across screens), and the clock panels. The square's panel on the mouse's screen becomes key, so it takes the keys without activating the app; the front app stays in front.
  - `Keys.swift`: the Carbon hot key (⌃` and its ⇧ twin) and the listen-only event tap for ⌃ tapped twice (needs Accessibility; retried every 2 s).
  - `Weather.swift`, `CalendarFeed.swift`: ports of weather.lua and calendar.lua, the same keys in dock.json.
  - `Remote.swift` (v6, 26.10.2026): the phone's dock (Mantra Remote's DOCK). HTTP on :8861, home network and Tailscale
    only: `/apps` (the square's list, running, front), `/icon?id=` (PNG 192), `/open?id=` (the square's open()), and
    `/menu` and `/menuclose` (v7: the front app's menu opened by AXPress, all closed by AXCancel; MANTRA_MANIFEST
    mac-through-accessibility.md), `/keys?after=N` (keys the ⌃⌃ tap has seen, held up to 3 s until it passes N: the phone's landing line).
    macOS Local Network privacy holds back connections from the home Wi-Fi; Tailscale's 100.79.251.19 always answers.
  - `App.swift`: the Switcher (step, move, commit, cancel, Q, H, drop, open, Resolve's companions), the settings window, the Toast, VERSION.
- Build: `./build.sh`. Version: `VERSION` in `app/App.swift`, a whole number, drawn under the icon and shown in the window.
- Test without a hand: post `community.auroville.dockswitcher.step` (opens or walks) and `.close` (a DistributedNotificationCenter
  notification), then `screencapture` the screens.


## From the former README (9.11.2026)

# macOS Task Switcher — a Dock replacement for Hammerspoon

**⌘Tab over everything on your Dock, running or not. ⌃` (or a double tap on ⌃) opens a square of your Dock's own icons in
the middle of every screen at once, and it stays open: ` moves the light, ⏎ or a click brings the lit
app to the front, or launches it; ⎋ or a click outside closes it. Q quits, H hides, and the order
learns your habits. A clock, the date, today's weather and your next event stand under it.**

Four Lua files, no server, no daemon, nothing running until you start it. Written for Marko Boško's
Mac on 9.9.2026, from his words: "a launcher and switcher at the same time acting same as Command
Tab, but can launch what is not launched ... a square menu in the middle of both screens ... when I
pick the app it becomes first one ... it gets the icon exactly the same images like on the dock."

## What it does

| Key | What it does |
|-----|--------------|
| ⌃` | opens the square, the light on the app you used before this one; ⌃` again moves the light on, ⌃⇧` back |
| ⌃ tapped twice | two taps on ⌃ alone within 0.4 s open the square the same way, and close it again while it is open (13.9.2026); a key or another modifier between the taps means nothing |
| dragging an icon | picks it up and drops it on another cell: it moves there, the others slide, and from then on the order is yours (13.9.2026, "I can grab the icon and move it to another location"); a row in the settings hands the order back to your habits |
| ` or Tab | moves the light on; with ⇧ back |
| ← → ↑ ↓ | walk the grid |
| ⏎ | bring the lit app to the front, launching it if it is not running |
| Q | quit the lit app, politely, as ⌘Q does inside ⌘Tab; the square stays, its dot goes out |
| H | hide the lit app |
| ⎋ | close the square, jump nowhere; a click anywhere outside the square does the same, and so does a double tap on ⌃ |
| the mouse | hovering lights a cell (its icon grows a little), a click on it is the jump |

The square stays open until you choose or close it (Marko, 10.9.2026: "it should stay open until I
press escape or click out of it ... control + tick opens it, and then tick is selecting and enter is
activating the app. Or mouse is activating the app"). Letting go of ⌃ means nothing.

- **A clock at the bottom centre of every screen** while the square is open (13.9.2026), white letters on a
  half-transparent black plate, so a glance at the switcher is a glance at the clock and the letters read on
  a white window too. Since 14.9.2026 it is a stack, every line centred ("one on top of the other in the
  center view. So first I have a clock, which is the biggest font. Then I have date, which is the smallest
  font. And then in the same small font, you give me weather", "weather data should be one line"):

        09:08:36
        Monday, 14 September 2026
        19° – 23°   rain   87%

- **Today's weather, the small line under the date** (14.9.2026, "once a day, first time when it is started a
  call to some weather service ... minimum temperature / maximum temperature and one word: sunny, cloudy,
  rain, 18%, 20%"): the lowest and highest temperature of the day, one word for the sky (sunny, cloudy, fog,
  drizzle, rain, showers, snow, storm) and the highest chance of rain. The forecast comes from KNMI, the
  Dutch national weather service, whose Harmonie model covers Europe and is served by Open-Meteo without a
  key (`weather.lua`); where KNMI has nothing, Open-Meteo's best model for the place answers instead. It is
  fetched once a day: when the switcher starts, and again only when the square opens on a new day. The
  place is Zagreb until "Set the place for the weather…" in the settings names another (any town, geocoded
  by Open-Meteo); "Weather today: …" shows the forecast, where it came from and when, and a click fetches it
  again. Without a network the stack is the clock and the date alone and tries again ten minutes later at
  the earliest.

- **The next event of a Google Calendar, a small line under the weather** (14.9.2026, "connect this app with my
  Google Calendar ... display the title of my next event"): `12:00   12. NEWS` today, `Tue 15:00   15. NEWS` this
  week, `24 Sep 12:00   12. NEWS` beyond, all-day events by their day. Hammerspoon has no Google account, so the
  connection is the calendar's **secret address in iCal format** (Google Calendar, signed in as the calendar's
  owner → Settings → Settings for my calendars → the calendar → Integrate calendar → Secret address in iCal
  format): paste it into "Set the calendar's secret address…" in the settings. It is kept in `~/.config/dock.json`,
  never shown again and never in this repository. The calendar is fetched when the switcher starts and when the
  square opens a quarter of an hour or more after the last fetch; the coming ninety days of events are kept, so
  the line moves on to the next event by itself. `calendar.lua` reads the .ics itself: single events, all-day
  events, UTC times, series (daily, weekly with days, monthly, yearly, with interval, count and until), excluded
  dates, and instances moved or removed from a series. "Next event: …" in the settings fetches again; "Forget
  the calendar" takes the address out.

- **The list is your Dock's.** Read from `~/Library/Preferences/com.apple.dock.plist`, `persistent-apps`,
  again whenever the Dock changes; Finder is added by hand because the Dock does not list it. The icons
  are the bundles' own, the very images the Dock draws.
- **The same square on every screen.** One canvas per screen with the same elements, above every
  window, on every space. Unplug a screen and its square goes.
- **The order learns your habits.** The first cell is the app in front, the second the one you used
  before it (so a tap is "back"), then the most opened first, and the never opened last in Dock order.
  Every activation counts, from any road, through an application watcher; the counts and the order live
  in `~/.config/dock.json`.
- **Or the order is yours.** Drag an icon to another cell while the square is open and it stays there:
  the cells keep your order, an app new to the Dock joins at the end, and the square opens with the
  light on the app you used before this one, so ⏎ is still "back". "Learn the order from my habits
  again" in the settings forgets it (13.9.2026).

## The Swift app (13.10.2026): Dock Switcher (Mantra)

Marko, 13.10.2026: "We are quitting the Lua, no more Lua, only Swift." The same switcher is now a native app,
`/Applications/Dock Switcher (Mantra).app` (`app/`, built and signed "Mantra Apps" by `./build.sh`, the icon drawn by
`icon/make_icon.swift` with the version). Everything above holds, from the same `~/.config/dock.json`: the square on
every screen, ⌃` / ⌃⇧`, ⌃ tapped twice, the keys inside the square, hover, click, drag, the learned or dragged order,
the clock's stack with today's weather (KNMI through Open-Meteo) and the next calendar event, and Resolve's companions
from `~/.config/star-launch.json` (rows of the Swift star, `~/.config/star-rows.json`: a Swift app is opened, a Lua
one started through `hs`). The settings are its window (the star opens and quits the app; closing the window leaves
the switcher working). It needs Accessibility once, for the double tap on ⌃. A test or a script opens and closes the
square with the distributed notifications `community.auroville.dockswitcher.step` and `.close`.

The Lua files stay until Marko has tried the Swift app; then they go.

## Install

Hammerspoon with Accessibility permission. Then:

    git clone https://github.com/markoboskoauroville/MACOS_TASK_SWITCHER ~/Developer/MACOS_TASK_SWITCHER

and in `~/.hammerspoon/init.lua`:

    TASK_SWITCHER = dofile(os.getenv("HOME") .. "/Developer/MACOS_TASK_SWITCHER/switcher.lua")
    TASK_SWITCHER.start()

Reload Hammerspoon. ⌃` is the default; `TASK_SWITCHER.menu()` returns the settings rows (change the
shortcut, the double tap on and off, forget the dragged order, re-read the Dock). `TASK_SWITCHER.onOpen`
may be set to a function `(app, launched)`: it is called after every jump made through the square, with
the app (`id`, `name`, `path`) and whether the jump launched it or only brought it forward, so something
else can follow (on Marko's Mac the star menu starts Resolve's companions when Resolve is launched here) for any menu you want to put them in. On Marko's Mac the star menu
(MANTRA_STAR, `apps/dock.lua`) is that menu: a tick starts it, a second tick stops it.

The shortcut is words joined by plus in `~/.config/dock.json` (`"hotkey": "ctrl+\`"`, or `alt+space`);
any modifier will do. `"double"` is the longest gap between two taps on ⌃ (0.4; 0 turns it off);
`"order"` is the list of bundle ids as you dragged them, absent while the order learns your habits;
`"weather"` holds the place, its coordinates and today's forecast (`TASK_SWITCHER.weather().setPlace("Split")`
changes the place from a script); `"calendar"` holds the secret address and the fetched events
(`TASK_SWITCHER.calendar().setAddress(url)` from a script).

## Files

    switcher.lua     the whole switcher: the Dock list, the order, the keys, the mouse, the jump
    grid.lua         the square: one canvas per screen, icons, names, dots, the lit cell, the clock's stack
    weather.lua      today's weather for the clock's stack: KNMI through Open-Meteo, once a day, the place
    calendar.lua     the next event for the clock's stack: a Google Calendar's secret iCal address, read here
    ~/.config/dock.json   your counts, your dragged order, your shortcut, today's weather (never in the repository)

MIT licence. Built with Claude Code.

**ON / OFF and ✕ (v4, 19.10.2026).** The first row of the window is DOCK SWITCHER ON / OFF (Marko: "In the top of every
user interface, there will now be an on/off switch"). Running is ON; OFF closes the square if it is open, gives ⌃` back
and quits the app (the ⌃⌃ tap goes with it). A ✕ at the far upper right of that row closes the window only and the
switcher keeps working (Marko: "please unify the position of the close button on every application. It's far upper
right corner"); the star's open brings the window back, and `--login` still starts it without one.

## State at close, 13.11.2026

Dock Switcher v17 (13.11.2026): no Hammerspoon call for companions (Hammerspoon is removed).
