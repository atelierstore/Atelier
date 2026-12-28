# Sign-in check

Apple changes its sign-in without notice: on 20 Nov 2026 it began refusing client info that names the system "macOS", on 22 Dec most new anisette machines, and on 25 Dec every password sign-in that doesn't name its app. Each time, Atelier and every other sideloader found out from users who couldn't sign in. This check finds out first (#66).

`.github/workflows/sign-in-check.yml` runs it every 6 hours. For each anisette server a new sign-in tries, the first `tries` of the Worker's list (`api.atelierstore.app/anisette`), it sends Apple's first password step (SRP init, `gsa.apple.com/grandslam/GsService2`) through Atelier's own sign-in code, with a made-up address and the client info Atelier would send: the list's, or the server's own where the list sets `ownClientInfo`. Apple answers that step before it looks at the account, so no Apple ID is needed.

## What it runs

- `sign_in.rs` calls `atelier_appleid_sign_in`, the bridge's sign-in that the app calls (`Packages/IDeviceBridge/src/appleid.rs`), with isideload 0.5.2 as `build-rust.sh` patches it. So Apple gets the same headers, client data and anisette machine as from Atelier, and the same time limits apply. `build.sh` builds it as one of idevice-ffi's examples, with the app's features.
- `check.py run` reads the list as Atelier does (`AnisetteList`), falling back to the built-in copy when the Worker can't be read, and runs one try after another, each with a new made-up address and password, and a new machine for each server.
- `check.py report` opens or comments on the issue.

Each route is checked as a new sign-in through it goes (`AnisetteRoute`): when Apple refuses the machine (-29004, or -22410), it's deleted and made again, up to 3 times (`newMachines`), and Apple's "Try again" (-22421) gets one more try.

## Results

| Result | Meaning |
|---|---|
| accepted | Apple answered about the made-up account, so a sign-in through this route gets to the password. Usually "-20970, then -80002 to no address" (below). |
| refused | Apple turned the route away: an HTTP error such as 503, an answer that isn't Apple's (a web page), or -20970 to no address as well. |
| machine refused | Apple refused all 4 new machines, with -29004 ("possible environment mismatch") or -22410. |
| server failed | The anisette server didn't give anisette data or its client info. A sign-in goes on to the next server. |
| no answer | Apple didn't answer within the minute the app waits. |
| apple *code* | Another code of Apple's, with its words. Worth reading. |
| crashed | Atelier's sign-in code panicked on what it got, which the app would do too. |

**Why the second try.** Since 25 Dec 2026 Apple answers -20970, "Your account information was entered incorrectly", both to an address it knows no account by and to a request it turns away without looking at the address, such as one that names no app. So after a -20970 the check asks again through the same machine with no address: Apple answers a request it takes with -80002, and one it turns away with -20970 again (found by Sidelight, `docs/apple-changes.md`).

The address is `atelier-check-<random>@gmail.com`, new for each try. Apple locks an address tried about a dozen times an hour (-20209), even one nobody owns, and answers `@example.com` addresses with -1, which says nothing about the route.

## The issue

A scheduled run, or a run by hand on main with the inputs left as they are, opens an issue labelled `sign-in check`, or comments on the open one, with the table, when:

- no route got through: a new sign-in most likely fails, whatever the reason, or
- Apple turned away a route that got through before (anything but accepted and server failed).

It says so once for each change, not at every run, and comments again when every route that got through before gets through again. It doesn't close the issue. A server failing by itself is left to the next server, as a sign-in does. Which routes got through before is kept in the workflow's cache (`sign-in-state`); when that's gone, the next run starts afresh.

The issue and the run's summary only hold the servers, the client info sent, Apple's codes and words, and the time: nothing about any account, and no anisette data.

## Trying something by hand

Actions › Sign-in check › Run workflow, with:

- **client info** and **user agent**, to try a client info through every route before it goes in the Worker's list (`infra/manifest-worker/src/anisette.js`);
- **servers**: `all` for the whole list, or `https://` addresses separated by commas, such as a server that isn't on it.

Those runs only show their table. To run it elsewhere, with cargo and Python 3:

```sh
tool=$(./infra/sign-in-check/build.sh)
python3 infra/sign-in-check/check.py run --tool "$tool" --results /tmp/results.json --servers all
```

isideload makes the anisette machine over the server's WebSocket, which doesn't go through an HTTP proxy, so it needs a direct connection.

## When it reports a problem

- **refused with HTTP 503 or 403 on every route**: most likely the client info, as on 20 Nov 2026. Try other client info by hand (other sideloaders' current ones), then change the Worker's list, which needs no app update.
- **refused with -20970 to no address too**: Apple wants something new in the request, as on 25 Dec 2026, when it began to want the app's name. That needs a change to isideload's headers (`Packages/IDeviceBridge/patches/`), so an app update.
- **machine refused**: Apple refuses new machines more than before. Atelier then makes more of them, or sends something with them that Apple takes, as with the serial number in December 2026.
- **apple *code***: read Apple's words, then other sideloaders' issues and notes.

## Limits

- It only checks Apple's first password step for a new machine. The code step, the app token, the developer services and a kept sign-in's token all need a real Apple ID, so they aren't checked.
- A route that gets through here can still fail later in a real sign-in, as Apple sometimes refused SMS codes to one client info but not another (October and November 2026).
- It checks the list as the Worker serves it, not the copy built into Atelier, nor a list in a pull request that isn't deployed yet: try those by hand with their client info.
