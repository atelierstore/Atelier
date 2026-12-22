import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

import { buildIPA, formatDate, installLine, newestRelease, shortHash } from "../public/release.js";

const SHA256 = "0fa41806dc1998446826a9229eb73309f8cc360b4976728b6e8520ed5a09ae5b";

/** Atelier's source as scripts/update_source.py writes it, newest version
 *  first, with `fields` in place of the newest version's. */
function source(fields = {}) {
  return {
    name: "Atelier",
    apps: [
      { bundleIdentifier: "com.example.other", versions: [{ version: "9.0", downloadURL: "https://example.com/Other.ipa" }] },
      {
        bundleIdentifier: "com.atelier.app",
        versions: [
          {
            version: "0.4.0",
            marketingVersion: "0.4.0-alpha",
            buildVersion: "438",
            date: "2026-11-01T22:22:56Z",
            downloadURL: "https://github.com/atelierstore/Atelier/releases/download/v0.4.0-alpha/Atelier-0.4.0-alpha.ipa",
            size: 8218086,
            sha256: SHA256,
            minOSVersion: "17.0",
            ...fields,
          },
          { version: "0.3.0", marketingVersion: "0.3.0-alpha", downloadURL: "https://example.com/Atelier-0.3.0-alpha.ipa" },
        ],
      },
    ],
  };
}

test("reads Atelier's newest version, not another app's", () => {
  assert.deepEqual(newestRelease(source()), {
    version: "0.4.0-alpha",
    downloadURL: "https://github.com/atelierstore/Atelier/releases/download/v0.4.0-alpha/Atelier-0.4.0-alpha.ipa",
    size: 8218086,
    date: new Date("2026-11-01T22:22:56Z"),
    sha256: SHA256,
  });
});

test("names the version as the source shows it, else by its version", () => {
  assert.equal(newestRelease(source({ marketingVersion: undefined })).version, "0.4.0");
  assert.equal(newestRelease(source({ marketingVersion: "  " })).version, "0.4.0");
  assert.equal(newestRelease(source({ marketingVersion: " 0.4.0-alpha " })).version, "0.4.0-alpha");
});

test("leaves out a size, date or hash the source doesn't give as it should", () => {
  const release = newestRelease(source({ size: "8 MB", date: "yesterday", sha256: "0fa41806" }));
  assert.equal(release.size, null);
  assert.equal(release.date, null);
  assert.equal(release.sha256, null);
  assert.equal(newestRelease(source({ size: 0, date: undefined, sha256: undefined })).size, null);
  assert.equal(newestRelease(source({ sha256: SHA256.toUpperCase() })).sha256, SHA256);
});

test("only offers a download over HTTPS", () => {
  assert.equal(newestRelease(source({ downloadURL: "http://example.com/Atelier.ipa" })), null);
  assert.equal(newestRelease(source({ downloadURL: "Atelier.ipa" })), null);
  assert.equal(newestRelease(source({ downloadURL: undefined })), null);
});

test("finds nothing in a source without Atelier or its versions", () => {
  assert.equal(newestRelease(null), null);
  assert.equal(newestRelease({}), null);
  assert.equal(newestRelease({ apps: "none" }), null);
  assert.equal(newestRelease({ apps: [null, { bundleIdentifier: "com.atelier.app" }] }), null);
  assert.equal(newestRelease({ apps: [{ bundleIdentifier: "com.atelier.app", versions: [] }] }), null);
  assert.equal(newestRelease({ apps: [{ bundleIdentifier: "com.atelier.app", versions: [{ downloadURL: "https://example.com/Atelier.ipa" }] }] }), null);
});

test("shows the date as day, month and year", () => {
  // Midday, so it's the same day in any time zone the tests run in.
  assert.equal(formatDate(new Date("2026-11-01T12:00:00Z")), "1 Nov 2026");
});

test("shortens a SHA-256 to its first and last 8 digits", () => {
  assert.equal(shortHash(SHA256), "0fa41806…5a09ae5b");
});

test("gives the one line that downloads the installer and installs the newest release in rootshell, with its SHA-256", () => {
  const before = "true && curl -fsSLO https://github.com/atelierstore/atelier-install/releases/latest/download/atelier-install.wasm && ifconfig en0 > ifconfig.txt && ";
  assert.equal(
    installLine(newestRelease(source())),
    `${before}./atelier-install.wasm --ipa https://github.com/atelierstore/Atelier/releases/download/v0.4.0-alpha/Atelier-0.4.0-alpha.ipa --sha256 ${SHA256}`,
  );
  assert.equal(
    installLine(newestRelease(source({ sha256: undefined }))),
    `${before}./atelier-install.wasm --ipa https://github.com/atelierstore/Atelier/releases/download/v0.4.0-alpha/Atelier-0.4.0-alpha.ipa`,
  );
});

