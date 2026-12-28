#!/usr/bin/env python3
"""Checks Apple's sign-in through the anisette servers Atelier signs in
through (#66), so that a change of Apple's shows here before users meet it.

Apple's first password step (SRP init, gsa.apple.com/grandslam/GsService2)
answers before it looks at the account, so it can be checked with a made-up
address. For each server, `run` sends it through Atelier's own sign-in call
(sign_in.rs, built by build.sh) with the client info Atelier would send: the
Worker's list's, or the server's own where the list sets `ownClientInfo`.
Apple's answer gives each route a result:

- accepted: Apple answered about the made-up account. Since 25 Dec 2026
  Apple also answers -20970, "Your account information was entered
  incorrectly", to a request it turns away without looking at the address,
  so a -20970 is asked again with no address: -80002 means Apple took the
  request, and -20970 again that it turned it away.
- refused: Apple turned the route away, with an HTTP error, a web page, or
  -20970 to no address as well.
- machine refused: Apple refused every new anisette machine, with -29004 or
  -22410. A refused machine is deleted and made again, as Atelier does,
  NEW_MACHINES times (AnisetteRoute.newMachines).
- server failed: the anisette server gave no anisette data or client info.
- no answer: Apple didn't answer in time.
- apple <code>: another code of Apple's.
- crashed: Atelier's sign-in code panicked on what it got.

`report` then opens an issue, or comments on the open one, when no server
got through, or when Apple turned away one that got through before, and
says when every route gets through again. What got through before is kept
in a state file between runs (the workflow keeps it in its cache).

Nothing private goes into the results: each try has a new made-up address
and password, as Apple locks an address tried about a dozen times an hour
(-20209), and the anisette data stays in the tool's storage folder. The
token for `report` comes from the GITHUB_TOKEN environment variable, never
the command line.

Usage:
  python3 infra/sign-in-check/check.py run --tool PATH --results results.json \\
      [--servers sign-in|all|URL[,URL...]] [--client-info TEXT --user-agent TEXT] \\
      [--summary FILE] [--fail-when-none-through]
  python3 infra/sign-in-check/check.py report --results results.json --repo OWNER/NAME \\
      --run-url URL [--state last-state.json] --save state.json
"""

import argparse
import datetime
import json
import os
import pathlib
import secrets
import shutil
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request

HERE = pathlib.Path(__file__).resolve().parent
LIST_URL = "https://api.atelierstore.app/anisette"
# The copy Atelier signs in with when the Worker can't be reached.
BUILT_IN = HERE.parent.parent / "Packages/AtelierKit/Sources/AppleIDKit/anisette.json"

# As AnisetteList reads the list.
LIST_VERSION = 1
MOST_TRIES = 8
DEFAULT_TRIES = 4
# As AnisetteRoute.newMachines: how many new machines a sign-in makes through
# one server after Apple refused its machine.
NEW_MACHINES = 3

# The bridge's error codes (Packages/IDeviceBridge/src/appleid.rs).
SIGNED_IN = 0
OTHER_ERROR = 9000
SIGN_IN_ERROR = 9001
DEVELOPER_ERROR = 9002
CANCELLED = 9003
NO_TEAM = 9004
APPLE_FAILED = 9006
NO_ANSWER = 9007

# Apple's codes.
ACCOUNT_UNKNOWN = -20970
NO_ADDRESS_TAKEN = -80002
MACHINE_REFUSED = (-29004, -22410)
TRY_AGAIN = -22421
# A wrong password (-20101, -22406) or a locked Apple ID (-20209): Apple
# looked the account up.
ABOUT_THE_ACCOUNT = (-20101, -22406, -20209)

ACCEPTED = "accepted"
REFUSED = "refused"
MACHINES_REFUSED = "machine refused"
SERVER_FAILED = "server failed"
NO_ANSWER_IN_TIME = "no answer"
CRASHED = "crashed"

