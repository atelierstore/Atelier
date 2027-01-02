"""Tests for infra/sign-in-check/check.py, with Apple, the anisette servers
and GitHub faked."""

import argparse
import json
import os
import pathlib
import stat
import sys
import tempfile
import textwrap
import unittest
from unittest import mock

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import check  # noqa: E402

LIST = {
    "version": 1,
    "updated": "2026-11-24",
    "tries": 2,
    "clientInfo": {
        "clientInfo": "<MacBookPro18,3> <Mac OS X;26.6;25F84> <com.apple.AuthKit/1 (com.apple.akd/1.0)>",
        "userAgent": "AuthKit/1 (Macintosh; OS X 26.6) (com.apple.akd/1.0)",
    },
    "servers": [
        {"url": "https://mac-ani.jkcoxson.com", "name": "jkcoxson (Mac)", "kind": "mac"},
        {"url": "https://ani.iloader.app", "name": "iloader"},
        {"url": "https://anisette.lillq.me", "name": "Lill q", "kind": "mac", "ownClientInfo": True},
    ],
}
SERVERS_OWN = {"client_info": "<MacBookPro13,3> <Mac OS X;10.12.6;16G29> <com.apple.AuthKit/1 (com.apple.akd/1.0)>", "user_agent": "akd/1.0 CFNetwork/811.5.4 Darwin/16.7.0"}


def answers(*replies):
    """A fake try that answers `replies` in turn, noting each try."""
    tries = []
    queue = list(replies)

    def attempt(server, storage, address, password, client_info):
        tries.append({"server": server, "storage": pathlib.Path(storage), "address": address, "clientInfo": client_info})
        assert pathlib.Path(storage).is_dir()
        return queue.pop(0)

    attempt.tries = tries
    attempt.left = queue
    return attempt


def apple(code, message="Apple's words"):
    return check.SIGN_IN_ERROR, code, f"Failed to log in to Apple ID: Auth error {code}: {message}"


UNKNOWN = apple(-20970, "Your account information was entered incorrectly.")
NO_ADDRESS = apple(-80002, "Enter your Apple ID.")
MISMATCH = apple(-29004, "This action could not be completed due to possible environment mismatch.")


class ListTests(unittest.TestCase):
    def test_the_built_in_copy_reads(self):
        anisette = check.read_list(check.BUILT_IN.read_bytes())
        self.assertGreaterEqual(len(anisette["servers"]), 4)
        self.assertEqual(anisette["tries"], 4)
        self.assertIn("Mac OS X", anisette["clientInfo"]["clientInfo"])

    def test_it_keeps_what_atelier_keeps(self):
        anisette = check.read_list(json.dumps({
            "version": 1,
            "tries": 20,
            "clientInfo": {"clientInfo": "<Mac>\u00e9", "userAgent": "ua"},
            "servers": [
                {"url": "http://plain.example"},
                {"url": "https://Path.example/v3"},
                {"url": "https://Upper.example/", "name": "  "},
                {"url": "https://upper.example", "name": "again"},
                {"url": "https://port.example:8443", "name": "Port", "ownClientInfo": True},
                "not a server",
            ],
        }))
        self.assertEqual(anisette["servers"], [
            {"url": "https://upper.example", "name": "upper.example", "ownClientInfo": False},
            {"url": "https://port.example:8443", "name": "Port", "ownClientInfo": True},
        ])
        self.assertEqual(anisette["tries"], check.MOST_TRIES)
        self.assertIsNone(anisette["clientInfo"])

    def test_it_refuses_a_list_atelier_cant_read(self):
        for data in ("[]", "{", json.dumps({**LIST, "version": 2}), json.dumps({**LIST, "servers": [{"url": "http://x"}]})):
            with self.subTest(data=data), self.assertRaises(ValueError):
                check.read_list(data)

    def test_server_addresses(self):
        self.assertEqual(check.server_url(" https://ANI.example "), "https://ani.example")
        for text in ("https://ani.example?x=1", "https://ani.example#x", "https://user@ani.example", "ftp://ani.example", "https://", "https://ani.example:99999", None):
            with self.subTest(text=text):
                self.assertIsNone(check.server_url(text))

    def test_the_built_in_copy_when_the_worker_cant_be_read(self):
        def down(url):
            raise OSError("connection refused")

        anisette, source, problem = check.load_list(get=down)
        self.assertEqual(source, "the built-in copy")
        self.assertEqual(problem, "connection refused")
        self.assertTrue(anisette["servers"])

    def test_the_servers_to_check(self):
        anisette = check.read_list(json.dumps(LIST))
        self.assertEqual([s["name"] for s in check.pick_servers(anisette, "sign-in")], ["jkcoxson (Mac)", "iloader"])
        self.assertEqual(len(check.pick_servers(anisette, "all")), 3)
        picked = check.pick_servers(anisette, "https://anisette.lillq.me, https://new.example")
        self.assertEqual(picked[0]["name"], "Lill q")
        self.assertEqual(picked[1], {"url": "https://new.example", "name": "new.example", "ownClientInfo": False})
        with self.assertRaises(check.CheckError):
            check.pick_servers(anisette, "https://new.example/v3")


