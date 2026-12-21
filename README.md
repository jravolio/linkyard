<div align="center">

<img src="docs/assets/linkyard-banner.png" alt="Linkyard: every link to the right browser, as the right you" width="820">

<p>
  <a href="https://github.com/jravolio/linkyard/releases/latest"><img src="https://img.shields.io/github/v/release/jravolio/linkyard?style=for-the-badge&label=download&color=34C759" alt="Latest release"></a>
  <a href="https://github.com/jravolio/linkyard/actions/workflows/ci.yml"><img src="https://img.shields.io/github/actions/workflow/status/jravolio/linkyard/ci.yml?branch=main&style=for-the-badge&label=build" alt="Build"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-GPL--3.0-007EC6?style=for-the-badge" alt="GPL-3.0 license"></a>
  <img src="https://img.shields.io/badge/macOS-13%2B-1C1C1E?style=for-the-badge&logo=apple&logoColor=white" alt="macOS 13 or later">
  <img src="https://img.shields.io/badge/Swift-SwiftUI-F05138?style=for-the-badge&logo=swift&logoColor=white" alt="Swift and SwiftUI">
  <a href="#-ai-disclosure"><img src="https://img.shields.io/badge/built_with-Claude-D97757?style=for-the-badge&logo=claude&logoColor=white" alt="Built with Claude"></a>
  <a href="https://github.com/AlexStrNik/Browserino"><img src="https://img.shields.io/badge/continues-Browserino-5B7CFF?style=for-the-badge" alt="A continuation of Browserino"></a>
</p>

<p><a href="#-features">Features</a> · <a href="#-install">Install</a> · <a href="#-set-up-profiles">Profiles</a> · <a href="#-build-from-source">Build</a> · <a href="#-faq">FAQ</a> · <a href="#-credits">Credits</a></p>

</div>

<br>

<p align="center">
  <img src="docs/assets/linkyard-hero.png" alt="The Linkyard picker: one row per identity (Personal, Work, Northwind, Side Project), one column per browser" width="900">
  <br>
  <sub>The real picker, rendered from the app with demo profiles</sub>
</p>

Linkyard is a tiny link router for macOS. Make it your default browser, and every link you click in Slack, Mail, Notion or anywhere else comes to Linkyard first. Rules send it straight to the right place; otherwise a small picker asks **who you are** (Personal, Work, a client) and **which browser** to use, and the link opens in that browser's matching profile.

