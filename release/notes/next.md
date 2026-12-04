## New

- Replace a certificate with its renewed files. Once a certificate expires within 14 days, has expired or was revoked, its page has Replace with Renewed Certificate…, and Replace… is always in its menus. The renewed .p12 and profile take its place under the same name, still in use, and the apps signed with the old files, Atelier included, wait in the Library's Re-sign with "Old certificate" until they're signed with the renewed one, which keeps their data. Importing renewed files the usual way asks whether they replace the certificate they renew. Picking files Atelier already has now says which certificate has them and when they expire (#61, #62).

## Fixes

- Atelier's own entry in the Library keeps the certificate it was signed with once that's deleted, so it still says when it stops opening and shows in Re-sign, as other apps do (#62).

## Behind the scenes