# How long one try may take: the bridge gives up on Apple after 60 seconds.
TRY_TIME_LIMIT = 150
LABEL = "sign-in check"
LABEL_COLOR = "b60205"
README = "infra/sign-in-check/README.md"
API = os.environ.get("GITHUB_API_URL", "https://api.github.com")


class CheckError(Exception):
    """The check couldn't run: not something Apple did."""


# MARK: The list


def is_header_value(value):
    return isinstance(value, str) and value != "" and all(0x20 <= ord(c) <= 0x7E for c in value)


def server_url(text):
    """An https:// address with a host and nothing else, as AnisetteList
    takes it: https://host[:port], the host in lower case. None otherwise."""
    if not isinstance(text, str):
        return None
    try:
        parts = urllib.parse.urlsplit(text.strip())
        port = parts.port
    except ValueError:
        return None
    host = (parts.hostname or "").lower()
    if (
        parts.scheme.lower() != "https"
        or not host
        or parts.username is not None
        or parts.password is not None
        or parts.path not in ("", "/")
        or parts.query
        or parts.fragment
        or "?" in text
        or "#" in text
    ):
        return None
    return f"https://{host}" + (f":{port}" if port is not None else "")


def read_list(data):
    """The list as Atelier reads it (AnisetteList(json:)): its HTTPS
    servers, each host once, the client info when it can go in a header,
    and from 1 to 8 tries. Raises ValueError for one Atelier can't read."""
    try:
        wire = json.loads(data)
    except (ValueError, UnicodeDecodeError) as error:
        raise ValueError(f"not JSON: {error}") from None
    if not isinstance(wire, dict) or not isinstance(wire.get("servers"), list):
        raise ValueError("not a list")
    if wire.get("version") != LIST_VERSION:
        raise ValueError(f"version {wire.get('version')!r}, not {LIST_VERSION}")
    servers, hosts = [], set()
    for entry in wire["servers"]:
        if not isinstance(entry, dict):
            continue
        url = server_url(entry.get("url"))
        if url is None:
            continue
        host = urllib.parse.urlsplit(url).hostname
        if host in hosts:
            continue
        hosts.add(host)
        name = entry.get("name").strip() if isinstance(entry.get("name"), str) else ""
        servers.append({
            "url": url,
            "name": name or host,
            "ownClientInfo": entry.get("ownClientInfo") is True,
        })
    if not servers:
        raise ValueError("no server Atelier can use")
    tries = wire.get("tries")
    tries = tries if isinstance(tries, int) and not isinstance(tries, bool) else DEFAULT_TRIES
    info = wire.get("clientInfo")
    client_info = None
    if isinstance(info, dict) and is_header_value(info.get("clientInfo")) and is_header_value(info.get("userAgent")):
        client_info = {"clientInfo": info["clientInfo"], "userAgent": info["userAgent"]}
    return {
        "updated": wire.get("updated") if isinstance(wire.get("updated"), str) else "",
        "tries": min(max(tries, 1), MOST_TRIES),
        "clientInfo": client_info,
        "servers": servers,
    }


def fetch(url, timeout=15, accept="application/json"):
    request = urllib.request.Request(url, headers={"Accept": accept, "User-Agent": "Atelier sign-in check"})
    with urllib.request.urlopen(request, timeout=timeout) as response:
        return response.read()


def load_list(url=LIST_URL, built_in=BUILT_IN, get=fetch):
    """The Worker's list, or the built-in copy when it can't be read, as
    Atelier falls back to it, with where it came from."""
    try:
        return read_list(get(url)), "the Worker's list", None
    except (OSError, ValueError) as error:
        problem = str(error)
    try:
        return read_list(pathlib.Path(built_in).read_bytes()), "the built-in copy", problem
    except (OSError, ValueError) as error:
        raise CheckError(f"Neither the Worker's list ({problem}) nor the built-in copy ({error}) can be read") from None


