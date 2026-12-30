## New

- Direct installs work with any loopback VPN, not only LocalDevVPN, which left the App Store on 10 Dec. Without LocalDevVPN, Settings › Installs › Setup offers Clash Mi, a free App Store app: Get Clash Mi, then Add Profile adds Atelier's profile to it. Atelier checks that the VPN hands its connections back, and says when one doesn't. Where Atelier named LocalDevVPN, it says your loopback VPN when it's another (#79).
- Install a copy of Atelier from the certificate page, and re-sign Atelier from it. When Atelier's certificate has run out and the renewed one is for another App ID, iOS won't install the renewed Atelier over it and says nothing. Install as a Copy installs Atelier Copy next to it, under a bundle ID made up for it and a name you can change. Once Direct installs are set up, the copy's Library shows your Atelier under Re-sign; Re-sign deletes it and installs it again with the copy's certificate, keeping its sources, Library and settings. Without the copy, the page now says what to do when nothing changes on the Home Screen (#75, #76).

- Dev builds, for an app's team: a source can name a second source file, kept in a private GitHub repo, whose builds only people who can read that repo get (`atelierDevSource`). Once your GitHub account can read it, touch and hold the source in Browse and turn on Include Dev Builds: its builds come first in the app's Version History, as betas, while they're newer than every release, and the source's name has a hammer next to it. Atelier's own team gets each build of main that changes the app this way, named Dev, from atelierstore/atelier-dev. A version named with a word, as Dev is, is headed without "Version", and Version History offers a newer version than the one installed as an Update (#84).

## Fixes

- Version History no longer says Installed on another build of the version you have, such as a Dev build, and offers a newer one as an Update (#90).
- Signing in with a free Apple ID works again. Since 25 Dec 2026, Apple has turned down every password sign-in that doesn't say which app it comes from, saying the account information was entered incorrectly, and since 22 Dec it has refused most new sign-in machines ("possible environment mismatch"). Atelier now signs in as Xcode, as isideload 1.0.2 and iloader 2.4.8 do, and when Apple refuses a sign-in machine, Atelier makes a new one, up to three times on each server, rather than failing with the same one again (#77).
- A source added from a link to a file in a GitHub release, as Tether's "Add to AltStore" and "Add to SideStore" buttons link theirs (github.com/…/releases/latest/download/source.json), is now added as that AltStore source, rather than as the GitHub repo it's kept in. A source added this way before stays the repo: remove it and add it again (#80).
- Atelier deletes the backup index a November test build kept in its data, Application Support/Backup Index, which took up to 0.6 GB on the iPhone and which nothing reads (#87).

## Behind the scenes

- Atelier's Dev builds are named after the release they follow, as 0.8.1-alpha-current, and its Dev file names Atelier's source as the one it has Dev builds for (`atelierDevFor`), as Dev sources do (#89).
- Atelier's website has the loopback profile for Clash Mi that the setup adds, at atelierstore.app/loopback.yaml (#78).
- The website keeps the certificate page's signed copies of Atelier for iOS to install, as it does Atelier itself (#76).
- A build whose signing fails, as it does once the certificate in CI's secrets has expired, still shares its unsigned IPA, and the certificate page signs one of those builds when its link names it (`?ipa=`), for trying a pull request's Atelier (#76).