class RouteTests(unittest.TestCase):
    def setUp(self):
        self.scratch = tempfile.TemporaryDirectory()
        self.addCleanup(self.scratch.cleanup)
        self.info = LIST["clientInfo"]

    def route(self, attempt):
        return check.check_route("https://ani.example", self.info, attempt, self.scratch.name)

    def test_accepted_when_apple_takes_a_request_with_no_address(self):
        attempt = answers(UNKNOWN, NO_ADDRESS)
        self.assertEqual(self.route(attempt), ("accepted", "-20970, then -80002 to no address", 0))
        made_up, none = attempt.tries
        self.assertTrue(made_up["address"].endswith("@gmail.com"))
        self.assertNotIn("example.com", made_up["address"])
        self.assertEqual(none["address"], "")
        self.assertEqual(none["storage"], made_up["storage"])
        self.assertEqual(made_up["clientInfo"], self.info)

    def test_each_try_has_a_new_address(self):
        attempt = answers(MISMATCH, UNKNOWN, NO_ADDRESS)
        self.route(attempt)
        self.assertNotEqual(attempt.tries[0]["address"], attempt.tries[1]["address"])

    def test_refused_when_apple_says_minus_20970_to_no_address_too(self):
        verdict, detail, _ = self.route(answers(UNKNOWN, UNKNOWN))
        self.assertEqual(verdict, "refused")
        self.assertIn("turned the request away", detail)

    def test_a_refused_machine_is_made_again_three_times(self):
        attempt = answers(MISMATCH, MISMATCH, MISMATCH, MISMATCH)
        verdict, detail, refused = self.route(attempt)
        self.assertEqual((verdict, refused), ("machine refused", 4))
        self.assertEqual(detail, "Apple refused 4 new machines (-29004)")
        folders = [t["storage"] for t in attempt.tries]
        self.assertEqual(len(set(folders)), 4)
        self.assertFalse(attempt.left)

    def test_accepted_after_a_new_machine(self):
        attempt = answers(apple(-22410), UNKNOWN, NO_ADDRESS)
        verdict, detail, refused = self.route(attempt)
        self.assertEqual((verdict, refused), ("accepted", 1))
        self.assertEqual(detail, "-20970, then -80002 to no address, after 1 new machine refused")
        self.assertFalse(attempt.tries[0]["storage"].exists())
        self.assertEqual(attempt.tries[1]["storage"], attempt.tries[2]["storage"])

    def test_try_again_once_with_the_same_machine(self):
        attempt = answers(apple(-22421), apple(-22421))
        self.assertEqual(self.route(attempt)[0], "apple -22421")
        self.assertEqual(attempt.tries[0]["storage"], attempt.tries[1]["storage"])

    def test_answers_about_the_account(self):
        for code in (-20209, -20101, -22406):
            with self.subTest(code=code):
                self.assertEqual(self.route(answers(apple(code)))[:2], ("accepted", f"{code}, about the account"))

    def test_other_answers(self):
        cases = [
            ((check.APPLE_FAILED, 503, "HTTP status server error (503)"), ("refused", "HTTP 503")),
            ((check.APPLE_FAILED, 0, "Failed to parse grandslam response plist"), ("refused", "an answer that isn't Apple's, such as a web page")),
            ((check.OTHER_ERROR, 0, "The anisette server didn't answer in time"), ("server failed", "The anisette server didn't answer in time")),
            ((check.NO_ANSWER, 0, "No answer within 60 seconds"), ("no answer", "No answer within 60 seconds")),
            (apple(-80045, "This action cannot be completed at this time."), ("apple -80045", "Failed to log in to Apple ID: Auth error -80045: This action cannot be completed at this time.")),
            ((None, 0, "thread 'main' panicked at src/lib.rs:1:1"), ("crashed", "thread 'main' panicked at src/lib.rs:1:1")),
        ]
        for reply, expected in cases:
            with self.subTest(reply=reply):
                self.assertEqual(self.route(answers(reply))[:2], expected)

    def test_when_the_try_with_no_address_fails(self):
        verdict, detail, _ = self.route(answers(UNKNOWN, (check.APPLE_FAILED, 503, "")))
        self.assertEqual((verdict, detail), ("refused", "-20970, then to no address: HTTP 503"))