def pick_servers(anisette, which):
    """The servers to check: `sign-in`, the ones a new sign-in tries (the
    first `tries`); `all`; or addresses, comma or space separated."""
    if which == "sign-in":
        return anisette["servers"][: anisette["tries"]]
    if which == "all":
        return list(anisette["servers"])
    picked = []
    by_url = {server["url"]: server for server in anisette["servers"]}
    for text in which.replace(",", " ").split():
        url = server_url(text)
        if url is None:
            raise CheckError(f"{text} isn't an https:// address with nothing after the host")
        picked.append(by_url.get(url) or {"url": url, "name": urllib.parse.urlsplit(url).hostname, "ownClientInfo": False})
    if not picked:
        raise CheckError("No server to check")
    return picked


def handed_out_client_info(url, get=fetch):
    """The client info the server hands out at /v3/client_info, as
    AnisetteList.handedOutClientInfo reads it."""
    try:
        wire = json.loads(get(f"{url}/v3/client_info"))
    except urllib.error.HTTPError as error:
        raise ValueError(f"HTTP {error.code}") from None
    except (OSError, ValueError, UnicodeDecodeError) as error:
        raise ValueError(f"an answer that can't be read ({error})") from None
    if not isinstance(wire, dict):
        raise ValueError("an answer that can't be read")
    client_info = (wire.get("client_info") or "").strip() if isinstance(wire.get("client_info"), str) else ""
    user_agent = (wire.get("user_agent") or "").strip() if isinstance(wire.get("user_agent"), str) else ""
    if not (is_header_value(client_info) and is_header_value(user_agent)):
        raise ValueError("one that can't go in a header")
    return {"clientInfo": client_info, "userAgent": user_agent}


# MARK: One route


def made_up_address():
    # Not @example.com, which Apple answers with -1, saying nothing.
    return f"atelier-check-{secrets.token_hex(8)}@gmail.com"


def made_up_password():
    return secrets.token_urlsafe(18)


# The exit status of a Rust program that panicked.
RUST_PANIC = 101


def hide(message, address):
    return message.replace(address, "<the made-up address>") if address else message


def tool_try(tool):
    """A try through the tool: (code, sub code, message), the code None
    when it panicked."""

    def attempt(server, storage, address, password, client_info):
        args = [str(tool), server, str(storage), address, password, client_info["clientInfo"], client_info["userAgent"]]
        try:
            result = subprocess.run(args, capture_output=True, text=True, timeout=TRY_TIME_LIMIT)
        except subprocess.TimeoutExpired:
            return NO_ANSWER, 0, f"The try didn't end in {TRY_TIME_LIMIT} seconds"
        if result.returncode == RUST_PANIC:
            said = [line for line in result.stderr.splitlines() if line.strip()]
            return None, 0, hide(said[-1] if said else "", address)
        line = result.stdout.strip().splitlines()[-1:] if result.returncode == 0 else []
        fields = line[0].split("\t", 2) if line else []
        try:
            code, sub_code = int(fields[0]), int(fields[1])
        except (IndexError, ValueError):
            raise CheckError(f"The sign-in tool failed (exit {result.returncode}): {result.stderr.strip()[-500:]}") from None
        return code, sub_code, hide(fields[2] if len(fields) > 2 else "", address)

    return attempt


def short(message, most=200):
    message = " ".join(message.split())
    return message if len(message) <= most else message[: most - 1] + "…"


