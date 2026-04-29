# IPMenuBarLocation

Menu bar macOS app that displays:

- Public IP address
- Estimated IP-based location
- ISP / network organization

The app runs as an accessory app (`LSUIElement`) and refreshes every 60 seconds, plus on network path changes.

## Behavior

- Menu bar title format: `<IP> · <Location> · <ISP>`
- Location display format: `City, Region, Country`
- Status states: startup, updating, ready, and error
- Manual actions in menu: refresh, copy IP, open Network settings, quit

## Data Sources

- Public IP: `api.ipify.org`, with fallback providers
- Geolocation + ISP: `ipapi.co` (`city`, `region`, `country`/`country_name`, `org`/`asn`)

## Technical Notes

- Language: Swift 6
- Package type: Swift Package Manager executable target
- Platform: macOS 13+
- Main components:
  - `IPService`: fetches public IP
  - `GeoService`: resolves location and ISP
  - `AppState`: refresh cadence/state handling
  - `MenuBarController`: status item and menu UI

## Packaging

Bundle generation is handled by `scripts/package-app.sh`.

Supported environment variables:

| Variable | Default | Purpose |
| --- | --- | --- |
| `VERSION` | `1.0.0` | `CFBundleShortVersionString` |
| `BUILD_NUMBER` | `1` | `CFBundleVersion` |
| `BUNDLE_ID` | `com.moises.ipmenubarlocation` | `CFBundleIdentifier` |
| `SIGN_IDENTITY` | `-` | Code signing identity (`-` for ad-hoc) |

Packaging output:

- `dist/IPMenuBarLocation.app`
- `dist/IPMenuBarLocation-<VERSION>-macOS.zip`