class RunTests(unittest.TestCase):
    def setUp(self):
        patcher = mock.patch("sys.stdout")
        patcher.start()
        self.addCleanup(patcher.stop)

    def test_what_each_route_sends(self):
        anisette = check.read_list(json.dumps(LIST))
        attempt = answers(UNKNOWN, NO_ADDRESS, UNKNOWN, NO_ADDRESS)

        def get(url):
            self.assertEqual(url, "https://anisette.lillq.me/v3/client_info")
            return json.dumps(SERVERS_OWN).encode()

        servers = [anisette["servers"][0], anisette["servers"][2]]
        routes = check.run_checks(servers, anisette, attempt, get=get)
        self.assertEqual([r["clientInfoFrom"] for r in routes], ["list", "server"])
        self.assertEqual(attempt.tries[0]["clientInfo"], LIST["clientInfo"])
        self.assertEqual(attempt.tries[2]["clientInfo"], {"clientInfo": SERVERS_OWN["client_info"], "userAgent": SERVERS_OWN["user_agent"]})

    def test_a_given_client_info_goes_to_every_route(self):
        anisette = check.read_list(json.dumps(LIST))
        given = {"clientInfo": "<Mac17,5> <Mac OS X;27.2.1;26B131>", "userAgent": "akd/1.0"}
        attempt = answers(UNKNOWN, NO_ADDRESS)
        routes = check.run_checks([anisette["servers"][2]], anisette, attempt, given, get=None)
        self.assertEqual(routes[0]["clientInfoFrom"], "given")
        self.assertEqual(attempt.tries[0]["clientInfo"], given)

    def test_a_server_that_hands_out_no_client_info(self):
        anisette = check.read_list(json.dumps(LIST))
        attempt = answers()

        def get(url):
            return b"<html>"

        routes = check.run_checks([anisette["servers"][2]], anisette, attempt, get=get)
        self.assertEqual(routes[0]["verdict"], "server failed")
        self.assertIn("didn't hand out its client info", routes[0]["detail"])
        self.assertEqual(attempt.tries, [])

    def test_run_writes_the_results_and_the_summary(self):
        with tempfile.TemporaryDirectory() as folder:
            folder = pathlib.Path(folder)
            args = argparse.Namespace(
                tool=None, results=folder / "results.json", list="https://list", servers="sign-in",
                client_info="", user_agent="", summary=folder / "summary.md", fail_when_none_through=True,
            )
            get = lambda url: json.dumps(LIST).encode()  # noqa: E731
            status = check.run(args, attempt=answers(UNKNOWN, NO_ADDRESS, UNKNOWN, UNKNOWN), get=get)
            self.assertEqual(status, 0)
            results = json.loads(args.results.read_text())
            self.assertEqual([r["verdict"] for r in results["routes"]], ["accepted", "refused"])
            self.assertEqual(results["list"]["from"], "the Worker's list")
            text = args.summary.read_text()
            self.assertIn("1 of 2 routes got through", text)
            self.assertIn("| jkcoxson (Mac) (mac-ani.jkcoxson.com) | the list's `<MacBookPro18,3>\u00a0<Mac OS X;26.6;25F84>` | accepted |", text)
            self.assertIn("| **refused** |", text)

            with mock.patch("sys.stderr"):
                status = check.run(args, attempt=answers(UNKNOWN, UNKNOWN, (check.OTHER_ERROR, 0, "down")), get=get)
            self.assertEqual(status, 1)

    def test_both_or_neither_of_the_client_info_and_user_agent(self):
        args = argparse.Namespace(client_info="<Mac>", user_agent="")
        with self.assertRaises(check.CheckError):
            check.run(args)

    def test_cells_are_escaped(self):
        self.assertEqual(check.cell("a | b\nc"), "a \\| b c")


