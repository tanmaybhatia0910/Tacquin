# Contributing

## Build and test

You need macOS 26 or later and Apple's Command Line Tools.

From the repository folder:

```sh
(cd app && swift build -c release && .build/release/selftest)
app/.build/release/tacquin-config --selftest   # headless, uses its own temporary folder
scripts/check-imports.sh
```

To check a menu file without running Tacquin, from the same folder: `app/.build/release/tacquin check menu <path>`.

## Comments in the code

Many comments cite numbered notes such as "docs/11 §15", "12 §4" or "design notes". Those are the project's internal design documents and are not published; the comment beside each one says what matters.

## Rules

- Existing selftests are never edited to make a change pass. If one fails, the change is wrong.
- No mode that swallows clicks, freezes the pointer, or activates or quits apps runs in CI. That includes `./go`, `./go app`, `./go dry` and `tacquin run` (`--dry` stops the actions, not the click swallowing).
- A new action or a new dynamic source should start as an issue that describes it, then code.
- Sign off your commits (`git commit -s`) to certify the [Developer Certificate of Origin](https://developercertificate.org/).