def verdict_of(code, sub_code, message):
    """The result for one try's answer: (verdict, detail), the verdict None
    for -20970, which needs the try with no address to tell."""
    if code == SIGN_IN_ERROR:
        if sub_code == ACCOUNT_UNKNOWN:
            return None, None
        if sub_code in ABOUT_THE_ACCOUNT:
            return ACCEPTED, f"{sub_code}, about the account"
        if sub_code in MACHINE_REFUSED:
            return MACHINES_REFUSED, f"{sub_code}"
        return f"apple {sub_code}", short(message)
    if code in (SIGNED_IN, CANCELLED, NO_TEAM):
        # Apple took the made-up address and password, or asked for a code.
        return ACCEPTED, "Apple went past the password step"
    if code == APPLE_FAILED:
        return REFUSED, f"HTTP {sub_code}" if sub_code else "an answer that isn't Apple's, such as a web page"
    if code == NO_ANSWER:
        return NO_ANSWER_IN_TIME, short(message)
    if code == DEVELOPER_ERROR:
        return f"apple {sub_code}", short(message)
    if code is None:
        return CRASHED, short(message)
    return SERVER_FAILED, short(message)


def check_route(server, client_info, attempt, storage_root, addresses=made_up_address, passwords=made_up_password):
    """Checks one route as a new sign-in through it goes: a new machine
    each time Apple refuses one, up to NEW_MACHINES times, and Apple's "Try
    again" (-22421) once more. Returns (verdict, detail, machines refused)."""
    machines_refused = 0
    tried_again = False
    machine = 0

    def new_storage():
        folder = pathlib.Path(storage_root) / f"machine-{machine}"
        shutil.rmtree(folder, ignore_errors=True)
        folder.mkdir(parents=True)
        return folder

    storage = new_storage()
    while True:
        code, sub_code, message = attempt(server, storage, addresses(), passwords(), client_info)
        if code == SIGN_IN_ERROR and sub_code in MACHINE_REFUSED:
            machines_refused += 1
            if machines_refused > NEW_MACHINES:
                break
            # As AnisetteMachine.forget(): the next try makes a new machine.
            shutil.rmtree(storage, ignore_errors=True)
            machine += 1
            storage = new_storage()
            continue
        if code == SIGN_IN_ERROR and sub_code == TRY_AGAIN and not tried_again:
            tried_again = True
            continue
        break

    verdict, detail = verdict_of(code, sub_code, message)
    if verdict == MACHINES_REFUSED:
        return verdict, f"Apple refused {machines_refused} new machines ({detail})", machines_refused
    if verdict is None:
        # -20970: once more with no address, through the same machine.
        code, sub_code, message = attempt(server, storage, "", passwords(), client_info)
        if code == SIGN_IN_ERROR and sub_code == ACCOUNT_UNKNOWN:
            verdict, detail = REFUSED, f"{ACCOUNT_UNKNOWN}, and {ACCOUNT_UNKNOWN} to no address too: Apple turned the request away"
        elif code == SIGN_IN_ERROR:
            verdict, detail = ACCEPTED, f"{ACCOUNT_UNKNOWN}, then {sub_code} to no address"
        else:
            verdict, detail = verdict_of(code, sub_code, message)
            detail = f"{ACCOUNT_UNKNOWN}, then to no address: {detail}"
    if machines_refused:
        detail += f", after {machines_refused} new machine{'s' if machines_refused > 1 else ''} refused"
    return verdict, detail, machines_refused


def run_checks(servers, anisette, attempt, given=None, get=fetch, clock=time.monotonic):
    """Each server's route: what it sends Apple and Apple's answer."""
    routes = []
    with tempfile.TemporaryDirectory(prefix="sign-in-check-") as scratch:
        for index, server in enumerate(servers):
            started = clock()
            route = {"server": server["url"], "name": server["name"]}
            if given:
                client_info, source = given, "given"
            elif anisette["clientInfo"] and not server["ownClientInfo"]:
                client_info, source = anisette["clientInfo"], "list"
            else:
                try:
                    client_info, source = handed_out_client_info(server["url"], get), "server"
                except ValueError as error:
                    client_info, source = None, "server"
                    route.update(verdict=SERVER_FAILED, detail=f"It didn't hand out its client info: {error}", machinesRefused=0)
            route.update(clientInfo=client_info["clientInfo"] if client_info else None, clientInfoFrom=source)
            if client_info:
                verdict, detail, refused = check_route(server["url"], client_info, attempt, pathlib.Path(scratch) / str(index))
                route.update(verdict=verdict, detail=detail, machinesRefused=refused)
            route["seconds"] = round(clock() - started, 1)
            print(f"{route['name']} ({route['server']}): {route['verdict']}, {route['detail']}", flush=True)
            routes.append(route)
    return routes


