## New

- Direct installs work with any loopback VPN, not only LocalDevVPN, which left the App Store on 10 Dec. Without LocalDevVPN, Settings › Installs › Setup offers Clash Mi, a free App Store app: Get Clash Mi, then Add Profile adds Atelier's profile to it. Atelier checks that the VPN hands its connections back, and says when one doesn't. Where Atelier named LocalDevVPN, it says your loopback VPN when it's another (#79).

## Fixes

- A source added from a link to a file in a GitHub release, as Tether's "Add to AltStore" and "Add to SideStore" buttons link theirs (github.com/…/releases/latest/download/source.json), is now added as that AltStore source, rather than as the GitHub repo it's kept in. A source added this way before stays the repo: remove it and add it again (#80).

## Behind the scenes

- Atelier's website has the loopback profile for Clash Mi that the setup adds, at atelierstore.app/loopback.yaml (#78).
