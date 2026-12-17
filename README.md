# ThemeSync (macOS)

A tiny menu bar app that runs shell scripts when macOS switches between Light and Dark mode.

## Features

- Automatically detects macOS appearance changes
- Supports separate scripts for Light and Dark modes
- Optional command-line arguments for each script
- Sets `THEME_MODE=dark` or `THEME_MODE=light` environment variable for scripts
- Remembers the last theme state — scripts only run on actual changes, not on every app launch
- Recovers unfinished theme changes on the next launch
- Menu bar icon reflects the current mode (☀️ / 🌙)
- "Run Dark Script" / "Run Light Script" menu items for quick testing
- Test buttons in Settings with inline progress, success, and error feedback
- Last-run status in the menu, with details and script output available on click
- Opens Settings on first launch when no scripts are configured
- Optional Launch at Login
- 30-second execution timeout for safety
- Script validation (checks if file exists and is executable)

## Install

Download the latest `ThemeSync.app.zip` from [GitHub Releases](https://github.com/likewinter/theme-sync/releases), unzip, and drag `ThemeSync.app` to `/Applications`.

> The app is ad-hoc signed (no Apple Developer ID). On first launch, right-click → **Open** to bypass Gatekeeper.

## Build from source

```bash
make app
```

This creates `build/ThemeSync.app`. The bundle is stamped with the latest git tag's version (`0.0.0` if no tags exist); override with `make app VERSION=x.y.z`.

## Usage

1. Launch the app (double-click the `.app`). Settings opens automatically on the first launch if no scripts are configured.
2. Click the menu bar item (a sun or moon icon, optionally with “TS”).
3. Click **Settings…** to configure your scripts:
   - In **Dark Mode** and **Light Mode**, enter an executable path and optional arguments. Leave a path empty to skip that mode.
   - Enable **Launch at Login** to start ThemeSync when you log in.
   - Enable **Show TS beside the menu bar icon** to display the initials.
4. Use the **Choose…** buttons to browse for script files.
5. Click **Test** in either section to run it without toggling system appearance. The result appears below its arguments. Click **View Details** for output and timing. You can also use **Run Dark Script** / **Run Light Script** from the menu.
6. Click the menu's **Last run** entry to inspect the result, time, script path, arguments, and output. By default, ThemeSync saves the latest report, including arguments and output, in local preferences. If scripts print sensitive data, turn off **Keep last run and output between launches**. This removes the stored report immediately. **Clear History** also clears completed results in memory. Configured paths and arguments remain saved.

## Releasing

```bash
make release VERSION=1.1.0
```

An explicit `VERSION` is required. This tags `v1.1.0` and pushes the tag, which triggers a GitHub Actions workflow that builds the app and publishes a release.

## Notes

- Scripts are executed directly, so use full paths to executables
- Scripts receive `THEME_MODE=dark` or `THEME_MODE=light` as an environment variable
- Arguments support whitespace splitting, quoted values, and backslash escaping; shell expansion and command chaining are not evaluated
- Script output includes stdout and stderr; details retain the last 64 KiB and indicate when earlier output was omitted
- Automatic changes and tests capture the exact path and arguments when queued. Trailing spaces in a path count as part of the filename. For tests, editing those fields hides a result for the old configuration
- Scripts must be executable (`chmod +x your_script.sh`)
- If the app quits with an automatic theme change queued or running, it runs the current mode's script again on the next launch
- Script execution times out after 30 seconds for safety; the timeout terminates the script and any processes it started
- The app validates script paths and logs errors if scripts are missing or not executable
- The app is a menu bar accessory and will not show in the Dock
- Minimum supported macOS version is 13.0 (Apple Silicon)

## Troubleshooting

- Check **Last run** in the menu for the latest result and script output
- Check Console.app for log messages from "com.likewinter.theme-sync" if scripts aren't running
- Ensure your scripts have execute permissions: `chmod +x /path/to/your/script`
- Test your scripts manually first to ensure they work correctly

## Tests

```bash
make test
make ui-test  # Opens a temporary Settings window in a graphical macOS session
```

GitHub Actions runs the tests and builds the app on pushes to `main` and pull requests. Release builds also run the tests before packaging the app.