# MARK: Results


def now():
    return datetime.datetime.now(datetime.timezone.utc)


def code_span(text):
    return "`" + text.replace("`", "'") + "`"


def cell(text):
    return text.replace("|", "\\|").replace("\n", " ")


def mac_of(client_info):
    """The Mac in a client info, as `<MacBookPro18,3> <Mac OS X;26.6;25F84>`."""
    parts = client_info.split("> <")
    return ">\u00a0<".join(parts[:2]) + (">" if len(parts) > 2 else "")


def table(results):
    lines = [
        "| Server | Sends | Result | Detail |",
        "|---|---|---|---|",
    ]
    for route in results["routes"]:
        host = urllib.parse.urlsplit(route["server"]).netloc
        server = cell(route["name"]) + ("" if route["name"] == host else f" ({cell(host)})")
        if route["clientInfo"] is None:
            sends = "its own, which it didn't hand out"
        else:
            sends = {"list": "the list's", "server": "its own", "given": "the given"}[route["clientInfoFrom"]]
            sends += " " + code_span(mac_of(route["clientInfo"]))
        result = f"**{route['verdict']}**" if route["verdict"] != ACCEPTED else route["verdict"]
        lines.append(f"| {server} | {sends} | {result} | {cell(route['detail'])} |")
    return "\n".join(lines)


def about(results):
    """Where the servers and the client info came from, in a sentence."""
    anisette = results["list"]
    which = {"sign-in": f"the first {anisette['tries']}, which a new sign-in tries", "all": "all of them"}.get(results["servers"], "the ones asked for")
    text = f"Servers from {anisette['from']}"
    if anisette["updated"]:
        text += f" (updated {anisette['updated']})"
    text += f": {which}."
    if anisette["problem"]:
        text += f" The Worker's list couldn't be read: {anisette['problem']}."
    if results["givenClientInfo"]:
        text += f" Every route sent the client info given: {code_span(results['givenClientInfo']['clientInfo'])} with {code_span(results['givenClientInfo']['userAgent'])}."
    elif anisette["clientInfo"]:
        text += f" The list's client info is {code_span(anisette['clientInfo']['clientInfo'])} with {code_span(anisette['clientInfo']['userAgent'])}."
    return text


def summary(results):
    through = sum(route["verdict"] == ACCEPTED for route in results["routes"])
    checked = len(results["routes"])
    return "\n\n".join([
        "## Apple's sign-in",
        f"{through} of {checked} route{'s' if checked != 1 else ''} got through Apple's first password step, at {results['checked']}.",
        about(results),
        table(results),
        f"What each result means: {readme_link()}.",
    ]) + "\n"


def readme_link(repo=None):
    repo = repo or os.environ.get("GITHUB_REPOSITORY")
    server = os.environ.get("GITHUB_SERVER_URL", "https://github.com")
    return f"[{README}]({server}/{repo}/blob/main/{README})" if repo else f"`{README}`"


