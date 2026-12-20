# Local data and privacy

ClipCopy has no account, analytics, telemetry or background network requests. History is stored as encrypted SQLite records in `~/Library/Application Support/ClipCopy/history.sqlite`; the local nonsynchronizing macOS Keychain contains the encryption key. The archive is excluded from normal backups. Key loss can therefore make history unrecoverable. Updating an ad-hoc signed build can require another Keychain approval.

The default count limit is 1,000 regular clips plus all favorites. The oldest regular clips are removed first. Clearing history also removes favorites. The shortcut uses macOS hotkey registration without monitoring other keystrokes. There is no time-based expiry. Reducing a limit and clearing/deleting history are explicit local actions. Sensitive markers and known password managers are filtered, but arbitrary sensitive text cannot be reliably detected. Pause recording or exclude apps when needed. No Accessibility or Screen Recording permission is used for recording or pasting. Pasting is always performed by the user.

This website is static and loads no tracking scripts or external fonts. The primary website is hosted on Cloudflare Pages; release downloads are provided by GitHub. These providers handle their own server/access logs. Clicking an external link opens that provider.
