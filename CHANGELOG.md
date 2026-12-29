# Changelog

Linkyard is a modified version of [Browserino](https://github.com/AlexStrNik/Browserino) by Aleksandr Strizhnev, released under the same GPL-3.0 license. This file lists what Linkyard changed.

## 1.4.1 - 2026-12-29

### Changed
- Linkyard opens links in an Ardia profile through Apple Events instead of Ardia's command line, so the Command Line plugin isn't needed. macOS asks once whether Linkyard may control Ardia; Settings → Permissions shows the answer.

### Fixed
- Links for an Ardia profile open in that profile while many programs, such as coding agents, are connected to Ardia. It refused Linkyard's command then, and the link was lost. When Ardia can't show the profile, Linkyard still sends it the link and says what to check.
- The alert for a profile Linkyard couldn't open links in waits until the picker closes. It took focus from the picker, which closed it along with its links.

## 1.4.0 - 2026-12-21

### Added
- Profiles for Brave, Vivaldi, Edge, Chromium, Comet and Firefox, including Firefox’s newer profile groups. Linkyard also detects compatible Chromium browsers with a standard profile folder. Settings can list Safari profiles and Search spaces. Those browsers handle routing themselves.
- Ardia profiles appear in Settings, the picker and rules. Enable the Command Line plugin in Ardia to open links in a particular profile.
- Settings → General can remove tracking parameters from links: `utm_source` and every other `utm_` tag, plus click IDs such as `fbclid`, `gclid` and `msclkid`, come out before your rules and the picker see the link. It's off by default.
- A Prism picker effect, after the animation OpenBot plays when you restart it to update: a rainbow ring spreads from the pointer, reveals the picker behind it and bends it like glass as it passes.
- **Recent Links** in the menu bar: the last five links Linkyard received, newest first, whether a rule opened them or the picker showed them. Choosing one opens the picker for it again without checking rules, for when the picker was missed or closed too soon, as with sign-in links that apps and command-line tools open. The list is kept in memory only and is gone when Linkyard quits.
- Rewrites in Settings → Rules change a link before your rules see it: a regular expression and a replacement that can use what it matched (`$1`, `$2`), with a field to try a link before you save. A link rewritten to another scheme opens in the app for it, so a Slack web link can open in the Slack app (see the FAQ in the README); when no app opens that scheme, the link goes on as it was. Holding ⌘ while clicking a link skips rewrites as well as rules.
- Settings → General → **Keep settings in a folder**: choose a folder, such as one in iCloud Drive or Dropbox, and Linkyard keeps `linkyard-settings.json` there up to date and picks up the changes another Mac makes to it, so your Macs share browsers, profiles, rules, apps and shortcuts. A folder that already has the file loads it. The file has the same shape as an exported one. Profile logos and the list of Arc spaces stay on each Mac.

### Changed
- Export, Reset and the settings folder leave out whether Linkyard has asked for Accessibility on this Mac, so a Mac that gets your settings from another one still asks for it.
- Export writes only Linkyard's own settings, with its keys sorted. It used to pick up a few macOS settings, such as key repeat, which Import then set for Linkyard alone.
- Releases run with macOS's hardened runtime, so another app can't start Linkyard with its own code injected (through `DYLD_INSERT_LIBRARIES`) to use Linkyard's Accessibility and Automation permissions.

### Fixed
- Hiding a browser no longer removes an identity’s logo from the picker. A logo on a visible profile still takes priority.
- A link a rule opens no longer closes the picker. When links for a rule and for the picker arrive together, or a rule link arrives while the picker is open, the browser opens it in the background, so the picker keeps focus and its links aren't lost. Links rewritten to an app work the same way. A browser or app that wasn't running can still come forward as it starts, as Safari does; the picker stays open and takes focus back.
- Rescan finds browsers macOS never registered to open links, like one in `/Applications/Web Browsers` or `~/Applications`: it looks in each folder under Where to look for browsers, and one level of subfolders, for apps that open web links.
- A browser installed twice, or one with a second app inside it (like ChatGPT Atlas), shows up once in Settings → Browsers, the rule form and the picker.
- A rule whose browser or app was uninstalled no longer swallows links that match it: Linkyard skips the rule, so the next rule or the picker gets the link.
- Saving a rule whose browser was uninstalled no longer drops the profile it opens in.
- Links that arrive together are no longer lost (Browserino issue 45). Links sent while the picker is open join the ones it shows instead of replacing them, so choosing a browser opens all of them; the bar under the list says how many links it holds, and copying copies them all, one per line. When one event carries several links, each is checked against your rules on its own, instead of rules and `linkyard://open` links being skipped for all of them.
- An app shows once in the picker, and only when every link it holds is for that app, instead of once per link.
- A `linkyard://open` link only opens an http or https link, and it's unwrapped whatever its case and however many links arrive at once. A web page could send other text through it, and Linkyard put it on the browser's command line as a switch when opening it in a Chrome or Helium profile or in a private window.
- Importing settings skips the keys an export leaves out, such as Sparkle's, and keeps a browser's private-window argument only when it's a known flag such as `--incognito`. A settings file someone sends you can't turn off update checks or make a browser run a program.

## 1.3.2 - 2026-10-31

### Added
- Helium profiles: Settings → Profiles detects them, and rules and the picker open links in a Helium profile the same way as in Chrome.

### Changed
- Once Linkyard detects Helium profiles, the picker shows each profile instead of one Helium entry. A shortcut or picker group set on that single entry has to be set again on a profile.

## 1.3.1 - 2026-10-26

### Changed
- Rules and browsers in Settings have a drag handle, and while you drag one the list reorders under the pointer, so you see the new order before you let go.

## 1.3.0 - 2026-10-23

### Added
- Linkyard updates itself from GitHub releases with [Sparkle](https://sparkle-project.org): it checks once a day (Settings → General, or **Check for Updates…** in the menu bar) and shows the release notes; install then, later, or let it install updates on its own. An update found while Linkyard runs in the background waits behind your windows, with a badge on Linkyard's Dock icon. Each download is checked against an EdDSA signature before it's installed. Copies from 1.2.1 and earlier don't have the updater, so the first version with it is installed by hand.

### Changed
- The app's build number now matches its version (it was always 1), which update checks compare.
- Releases are signed with Linkyard's own certificate instead of an ad-hoc signature, so macOS keeps Accessibility and the permission to control Dia and Arc when Linkyard updates. Moving to 1.3.0 asks for them one last time.

## 1.2.1

### Added
- Settings → Permissions lists what Linkyard needs macOS to allow, why, and whether it's allowed, with a button to allow it: Accessibility for window-title rules, and control of Dia and Arc for opening links in a profile or space.

### Fixed
- Rules that match a window title, like ones that tell Slack workspaces apart, stopped matching after an update: macOS turns Accessibility off for each new build, and Linkyard only ever asked once. It now asks again once per version when a rule needs it, and Settings → Rules says when those rules are skipped.

## 1.2.0

### Added
- Seven picker effects in Settings → Picker, listed under Effects: Restore (a burn in reverse that heals the picker from the bottom), Ink, Thaw, Crystallize, Ripple, Hologram and Materialize. They're drawn with Metal over a snapshot of the picker, which fades into the live picker as the effect ends; pressing a key or clicking ends it early. Reduce Motion turns them into a fade.
- An animation of the effects in the README.

## 1.1.0

### Added
- A choice of picker animations in Settings → Picker: none (the default), Fade, Rise, Zoom and Glow, with a Preview button. Zoom scales the whole window through the private AppKit method Arc and Dia use, and falls back to the system's window animation if that method is gone. Reduce Motion turns every animation into a fade.
- Search in Settings, covering every setting plus your browsers, profiles, rules and apps.
- Rules can be reordered by dragging one onto another; the first rule that matches still wins.

### Changed
- Settings is redesigned: a sidebar of panes with grouped sections and help text, a Picker pane for how the picker opens, and the browser search folders moved into Browsers. Resetting all settings now asks first, exported settings are saved as `linkyard-settings.json`, and the menu bar item reads Settings… instead of Preferences.
- The picker opens faster: it no longer fades in unless you choose an animation, its view is built once at launch and reused, and browser icons are rendered once instead of on every draw.
- Links open in Dia faster, and opening them no longer loads the AppleScript runtime (about 13 MB of memory): Linkyard sends Dia fewer Apple Events, built directly instead of through AppleScript. Arc still uses AppleScript.
- Closing Settings releases its views and memory.
- The picker closes as soon as you choose a browser instead of staying up until the browser responds.

### Fixed
- After "Reset all settings", Linkyard no longer copies your old Browserino settings back in on the next launch.
- Browser icons in the picker update after a browser updates, instead of keeping the old icon until Linkyard restarts.
- Pressing Esc while recording a shortcut cancels instead of saving Esc as the shortcut, and Delete removes the shortcut.
- Linkyard no longer crashes when a link arrives while the pointer is outside every screen, as can happen while displays are being connected or disconnected.

## 1.0.0

First Linkyard release, based on Browserino 1.1.16 plus the open [Chrome profile pull request #48](https://github.com/AlexStrNik/Browserino/pull/48) by Moti Levy.

### Added
- Arc spaces as picker items and rule targets, opened in the right space with AppleScript.
- Rules can match the app a link was clicked in and that app's window title, which tells Slack workspaces apart. The title is read through Accessibility, which Linkyard asks for on first launch.
- Hold ⌘ while clicking a link to skip your rules and get the picker.
- Dia profiles as picker items and rule targets, opened by profile name with AppleScript.
- Zen containers as picker items and rule targets, through the "Open external links in a container" Firefox add-on.
- A logo per profile, shown with a small badge of the browser it opens in, chosen from Settings → Profiles.
- A picker grouped by identity: one row per identity, one column per browser, keys 1–9 to open an identity, ←→ to switch browser.
- An option to open the picker in the center of the screen instead of at the cursor.
- A one-time import of Browserino settings on first launch.
- A new name, app icon and menu bar icon, and downloadable release builds.

### Changed
- The picker window now sizes itself to its content and is no longer resizable.
- The custom URL scheme is `linkyard://` instead of `browserino://`.

### Fixed
- Settings → Profiles mixed up rows when two browsers had a profile with the same name.