> [!NOTE]
> Linkyard is a community continuation of **[Browserino](https://github.com/AlexStrNik/Browserino)** by Aleksandr Strizhnev ([@AlexStrNik](https://github.com/AlexStrNik)). Browserino is the foundation of everything here, and all the credit for it goes to him and its contributors. Linkyard keeps the full project history, the same GPL-3.0 license, and adds profile support for more browsers plus a few opinions of its own. The changes are listed in [CHANGELOG.md](CHANGELOG.md).

## ✨ Features

- 🪪 **Identities, not just browsers**: the picker shows one row per identity, with each browser that has a matching profile in its own column. Press **1–9** to open an identity in its first browser.
- 🧭 **Browser profiles** in Chrome, Brave, Vivaldi, Edge, Chromium, Comet, Helium, Firefox, Ardia and Dia, plus Arc spaces and Zen containers. Safari and Search handle profile or space selection themselves.
- 🖼️ **A logo per profile**: give each profile its company's logo; the picker draws it with a small badge of the browser it opens in.
- 🚦 **Rules**: match a link by URL pattern, by the app it was clicked in, or by that app's window title (handy for telling Slack workspaces apart), and send it to a browser and profile without asking.
- 📱 **Apps**: open links for certain sites straight in their Mac app.
- 🕘 **Recent Links**: missed the picker or closed it too soon, say on a sign-in link a CLI opened? The menu bar keeps the last five links, in memory only, and opens the picker for any of them again.
- ⌨️ **Keyboard first**: ↑↓ picks the identity, ←→ the browser, ↵ opens, ⇧↵ opens a private window, ⌥⌘C copies the link, Esc closes. Hold ⌘ while clicking a link to skip your rewrites and rules.
- 🎯 **Opens where you look**: at the cursor or in the center of the screen, instantly or with an animation you can preview: Fade, Rise, Zoom, a Dia-style Glow, or one of eight effects, from a burn in reverse to a hologram scan or OpenBot's rainbow ring.
- 🧹 **Clean links**: optionally remove tracking tags such as `utm_source` and `fbclid` from every link before your rules, the picker and the browser see it.
- 🔎 **Searchable Settings**: find any setting, browser, profile, rule or app from the sidebar search.
- ☁️ **Settings in a folder**: keep your settings in iCloud Drive, Dropbox or any folder you sync, and every Mac running Linkyard stays in step (Settings → General). Profile logos and the list of Arc spaces aren't in the file; each Mac keeps its own.
- 🔄 **Updates itself**: Linkyard checks GitHub for a new release once a day and shows what changed; install it then, later, or let Linkyard install updates on its own. From 1.3.0 on, permissions you allowed stay allowed. **Check for Updates…** is in the menu bar.
- 🔁 **Coming from Browserino?** Linkyard imports your Browserino settings the first time it starts.

## 📸 Screenshots

<p align="center">
  <img src="docs/assets/picker-animations.gif" alt="The picker opening with each effect in turn: Restore, Ink, Thaw, Crystallize, Ripple, Hologram, Materialize and Prism" width="640"><br>
  <sub>The eight picker effects in Settings → Picker, recorded from the app</sub>
</p>

<table>
  <tr>
    <td width="50%" align="center"><img src="docs/assets/screenshots/settings-profiles.png" alt="Settings, Profiles: Dia profiles and Zen containers with their logos"><br><sub>Profiles, each with its own logo</sub></td>
    <td width="50%" align="center"><img src="docs/assets/screenshots/settings-rules.png" alt="Settings, Rules: a rewrite that sends Slack web links to the Slack app, links from Slack, Teams and Telegram sent to Dia, and GitHub links sent to Zen"><br><sub>Rules by link, source app or Slack workspace</sub></td>
  </tr>
</table>

## 📦 Install

Download `Linkyard-<version>.zip` from the [latest release](https://github.com/jravolio/linkyard/releases/latest), unzip it and drag **Linkyard.app** into Applications. After that, Linkyard updates itself; versions before updates were added need to be replaced by hand once.

**First launch:**

1. Linkyard isn't notarized by Apple, so macOS blocks it the first time. Open **System Settings → Privacy & Security** and click **Open Anyway**. This happens once.
2. In Linkyard's Settings → **General**, make it your default browser.
3. Allow **Accessibility** when asked. Rules that look at window titles (like Slack workspaces) need it. Settings → Permissions shows everything Linkyard needs and whether it's allowed.
4. Allow Linkyard to control **Arc** and **Dia** the first time it opens a link in them. That's how it picks the space or profile.

## 🧩 Set up profiles

Open Settings → **Profiles** to detect profiles, rename them, hide the ones you don't use, or click an icon to give a profile a logo. Profiles with the same name in different browsers become one identity in the picker. Click **Detect** after adding a profile.

<details>
<summary><b>Firefox</b></summary>

Linkyard reads both the classic profile list and Firefox’s newer profile groups. If the list is empty, open Firefox once and make sure macOS allows Linkyard to read the Firefox profile folder. Linkyard checks that the selected folder is still registered before opening a link.

</details>

<details>
<summary><b>Safari and Search</b></summary>

Click **Detect** to list saved Safari profiles or Search spaces when macOS allows access. Linkyard only displays the names in Settings. Pick the browser in the picker or a rule, and the browser chooses the destination.

- In Safari, visit the site, then choose [Settings → Websites → Open Links With Profile](https://support.apple.com/en-us/105100). Safari can reuse a different profile if the site is already open there.
- In [Search by Office Commun](https://searchbrowser.app/faq), enable Spaces, then use **Settings → Spaces & Pins → Ask which space for links from other apps** or **Send links to a space**.

</details>

<details>
<summary><b>Dia</b></summary>

Dia doesn't accept the usual command-line flag for picking a profile, so Linkyard asks Dia through Apple Events to open the link in the profile with that name. Keep Dia's profile names the same as the ones in Linkyard.
</details>

<details>
<summary><b>Zen</b></summary>

Zen keeps each identity in a container, and Linkyard opens links in a container through a small Firefox add-on:

1. Install [Open external links in a container](https://addons.mozilla.org/firefox/addon/open-url-in-container/) in Zen.
2. In `about:config`, set `zen.workspaces.force-container-workspace` to `true`. A link opened in a container then lands in the workspace that uses that container.
3. Name the containers the way you want them to appear in Linkyard.
</details>

<details>
<summary><b>Ardia</b></summary>

Enable Command Line in Ardia’s Settings → Plugins. Linkyard reads profile names from Ardia’s saved session and uses the command line to open links in the selected profile. After adding a profile, click Detect in Linkyard’s Profiles pane.

</details>

<details>
<summary><b>Arc and Chromium browsers</b></summary>

Arc uses AppleScript. Chrome, Brave, Vivaldi, Microsoft Edge, Chromium, Comet and Helium use Chromium’s `--profile-directory` flag. Linkyard also checks Chrome Beta, Dev and Canary, Brave Beta and Nightly, and Edge Beta, Dev and Canary.

Other browsers can appear automatically when they include a browser framework and store Chromium profile names in `Local State` under their app name or bundle ID, directly or inside `User Data`. These browsers must honor `--profile-directory` to route correctly. Test a new browser with a non-sensitive link before using it in rules. Browsers without a matching profile source remain available as plain destinations.
</details>

## 🔨 Build from source

You need Xcode 16 or later.

```sh
git clone https://github.com/jravolio/linkyard.git
cd linkyard
scripts/build-release.sh   # → dist/Linkyard-<version>.zip
```

Or open `Browserino.xcodeproj` and run the **Browserino** scheme. The Xcode project and target keep Browserino's names so the history and changes stay easy to compare with the original.

Releases are built by [GitHub Actions](.github/workflows/release.yml) when a `v*` tag is pushed.

## ❓ FAQ

<details>
<summary><b>Why does macOS say it can't verify Linkyard?</b></summary>

Apple only stops showing that warning for apps signed with a paid Developer ID. Linkyard is free and doesn't have one, so you approve it once in System Settings → Privacy & Security → **Open Anyway**. You can always [build it yourself](#-build-from-source) instead.
</details>

<details>
<summary><b>I used Browserino. Do I lose my setup?</b></summary>

No. The first time Linkyard starts, it copies your Browserino browsers, profiles, rules and shortcuts. Then make Linkyard the default browser, allow its permissions, and quit Browserino.
</details>

<details>
<summary><b>A rule for my Slack workspace doesn't match.</b></summary>

Window-title rules need Accessibility access. Linkyard keeps it across updates from 1.3.0 on, but macOS turns it off for a build of its own, such as one you build yourself or any version before 1.3.0. Open Settings → Permissions: if Accessibility isn't allowed, click Allow… and switch Linkyard on in System Settings.
</details>

<details>
<summary><b>Can Slack links open in the Slack app?</b></summary>

Yes, with a rewrite. A Slack web link like `https://app.slack.com/client/T123/C456` opens in a browser, but Slack's [deep links](https://docs.slack.dev/interactivity/deep-linking) open the app. In Settings → Rules, add a rewrite:

- Pattern: `^https://app\.slack\.com/client/(T\w+)/(C\w+).*`
- Replacement: `slack://channel?team=$1&id=$2`

Rewrites run before your rules, and a link rewritten to another scheme, like `slack://`, opens in the app for that scheme. The same works for any app with links of its own.
</details>

<details>
<summary><b>Can Linkyard open everything in one browser and show the picker only when I ask?</b></summary>

Yes. In Settings → Rules, add a rule with the pattern `.*` (it shows as "Any link") that opens your usual browser and profile, and drag it to the bottom so your other rules are checked first. Every link then opens there without the picker. Hold ⌘ while you click a link to get the picker for that one.
</details>

<details>
<summary><b>Why do some apps' sign-in windows open in Safari?</b></summary>

Some apps sign you in through a system sign-in window instead of a plain link. macOS shows that window in the default browser only if the browser can finish the sign-in itself and hand the result back to the app. Linkyard passes links on to other browsers, so it can't, and macOS uses Safari for those windows. Links you click still come to Linkyard.
</details>

## 🤝 Contributing

Issues and pull requests are welcome. [CONTRIBUTING.md](CONTRIBUTING.md) says what a bug report or a PR needs.

## 🤖 AI disclosure

Everything Linkyard adds on top of Browserino was written by AI. The new code, the logo and artwork, the screenshots' demo setup, the build scripts and this README were written by [Claude](https://www.anthropic.com/claude), Anthropic's model, through Claude Code, directed by a human who uses it every day and tested it on their own Mac.

Browserino itself, which Linkyard is built on, was written by Aleksandr Strizhnev and its contributors, not by AI.

## 📄 License

[GPL-3.0](LICENSE), the same as Browserino. Linkyard is a modified version of Browserino; the modifications are listed in [CHANGELOG.md](CHANGELOG.md).

## 🙏 Credits

- **[Aleksandr Strizhnev](https://github.com/AlexStrNik)**, who created [Browserino](https://github.com/AlexStrNik/Browserino). Thank you for building it and sharing it.
- Browserino contributors whose work is part of Linkyard: [@byt3m4st3r](https://github.com/byt3m4st3r) (browser search locations), [@mihado](https://github.com/mihado) (Esc to close), [@ventz](https://github.com/ventz) (app shortcuts and wildcard domains) and [@motilevy](https://github.com/motilevy) (Chrome profiles, [#48](https://github.com/AlexStrNik/Browserino/pull/48)).
- Zen support relies on [Open external links in a container](https://addons.mozilla.org/firefox/addon/open-url-in-container/).
- Updates use [Sparkle](https://sparkle-project.org) (MIT license).

<sub>Linkyard is an independent community project. It isn't affiliated with Browserino's author, The Browser Company (Arc, Dia), Google (Chrome), the Zen Browser project, imput (Helium) or Apple. Product names belong to their owners.</sub>