def run(args, attempt=None, get=fetch):
    if bool(args.client_info) != bool(args.user_agent):
        raise CheckError("Give both --client-info and --user-agent, or neither")
    given = None
    if args.client_info:
        if not (is_header_value(args.client_info) and is_header_value(args.user_agent)):
            raise CheckError("The client info and user agent must be printable ASCII, as they go in headers")
        given = {"clientInfo": args.client_info, "userAgent": args.user_agent}
    anisette, source, problem = load_list(args.list, get=get)
    servers = pick_servers(anisette, args.servers)
    routes = run_checks(servers, anisette, attempt or tool_try(args.tool), given, get)
    results = {
        "version": 1,
        "checked": now().strftime("%Y-%m-%d %H:%M UTC"),
        "list": {**{key: anisette[key] for key in ("updated", "tries", "clientInfo")}, "from": source, "problem": problem},
        "servers": args.servers,
        "givenClientInfo": given,
        "routes": routes,
    }
    pathlib.Path(args.results).write_text(json.dumps(results, indent=2) + "\n")
    text = summary(results)
    print("\n" + text)
    if args.summary:
        with open(args.summary, "a") as file:
            file.write(text)
    if args.fail_when_none_through and not any(route["verdict"] == ACCEPTED for route in routes):
        print("No route got through.", file=sys.stderr)
        return 1
    return 0


# MARK: Reporting


def turned_away(verdict):
    """Whether Apple turned the route away, rather than the anisette server
    failing or Apple taking it."""
    return verdict not in (ACCEPTED, SERVER_FAILED)


def assess(results, state):
    """What this run found against the state the last one kept: whether
    anything is wrong, what, and the state to keep."""
    routes = results["routes"]
    checked = {route["server"] for route in routes}
    good = set(state.get("good", [])) if state else set()
    broken = [route for route in routes if route["server"] in good and turned_away(route["verdict"])]
    through = any(route["verdict"] == ACCEPTED for route in routes)
    wrong = not through or bool(broken)
    # A route that got through stays expected to until it leaves the list.
    good = (good & checked) | {route["server"] for route in routes if route["verdict"] == ACCEPTED}
    signature = [through, sorted([route["server"], route["verdict"]] for route in broken)]
    return {
        "wrong": wrong,
        "through": through,
        "broken": broken,
        "state": {"version": 1, "good": sorted(good), "wrong": wrong, "signature": signature},
    }


def what_happened(assessment):
    lines = []
    if not assessment["through"]:
        lines.append("No route got through Apple's first password step, so a new sign-in in Atelier most likely fails.")
    if assessment["broken"]:
        names = ", ".join(route["name"] for route in assessment["broken"])
        lines.append(f"Apple turned away {'a route' if len(assessment['broken']) == 1 else 'routes'} that got through before: {names}.")
    return " ".join(lines)


def post_text(results, headline, run_url, repo):
    return "\n\n".join([
        headline,
        about(results),
        table(results),
        f"Checked at {results['checked']} by the [sign-in check]({run_url}) (`.github/workflows/sign-in-check.yml`). "
        f"What each result means, and what to try next: {readme_link(repo)}.",
    ]) + "\n"


def github(method, path, token, body=None):
    data = json.dumps(body).encode() if body is not None else None
    request = urllib.request.Request(f"{API}{path}", data=data, method=method, headers={
        "Accept": "application/vnd.github+json",
        "Authorization": f"Bearer {token}",
        "Content-Type": "application/json",
        "User-Agent": "Atelier sign-in check",
        "X-GitHub-Api-Version": "2022-11-28",
    })
    try:
        with urllib.request.urlopen(request, timeout=30) as response:
            payload = response.read()
            return response.status, json.loads(payload) if payload else None
    except urllib.error.HTTPError as error:
        payload = error.read()
        try:
            return error.code, json.loads(payload) if payload else None
        except ValueError:
            return error.code, None


def checked_call(status, payload, what, ok=(200, 201)):
    if status not in ok:
        message = payload.get("message") if isinstance(payload, dict) else payload
        raise CheckError(f"GitHub refused to {what}: HTTP {status} {message}")
    return payload


def open_issue(repo, token, call=github):
    status, payload = call("GET", f"/repos/{repo}/issues?state=open&labels={urllib.parse.quote(LABEL)}&per_page=100", token)
    issues = checked_call(status, payload, "list the open issues")
    issues = [issue for issue in issues if "pull_request" not in issue]
    return min(issues, key=lambda issue: issue["number"]) if issues else None


