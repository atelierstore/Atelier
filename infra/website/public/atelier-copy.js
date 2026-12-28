// A copy of Atelier from the certificate page (#75), installed next to an
// Atelier iOS won't install over, as when its certificate ended and the
// renewed one is for another App ID. The copy re-signs that Atelier from
// its Library through Direct installs, keeping its data.
//
// Its bundle ID is made up for it, as Apple ID signing adds a team ID: the
// page can't tell what's on the iPhone, so a fixed one could land on a copy
// installed before, which iOS may refuse to install over too. Its Info.plist
// says it's a copy, as Atelier's Custom Install… says it of a copy with an
// App ID of the user's choosing (CopyMarker in SelfUpdate.swift, #113).
// Nothing here touches a page, so the Worker (src/ota.js) and the tests
// read it too.

import { ATELIER_BUNDLE_ID } from "./release.js";

/** The name the copy has on the Home Screen unless another is typed. */
export const COPY_NAME = "Atelier Copy";
/** The longest name the page takes. The Home Screen shows about 12
 *  letters of it. */
export const MAX_NAME = 40;

const PREFIX = `${ATELIER_BUNDLE_ID}.copy.`;
const LETTERS = "abcdefghijklmnopqrstuvwxyz0123456789";
const COPY_ID = /^com\.atelier\.app\.copy\.[a-z0-9]{8}$/;

/** "com.atelier.app.copy.k7x2m9qp": 8 letters and digits at random, one
 *  of 36⁸, which a bundle ID's part can hold. `random` fills a Uint8Array,
 *  for the tests. */
export function newCopyBundleID(random = (bytes) => crypto.getRandomValues(bytes)) {
  let letters = "";
  while (letters.length < 8) {
    for (const byte of random(new Uint8Array(16))) {
      // 252 is 7 × 36: the rest would favour the first letters.
      if (byte < 252 && letters.length < 8) letters += LETTERS[byte % 36];
    }
  }
  return PREFIX + letters;
}

/** Whether `id` is one `newCopyBundleID` makes. */
export const isCopyBundleID = (id) => typeof id === "string" && COPY_ID.test(id);

/** The name typed, with runs of spaces as one, else `COPY_NAME`. */
export function copyName(typed) {
  const name = String(typed ?? "")
    .replace(/\s+/g, " ")
    .replace(/[\u0000-\u001F\u007F]/g, "")
    .trim()
    .slice(0, MAX_NAME)
    .trim();
  return name || COPY_NAME;
}

/** Which copy it is to Atelier, whatever its bundle ID: Custom Install…
 *  numbers copies from 2 (InstallTarget). Only the copy's own Library
 *  goes by it. */
const NUMBERED_ID = `${ATELIER_BUNDLE_ID}.atelier2`;

/** The Info.plist key Atelier reads it from, and its value: CopyMarker's
 *  JSON, its settings with the bundle ID it's installed as, the rest as
 *  CopySettings has them by default. */
export const COPY_MARKER_KEY = "AtelierCopy";

export function copyMarker(bundleID) {
  return JSON.stringify({
    numberedID: NUMBERED_ID,
    settings: { bundleID, hasPicture: false, removesURLSchemes: false, sharesAppGroups: true },
  });
}

/** `id` moved from under `from` to under `to`: `from` itself or one of its
 *  children (`from.Share`), else null (BundleIDRewriter.renamed). */
export function renamedID(id, from, to) {
  if (typeof id !== "string") return null;
  if (id === from) return to;
  return id.startsWith(`${from}.`) ? to + id.slice(from.length) : null;
}

/** Renames a bundle's Info.plist, `info`, from `from` to `to`, as
 *  Atelier's BundleIDRewriter does: its own bundle ID, and the Watch
 *  app's and WatchKit extension's names for each other. Changes `info`,
 *  and says whether it changed anything. */
export function renameInfo(info, from, to) {
  let changed = false;
  for (const key of ["CFBundleIdentifier", "WKCompanionAppBundleIdentifier"]) {
    const moved = renamedID(info[key], from, to);
    if (moved) {
      info[key] = moved;
      changed = true;
    }
  }
  const attributes = info.NSExtension?.NSExtensionAttributes;
  const moved = renamedID(attributes?.WKAppBundleIdentifier, from, to);
  if (moved) {
    attributes.WKAppBundleIdentifier = moved;
    changed = true;
  }
  return changed;
}

/** The URL type LocalDevVPN switches back to an Atelier through, and its
 *  scheme for `bundleID` (SwitchBackScheme): each Atelier has its own. */
const SWITCH_BACK = "com.atelier.app.switch-back";

/** Gives the app's Info.plist, `info`, the switch-back scheme of
 *  `bundleID`, when it has that URL type. Changes `info`. */
export function setSwitchBack(info, bundleID) {
  const type = Array.isArray(info.CFBundleURLTypes)
    ? info.CFBundleURLTypes.find((one) => one?.CFBundleURLName === SWITCH_BACK)
    : null;
  if (type) type.CFBundleURLSchemes = [`atelier-${bundleID.toLowerCase()}`];
}