class ToolTests(unittest.TestCase):
    def tool(self, script):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        path = pathlib.Path(folder.name) / "sign_in"
        path.write_text("#!/bin/sh\n" + textwrap.dedent(script))
        path.chmod(path.stat().st_mode | stat.S_IEXEC)
        return check.tool_try(path)

    def test_it_reads_the_tools_line(self):
        attempt = self.tool('printf "9001\\t-20970\\tAuth error -20970 for %s\\n" "$3"\n')
        self.assertEqual(attempt("https://ani.example", "/tmp", "a@gmail.com", "pw", LIST["clientInfo"]), (9001, -20970, "Auth error -20970 for <the made-up address>"))

    def test_it_passes_what_atelier_passes(self):
        attempt = self.tool('printf "0\\t0\\t%s|%s|%s|%s|%s|%s\\n" "$1" "$2" "$3" "$4" "$5" "$6"\n')
        _, _, said = attempt("https://ani.example", "/tmp/s", "a@gmail.com", "pw", LIST["clientInfo"])
        self.assertEqual(said, "|".join(["https://ani.example", "/tmp/s", "<the made-up address>", "pw", LIST["clientInfo"]["clientInfo"], LIST["clientInfo"]["userAgent"]]))

    def test_a_panic(self):
        attempt = self.tool('echo "thread \'main\' panicked at x.rs" >&2\nexit 101\n')
        self.assertEqual(attempt("https://ani.example", "/tmp", "", "pw", LIST["clientInfo"]), (None, 0, "thread 'main' panicked at x.rs"))

    def test_a_tool_that_doesnt_work_stops_the_check(self):
        attempt = self.tool("echo nonsense\n")
        with self.assertRaises(check.CheckError):
            attempt("https://ani.example", "/tmp", "", "pw", LIST["clientInfo"])


def results_with(*verdicts):
    routes = [
        {"server": f"https://s{i}.example", "name": f"s{i}", "clientInfo": LIST["clientInfo"]["clientInfo"], "clientInfoFrom": "list", "verdict": verdict, "detail": "detail", "machinesRefused": 0, "seconds": 1.0}
        for i, verdict in enumerate(verdicts)
    ]
    return {
        "version": 1,
        "checked": "2026-12-28 20:23 UTC",
        "list": {"updated": "2026-11-24", "tries": len(verdicts), "clientInfo": LIST["clientInfo"], "from": "the Worker's list", "problem": None},
        "servers": "sign-in",
        "givenClientInfo": None,
        "routes": routes,
    }


class AssessTests(unittest.TestCase):
    def test_all_well(self):
        found = check.assess(results_with("accepted", "server failed"), None)
        self.assertFalse(found["wrong"])
        self.assertEqual(found["state"]["good"], ["https://s0.example"])

    def test_nothing_gets_through(self):
        found = check.assess(results_with("refused", "server failed"), None)
        self.assertTrue(found["wrong"])
        self.assertIn("No route got through", check.what_happened(found))

    def test_a_route_that_got_through_before(self):
        state = check.assess(results_with("accepted", "accepted"), None)["state"]
        found = check.assess(results_with("accepted", "machine refused"), state)
        self.assertTrue(found["wrong"])
        self.assertEqual([r["name"] for r in found["broken"]], ["s1"])
        self.assertIn("got through before: s1", check.what_happened(found))
        # Still expected to get through, so it stays wrong until it does.
        again = check.assess(results_with("accepted", "machine refused"), found["state"])
        self.assertTrue(again["wrong"])
        self.assertEqual(again["state"]["signature"], found["state"]["signature"])
        fixed = check.assess(results_with("accepted", "accepted"), again["state"])
        self.assertFalse(fixed["wrong"])

    def test_a_server_failing_isnt_apple(self):
        state = check.assess(results_with("accepted", "accepted"), None)["state"]
        self.assertFalse(check.assess(results_with("accepted", "server failed"), state)["wrong"])

    def test_a_route_that_never_got_through(self):
        state = check.assess(results_with("accepted", "refused"), None)["state"]
        self.assertFalse(check.assess(results_with("accepted", "refused"), state)["wrong"])