def ensure_label(repo, token, call=github):
    status, _ = call("GET", f"/repos/{repo}/labels/{urllib.parse.quote(LABEL)}", token)
    if status == 200:
        return
    status, payload = call("POST", f"/repos/{repo}/labels", token, {
        "name": LABEL,
        "color": LABEL_COLOR,
        "description": "Opened by the scheduled check of Apple's sign-in",
    })
    if status != 422:  # 422: made meanwhile.
        checked_call(status, payload, "make the label")


def report(args, call=github):
    results = json.loads(pathlib.Path(args.results).read_text())
    state = None
    if args.state and pathlib.Path(args.state).is_file():
        try:
            state = json.loads(pathlib.Path(args.state).read_text())
        except ValueError:
            state = None
    assessment = assess(results, state)
    was_wrong = bool(state and state.get("wrong"))
    changed = not state or state.get("signature") != assessment["state"]["signature"]
    token = os.environ.get("GITHUB_TOKEN", "")

    if assessment["wrong"] and (not was_wrong or changed):
        if not token:
            raise CheckError("GITHUB_TOKEN isn't set")
        headline = what_happened(assessment)
        issue = open_issue(args.repo, token, call)
        if issue:
            status, payload = call("POST", f"/repos/{args.repo}/issues/{issue['number']}/comments", token, {
                "body": post_text(results, headline, args.run_url, args.repo),
            })
            checked_call(status, payload, "comment on the issue")
            print(f"Commented on #{issue['number']}: {headline}")
        else:
            ensure_label(args.repo, token, call)
            date = now().strftime("%-d %b %Y")
            title = (
                f"Apple's sign-in turns Atelier away ({date})"
                if not assessment["through"]
                else f"Apple's sign-in turned away a route that got through before ({date})"
            )
            status, payload = call("POST", f"/repos/{args.repo}/issues", token, {
                "title": title,
                "body": post_text(results, headline, args.run_url, args.repo),
                "labels": [LABEL],
            })
            created = checked_call(status, payload, "open an issue")
            print(f"Opened #{created['number']}: {headline}")
    elif not assessment["wrong"] and was_wrong:
        if not token:
            raise CheckError("GITHUB_TOKEN isn't set")
        issue = open_issue(args.repo, token, call)
        if issue:
            status, payload = call("POST", f"/repos/{args.repo}/issues/{issue['number']}/comments", token, {
                "body": post_text(results, "Atelier's routes get through Apple's sign-in again.", args.run_url, args.repo),
            })
            checked_call(status, payload, "comment on the issue")
            print(f"Commented on #{issue['number']}: every route gets through again")
    else:
        print("Nothing new to report." if assessment["wrong"] else "Nothing wrong.")

    pathlib.Path(args.save).write_text(json.dumps(assessment["state"], indent=2) + "\n")
    return 0


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    commands = parser.add_subparsers(dest="command", required=True)

    check = commands.add_parser("run", help="check each route")
    check.add_argument("--tool", required=True, help="sign_in.rs, as build.sh builds it")
    check.add_argument("--results", required=True)
    check.add_argument("--list", default=LIST_URL)
    check.add_argument("--servers", default="sign-in")
    check.add_argument("--client-info", default="")
    check.add_argument("--user-agent", default="")
    check.add_argument("--summary")
    check.add_argument("--fail-when-none-through", action="store_true")

    tell = commands.add_parser("report", help="open or comment on an issue when something changed")
    tell.add_argument("--results", required=True)
    tell.add_argument("--repo", required=True)
    tell.add_argument("--run-url", required=True)
    tell.add_argument("--state")
    tell.add_argument("--save", required=True)

    args = parser.parse_args(argv)
    try:
        return run(args) if args.command == "run" else report(args)
    except CheckError as error:
        print(error, file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