test("the line starts with a command of rootshell's own shell, and ends with the installer's", () => {
  for (const fields of [{}, { sha256: undefined }]) {
    const commands = installLine(newestRelease(source(fields))).split(" && ");
    // Any other first word, and rootshell hands the line to ios_system,
    // which can't run the installer: "wasm: command not found".
    assert.equal(commands[0], "true");
    // The page says to add --port and its number at the end of the line:
    // that only reaches the installer when its command is the last.
    assert.match(commands.at(-1), /^\.\/atelier-install\.wasm --ipa /);
  }
});

test("the Apple ID page has what its script fills in, and LocalDevVPN's link to rootshell", () => {
  const html = readFileSync(new URL("../public/apple-id.html", import.meta.url), "utf8");
  const script = readFileSync(new URL("../public/apple-id.js", import.meta.url), "utf8");
  const marks = [...script.matchAll(/\[(data-[a-z-]+)\]/g)].map((match) => match[1]);
  assert.ok(marks.includes("data-install-line") && marks.includes("data-open-rootshell"));
  for (const mark of marks) assert.match(html, new RegExp(` ${mark}[ =>]`), mark);
  // It connects LocalDevVPN, then opens the app whose links start with
  // rootshell://.
  assert.match(html, /<a [^>]*href="localdevvpn:\/\/enable\?scheme=rootshell"[^>]* data-open-rootshell>/);
});

test("the Apple ID page's Install Atelier button adds the Shortcut, then runs it, with today's line folded under it", () => {
  const html = readFileSync(new URL("../public/apple-id.html", import.meta.url), "utf8");
  const script = readFileSync(new URL("../public/apple-id.js", import.meta.url), "utf8");
  // The first tap follows the button's own link, the Shortcut's iCloud link.
  assert.match(html, /<a class="btn btn-primary" href="https:\/\/www\.icloud\.com\/shortcuts\/[^"]+" data-shortcut-button>Install Atelier<\/a>/);
  // Later taps run it by its name, which the installer's page uses too.
  assert.match(script, /const SHORTCUT = "Install Atelier";/);
  assert.match(script, /shortcuts:\/\/x-callback-url\/run-shortcut\?name=\$\{encodeURIComponent\(name\)\}&x-error=/);
  // Without the Shortcut keeps the line, its buttons and the two If boxes.
  const fold = html.slice(html.indexOf('<details class="fallback">'), html.indexOf("</details>"));
  assert.match(fold, /<summary>Without the Shortcut<\/summary>/);
  for (const part of ["data-install-line", "data-open-rootshell", "<strong>If it stops</strong>"]) {
    assert.ok(fold.includes(part), part);
  }
  assert.ok(html.indexOf("data-shortcut-button") < html.indexOf('<details class="fallback">'));
  // Only rootshell's terminal needs Location Diary Mode: the Shortcut's web
  // view keeps rootshell in front.
  assert.ok(fold.includes("set Location Diary Mode to Auto During Active Sessions"));
  assert.equal(html.split("Location Diary Mode").length, 2);
});

test("gives no line for an IPA address a shell could read as something else", () => {
  for (const downloadURL of [
    "https://example.com/Atelier.ipa?token=a&b=c",
    "https://example.com/Atelier.ipa;reboot",
    "https://example.com/$(id).ipa",
    "https://example.com/Atelier.ipa#x",
    "https://example.com/it's.ipa",
  ]) {
    const release = newestRelease(source({ downloadURL }));
    assert.equal(installLine(release), null, downloadURL);
  }
  // URL() encodes a space, which the line then carries as %20.
  assert.match(installLine(newestRelease(source({ downloadURL: "https://example.com/A b.ipa" }))), /A%20b\.ipa/);
});

test("takes the address of one of CI's unsigned builds, on atelierstore.app or the page's own site (#75)", () => {
  const token = "0123456789abcdef0123456789abcdef";
  const build = `https://atelierstore.app/builds/${token}/Atelier-unsigned.ipa`;
  assert.equal(buildIPA(build, "https://atelierstore.app"), build);
  assert.equal(buildIPA(build, "https://preview.example"), build);
  const own = `https://preview.example/builds/${token}/Atelier-unsigned.ipa`;
  assert.equal(buildIPA(own, "https://preview.example"), own);
  for (const value of [
    null,
    "",
    "not a url",
    own.replace("preview", "other"),
    build.replace("Atelier-unsigned", "Atelier"),
    build.replace("https:", "http:"),
    build.replace(token, "nothex"),
    `${build}?x=1`,
    `${build}#x`,
    build.replace("/builds/", "/builds/../builds/"),
    "https://github.com/atelierstore/Atelier/releases/download/v1/Atelier.ipa",
  ]) {
    assert.equal(buildIPA(value, "https://preview.example"), null, String(value));
  }
});
