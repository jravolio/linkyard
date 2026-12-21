# Contributing to Linkyard

Linkyard has one maintainer, and reviewing a PR often takes longer than writing it. A small PR that fixes one thing gets merged fastest.

## Reporting a bug or asking for a feature

Use the [issue forms](https://github.com/jravolio/linkyard/issues/new/choose). A bug report asks for your Linkyard and macOS versions and the browsers involved, because most bugs depend on them. Update first (menu bar › **Check for Updates…**): the fix may already be out.

Report a security problem [privately](https://github.com/jravolio/linkyard/security/advisories/new), not in a public issue.

## Before you write code

- **A bug fix** can go straight to a PR when the bug is small and obvious. For a bigger one, open an issue first so we agree on the cause.
- **A new feature** needs a feature request where we agreed on the approach. Tick "I'd like to build this myself" on the form and wait for a go-ahead, so you don't build something that won't fit.

## Pull requests

- **One change per PR.** Everything the change needs goes in: code, tests and docs. A cleanup, a refactor or a second fix goes in its own PR.
- **No stacked PRs.** Wait for the PR yours depends on to be merged, then branch from `main`.
- **At most two open PRs at a time.** Drafts don't count.
- **Follow [AGENTS.md](AGENTS.md).** It has the build and test commands, branch and commit names, and the rules every change is checked against, such as keeping the link path fast and adding new files to the Xcode project. It's written for coding agents and works the same for people.
- **Add a changelog line.** A user-facing change goes under `## Unreleased` in [CHANGELOG.md](CHANGELOG.md).
- **Show that it works.** The PR template asks what you checked, on which macOS version, and what you saw. UI changes need before and after screenshots, and browser changes name the browser and version you tested with.

## AI

Linkyard's own additions are written with AI (see the [AI disclosure](README.md#-ai-disclosure)), so AI-written PRs are welcome on the same terms as any other. End the PR description with the model and harness that did the work. You answer for the change: read it, run it, and reply to review yourself.

## License

Linkyard is GPL-3.0, like Browserino. By opening a PR, you agree that your change is licensed under the same terms.