class FakeGitHub:
    def __init__(self, issues=(), label=True):
        self.issues = list(issues)
        self.label = label
        self.posts = []

    def __call__(self, method, path, token, body=None):
        assert token == "token"
        if method == "GET" and path.startswith("/repos/owner/repo/issues?"):
            assert "labels=sign-in%20check" in path
            return 200, self.issues
        if method == "GET" and path == "/repos/owner/repo/labels/sign-in%20check":
            return (200, {}) if self.label else (404, {"message": "Not Found"})
        if method == "POST":
            self.posts.append((path, body))
            if path.endswith("/labels"):
                self.label = True
            return 201, {"number": 90}
        raise AssertionError(f"unexpected {method} {path}")


class ReportTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.folder = pathlib.Path(folder.name)
        patcher = mock.patch.dict(os.environ, {"GITHUB_TOKEN": "token", "GITHUB_REPOSITORY": "", "GITHUB_SERVER_URL": "https://github.com"})
        patcher.start()
        self.addCleanup(patcher.stop)

    def report(self, results, github, state=None):
        (self.folder / "results.json").write_text(json.dumps(results))
        if state is not None:
            (self.folder / "last.json").write_text(json.dumps(state))
        args = argparse.Namespace(
            results=self.folder / "results.json", repo="owner/repo", run_url="https://github.com/owner/repo/actions/runs/1",
            state=self.folder / "last.json", save=self.folder / "state.json",
        )
        with mock.patch("sys.stdout"):
            self.assertEqual(check.report(args, call=github), 0)
        saved = json.loads(args.save.read_text())
        (self.folder / "last.json").unlink(missing_ok=True)
        return saved

    def test_it_opens_an_issue_with_the_label(self):
        github = FakeGitHub(label=False)
        self.report(results_with("refused", "server failed"), github)
        (label_path, label), (path, issue) = github.posts
        self.assertEqual((label_path, label["name"]), ("/repos/owner/repo/labels", "sign-in check"))
        self.assertEqual(path, "/repos/owner/repo/issues")
        self.assertTrue(issue["title"].startswith("Apple's sign-in turns Atelier away ("))
        self.assertEqual(issue["labels"], ["sign-in check"])
        self.assertIn("No route got through", issue["body"])
        self.assertIn("| s0 (s0.example) | the list's", issue["body"])
        self.assertIn("[sign-in check](https://github.com/owner/repo/actions/runs/1)", issue["body"])
        self.assertIn("(https://github.com/owner/repo/blob/main/infra/sign-in-check/README.md)", issue["body"])

    def test_it_comments_on_the_open_issue_once_for_each_change(self):
        github = FakeGitHub(issues=[{"number": 70}, {"number": 66, "pull_request": {}}])
        state = self.report(results_with("accepted", "accepted"), github)
        self.assertEqual(github.posts, [])
        state = self.report(results_with("accepted", "refused"), github, state)
        state = self.report(results_with("accepted", "refused"), github, state)
        state = self.report(results_with("refused", "refused"), github, state)
        self.assertEqual([path for path, _ in github.posts], ["/repos/owner/repo/issues/70/comments"] * 2)
        self.assertIn("got through before: s1.", github.posts[0][1]["body"])
        self.report(results_with("accepted", "accepted"), github, state)
        self.assertEqual(len(github.posts), 3)
        self.assertTrue(github.posts[2][1]["body"].startswith("Atelier's routes get through Apple's sign-in again."))

    def test_without_a_token(self):
        with mock.patch.dict(os.environ, {"GITHUB_TOKEN": ""}):
            (self.folder / "results.json").write_text(json.dumps(results_with("refused")))
            args = argparse.Namespace(results=self.folder / "results.json", repo="owner/repo", run_url="u", state=None, save=self.folder / "s.json")
            with self.assertRaises(check.CheckError):
                check.report(args, call=FakeGitHub())


if __name__ == "__main__":
    unittest.main()
