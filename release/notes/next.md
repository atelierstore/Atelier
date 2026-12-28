## New

- Install a copy of Atelier from the certificate page, and re-sign Atelier from it. When Atelier's certificate has run out and the renewed one is for another App ID, iOS won't install the renewed Atelier over it and says nothing. Install as a Copy installs Atelier Copy next to it, under a bundle ID made up for it and a name you can change. Once Direct installs are set up, the copy's Library shows your Atelier under Re-sign; Re-sign deletes it and installs it again with the copy's certificate, keeping its sources, Library and settings. Without the copy, the page now says what to do when nothing changes on the Home Screen (#75, #76).

## Fixes

- A source added from a link to a file in a GitHub release, as Tether's "Add to AltStore" and "Add to SideStore" buttons link theirs (github.com/…/releases/latest/download/source.json), is now added as that AltStore source, rather than as the GitHub repo it's kept in. A source added this way before stays the repo: remove it and add it again (#80).

## Behind the scenes

- Atelier's website has the loopback profile for Clash Mi that the setup adds, at atelierstore.app/loopback.yaml (#78).
- The website keeps the certificate page's signed copies of Atelier for iOS to install, as it does Atelier itself (#76).
- A build whose signing fails, as it does once the certificate in CI's secrets has expired, still shares its unsigned IPA, and the certificate page signs one of those builds when its link names it (`?ipa=`), for trying a pull request's Atelier (#76).
