## New

## Fixes

- Signing in with a free Apple ID works again. Since 25 Dec 2026, Apple has turned down every password sign-in that doesn't say which app it comes from, saying the account information was entered incorrectly, and since 22 Dec it has refused most new sign-in machines ("possible environment mismatch"). Atelier now signs in as Xcode, as isideload 1.0.2 and iloader 2.4.8 do, and when Apple refuses a sign-in machine, Atelier makes a new one, up to three times on each server, rather than failing with the same one again (#PR).

## Behind the scenes
