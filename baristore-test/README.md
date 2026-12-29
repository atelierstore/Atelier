# BariStore test module

A module for testing how Atelier takes the pairing and the certificate BariStore sends it (#82). It only asks BariStore for `pairing` and `certificate`, and it isn't signed, so BariStore asks you to review it when you add it.

In a-Shell:

```sh
baristore module add https://raw.githubusercontent.com/atelierstore/Atelier/82-baristore-test-module/baristore-test/Atelier-test.bsm
```

`Atelier-test.bsm` is `atelier-test.json` packed with BariStore's `docs/modules/pack.py`. This branch is temporary: it goes once Atelier's own module exists.
