#!/usr/bin/env bash
# tests/integration/release-sim-gh-test.sh — #1602: the fake GitHub of the release tests, and
# the refusal to prepare a release while an earlier one is unfinished.
# release-flow-test.sh sources it; a run on older code needs all three files copied.

# sim_write_gh <dir> — writes release_sim.py there. A PR it records holds
# "auto" (auto-merge was asked for), "state" and "mergedAt" for the tests to read.
sim_write_gh() {
    cat >"$1/release_sim.py" <<'PY'
"""Offline GitHub for the release tests: a workflow runner and stand-ins for gh,
git, npm, claude and sleep. Everything lives under $SIM_DIR; state.json is what
the fake GitHub keeps; release_sim_runner.py runs the workflows. Used through
release-flow-test.sh."""
import datetime
import json
import os
import re
import shutil
import subprocess
import sys

sys.dont_write_bytecode = True
SIM = os.environ.get("SIM_DIR", "")
SELF = os.path.abspath(__file__)
SLUG = "ezigus/zBuild"
LOCAL_GIT = "/usr/bin/git"
SECRETS = {
    "GITHUB_TOKEN": "ghs_workflowTOKENvalue0001",  # secret-scan:allow
    "ZBUILD_APP_ID": "424242",
    "ZBUILD_APP_PRIVATE_KEY": "appPRIVATEkeyVALUE0002",
    "CLAUDE_CODE_OAUTH_TOKEN": "sk-ant-oat-modelTOKENvalue0003",  # secret-scan:allow
}
APP_TOKEN = "ghs_appTOKENvalue0004"  # secret-scan:allow
# GitHub ends a job after six hours; a wait that sleeps past it was never bounded.
JOB_LIMIT = 6 * 3600


def path(*p):
    return os.path.join(SIM, *p)


def load():
    with open(path("state.json")) as f:
        return json.load(f)


def save(s):
    with open(path("state.json.tmp"), "w") as f:
        json.dump(s, f, indent=1)
    os.replace(path("state.json.tmp"), path("state.json"))


def log(kind, **kw):
    kw["kind"] = kind
    with open(path("calls.jsonl"), "a") as f:
        f.write(json.dumps(kw) + "\n")


def iso(clock):
    base = datetime.datetime(2026, 3, 1, tzinfo=datetime.timezone.utc)
    return (base + datetime.timedelta(seconds=clock)).strftime("%Y-%m-%dT%H:%M:%SZ")


def git_o(*args):
    """git on the fake GitHub's repository."""
    return subprocess.run([LOCAL_GIT, "--git-dir", path("gh", "zBuild.git"), *args],
                          capture_output=True, text=True, check=True).stdout.strip()


# ── the fake GitHub ─────────────────────────────────────────────────────────
def merge_pr(s, pr):
    head = git_o("rev-parse", "refs/heads/" + pr["headRefName"])
    squash = git_o("-c", "user.name=GitHub", "-c", "user.email=noreply@github.com",
                   "commit-tree", head + "^{tree}", "-p", "main", "-m", pr.get("title") or "squash")
    git_o("update-ref", "refs/heads/main", squash)
    s["clock"] += 1
    pr.update(state="MERGED", mergedAt=iso(s["clock"]), closed=True,
              mergeCommit={"oid": squash}, headRefOid=head)
    if s.get("close_issue_on_merge"):
        s["issues"].append({"number": 900 + len(s["issues"]), "title": "closed while the PR waited",
                            "labels": [], "closedAt": iso(s["clock"])})
    s["clock"] += 1
    if s.get("stale_on_merge"):
        save(s)
        make_docs_stale()


def settle(s):
    """What GitHub does by itself as time passes."""
    for pr in s["prs"]:
        if pr["state"] != "OPEN":
            continue
        age = s["clock"] - pr["opened"]
        if s.get("close_after") is not None and age >= s["close_after"]:
            pr.update(state="CLOSED", closed=True)
        elif pr.get("auto") and s.get("merge_after") is not None and age >= s["merge_after"]:
            merge_pr(s, pr)


def make_docs_stale():
    work = path("stale")
    shutil.rmtree(work, ignore_errors=True)
    run = lambda *a: subprocess.run([LOCAL_GIT, "-c", "user.name=p", "-c", "user.email=p@x", *a],
                                    check=True, capture_output=True)
    run("clone", "-q", path("gh", "zBuild.git"), work)
    with open(os.path.join(work, "config", "mechanics.yaml"), "a") as f:
        f.write("    # changed\n")
    target = os.path.join(work, "config", "mechanics.yaml")
    with open(target) as f:
        text = f.read()
    with open(target, "w") as f:
        f.write(text.replace("summary: collects things", "summary: collects other things"))
    run("-C", work, "commit", "-qam", "change a mechanic")
    run("-C", work, "push", "-q", "origin", "main")


def pr_by(s, ref):
    num = str(ref).rstrip("/").split("/")[-1]
    for pr in s["prs"]:
        if str(pr["number"]) == num or pr["headRefName"] == ref:
            return pr
    return None


def release_json(r):
    return {"tagName": r["tag"], "tag_name": r["tag"], "name": r["tag"], "publishedAt": r["at"],
            "published_at": r["at"], "createdAt": r["at"], "created_at": r["at"],
            "isDraft": False, "draft": False, "url": "https://github.com/%s/releases/tag/%s" % (SLUG, r["tag"])}


def opt(args, *names):
    for i, a in enumerate(args):
        for n in names:
            if a == n and i + 1 < len(args):
                return args[i + 1]
            if n.startswith("--") and a.startswith(n + "="):
                return a[len(n) + 1:]
    return None

def emit(data, args):
    keep = opt(args, "--json")
    if keep:
        pick = lambda d: {k: d.get(k) for k in keep.split(",")} if isinstance(d, dict) else d
        data = [pick(d) for d in data] if isinstance(data, list) else pick(data)
    q = opt(args, "--jq", "-q")
    if q is None:
        print(json.dumps(data))
        return 0
    r = subprocess.run(["/usr/bin/jq", "-r", q], input=json.dumps(data), text=True)
    return r.returncode

def fail(msg, rc=1):
    print(msg, file=sys.stderr)
    return rc


def fire_hook(s, name):
    """Run a second release while the first is inside this GitHub call."""
    hook = s.get("hooks", {}).pop(name, None)
    if not hook:
        return
    save(s)
    env = {"SIM_DIR": SIM, "PATH": "/usr/bin:/bin"}
    r = subprocess.run([sys.executable, "-I", SELF, *hook], env=env, capture_output=True, text=True)
    with open(path("hook.out"), "w") as f:
        f.write(r.stdout + r.stderr)
    with open(path("hook.rc"), "w") as f:
        f.write(str(r.returncode))
    after = load()
    with open(path("hook.locks"), "w") as f:
        f.write(str(len(after["refs"])))
    s.clear()
    s.update(after)


def gh(args):
    s = load()
    token = os.environ.get("GH_TOKEN") or os.environ.get("GITHUB_TOKEN") or ""  # secret-scan:allow
    log("gh", args=args, token=token, job=os.environ.get("SIM_JOB", ""), locks=len(s["refs"]))
    if not token:
        return fail("gh: To use GitHub CLI in a GitHub Actions workflow, set the GH_TOKEN environment variable.", 4)
    settle(s)
    rc = gh_cmd(s, args)
    save(s)
    return rc


def gh_cmd(s, args):
    cmd = " ".join(args[:2])
    if cmd == "auth status":
        return 0
    if cmd == "repo view":
        if opt(args, "--jq", "-q") is None and opt(args, "--json") is None:
            print(SLUG)
            return 0
        return emit({"nameWithOwner": SLUG, "owner": {"login": "ezigus"}, "name": "zBuild",
                     "defaultBranchRef": {"name": "main"}}, args)
    if cmd == "workflow run":
        given = dict(args[i + 1].split("=", 1) for i, a in enumerate(args[:-1]) if a in ("-f", "-F"))
        s.setdefault("dispatches", []).append({"name": args[2], "inputs": given})
        return 0
    if cmd == "issue list":
        if s.get("issues_fail"):
            return fail("gh: HTTP 502 from api.github.com")
        return emit(s["issues"], args)
    if cmd == "pr list":
        state = (opt(args, "--state", "-s") or "open").upper()
        head, base = opt(args, "--head", "-H"), opt(args, "--base", "-B")
        search = opt(args, "--search", "-S") or ""
        if "is:merged" in search:
            state = "MERGED"
        rows = [p for p in s["prs"] if (state == "ALL" or p["state"] == state
                                        or (state == "CLOSED" and p["state"] == "MERGED"))
                and (head is None or p["headRefName"] == head)
                and (base is None or p["baseRefName"] == base)]
        return emit(list(reversed(rows)), args)
    if cmd == "pr create":
        head = opt(args, "--head", "-H")
        n = 100 + len(s["prs"])
        pr = {"number": n, "url": "https://github.com/%s/pull/%d" % (SLUG, n), "state": "OPEN",
              "headRefName": head, "baseRefName": opt(args, "--base", "-B") or "main",
              "headRefOid": git_o("rev-parse", "refs/heads/" + head), "title": opt(args, "--title", "-t"),
              "mergedAt": None, "mergeCommit": None, "closed": False, "labels": [],
              "opened": s["clock"], "createdAt": iso(s["clock"]), "auto": False}
        s["prs"].append(pr)
        fire_hook(s, "pr_create")
        print(pr["url"])
        return 0
    if args[:1] == ["pr"] and len(args) > 1 and args[1] in ("view", "merge", "checks"):
        ref = next((a for a in args[2:] if not a.startswith("-") and pr_by(s, a)), None)
        pr = pr_by(s, ref) if ref else None
        if pr is None:
            return fail("gh: no pull requests found")
        if args[1] == "view":
            return emit(pr, args)
        if args[1] == "merge":
            if s.get("fail_merge"):
                return fail("gh: pull request is not mergeable")
            if "--auto" in args:
                pr["auto"] = True
            else:
                merge_pr(s, pr)
            return 0
        if "--watch" in args:
            while pr["state"] == "OPEN" and s.get("merge_after") is not None and pr.get("auto"):
                s["clock"] += 30
                settle(s)
            return 1 if pr["state"] == "CLOSED" else 0
        if opt(args, "--json") is not None:
            return emit(s.get("check_runs", [{"name": "CI", "bucket": "pass", "state": "SUCCESS"}]), args)
        print("ci\tpass")
        return 0
    if args[:1] == ["release"]:
        sub, rest = args[1], args[2:]
        if sub == "list":
            return emit([release_json(r) for r in reversed(s["releases"])], args)
        tag = rest[0] if rest and not rest[0].startswith("-") else None
        found = [r for r in s["releases"] if r["tag"] == tag]
        if sub == "view":
            if tag is None and s["releases"]:
                found = [s["releases"][-1]]
            return emit(release_json(found[0]), args) if found else fail("release not found")
        if sub == "delete":
            s["releases"] = [r for r in s["releases"] if r["tag"] != tag]
            return 0
        if sub == "create":
            fire_hook(s, "release_create")
            if s.get("fail_release_create"):
                return fail("gh: HTTP 500 creating release")
            s["clock"] += 1
            s["releases"].append({"tag": tag, "at": iso(s["clock"])})
            return 0
    if args[:1] == ["api"]:
        return gh_api(s, args[1:])
    return 0

def gh_api(s, args):
    takes = {"--jq", "-q", "-X", "--method", "-f", "-F", "--field", "--raw-field", "-H", "--header", "-t", "--template"}
    fields, endpoint, i = {}, None, 0
    while i < len(args):
        if args[i] in takes:
            if args[i] in ("-f", "-F", "--field", "--raw-field"):
                k, _, v = args[i + 1].partition("=")
                fields[k] = v
            i += 2
            continue
        if not args[i].startswith("-") and endpoint is None:
            endpoint = args[i]
        i += 1
    method = (opt(args, "-X", "--method") or ("POST" if fields else "GET")).upper()
    ep = (endpoint or "").lstrip("/").replace("{owner}", "ezigus").replace("{repo}", "zBuild")
    ep, _, query = ep.partition("?")
    ep = re.sub(r"^repos/%s/?" % SLUG, "", ep)
    checks = ["CI", "Lint"] if s["required_checks"] else []
    rsc = {"contexts": checks, "checks": [{"context": c} for c in checks], "strict": False,
           "enforcement_level": "everyone" if checks else "off"}
    if ep == "search/issues" and not s.get("issues_fail"):  # GitHub's total for the window a query names
        since = (re.findall(r"closed:>=(\S+)", fields.get("q", "")) or [""])[0]
        return emit({"total_count": sum(1 for x in s["issues"] if (x.get("closedAt") or "") >= since)}, args)
    if ep == "git/refs" and method == "POST":
        ref = fields.get("ref", "")
        if ref in s["refs"]:
            return fail("gh: Reference already exists (HTTP 422)")
        s["refs"][ref] = fields.get("sha", "")
        return emit({"ref": ref, "object": {"sha": s["refs"][ref]}}, args)
    m = re.match(r"git/(?:ref|refs|matching-refs)/(.+)$", ep)
    if m:
        ref = m.group(1) if m.group(1).startswith("refs/") else "refs/" + m.group(1)
        if ref.startswith("refs/heads/"):
            return emit({"ref": ref, "object": {"sha": git_o("rev-parse", ref)}}, args)
        if ref not in s["refs"]:
            return fail("gh: Not Found (HTTP 404)")
        if method == "DELETE":
            if s.get("fail_ref_delete"):
                return fail("gh: HTTP 502 deleting the ref")
            del s["refs"][ref]
            return 0
        return emit({"ref": ref, "object": {"sha": s["refs"][ref]}}, args)
    if ep == "branches/main":
        return emit({"name": "main", "protected": bool(checks), "commit": {"sha": git_o("rev-parse", "main")},
                     "protection": {"enabled": bool(checks), "required_status_checks": rsc}}, args)
    if ep.startswith("branches/main/protection"):
        if not checks:
            return fail("gh: Branch not protected (HTTP 404)")
        if ep.endswith("contexts"):
            return emit(checks, args)
        return emit(rsc if ep.endswith("required_status_checks") else {"required_status_checks": rsc}, args)
    if ep == "rules/branches/main":
        rules = [{"type": "required_status_checks",
                  "parameters": {"required_status_checks": rsc["checks"]}}] if checks else []
        return emit(rules, args)
    if ep.startswith("releases"):
        rows = [release_json(r) for r in reversed(s["releases"])]
        if ep == "releases":
            return emit(rows, args)
        want = ep.split("/")[-1]
        rows = [r for r in rows if want in ("latest", r["tag_name"])]
        return emit(rows[0], args) if rows else fail("gh: Not Found (HTTP 404)")
    if ep == "pulls":
        rows = [{"number": p["number"], "state": "open" if p["state"] == "OPEN" else "closed",
                 "merged_at": p["mergedAt"], "html_url": p["url"], "title": p["title"],
                 "head": {"ref": p["headRefName"], "sha": p["headRefOid"]},
                 "base": {"ref": p["baseRefName"]}} for p in reversed(s["prs"])]
        want = re.search(r"state=(\w+)", query)
        want = want.group(1) if want else fields.get("state", "open")
        return emit([r for r in rows if want in ("all", r["state"])], args)
    return fail("gh: Not Found (HTTP 404)")


# ── other programs a runner has ─────────────────────────────────────────────
def git(args):
    if "push" in args:
        where = args[args.index("-C") + 1] if "-C" in args else os.getcwd()
        url = subprocess.run([LOCAL_GIT, "-C", where, "config", "--get", "remote.origin.url"],
                             capture_output=True, text=True).stdout.strip()
        log("push", args=args, url=url, job=os.environ.get("SIM_JOB", ""), locks=len(load()["refs"]))
    os.execv(LOCAL_GIT, [LOCAL_GIT, *args])


def npm(args):
    if "install" in args and any("claude-code" in a for a in args):
        install_claude()
    return 0


def install_claude():
    os.makedirs(path("npm-bin"), exist_ok=True)
    wrapper(path("npm-bin", "claude"), "claude")


def claude(args):
    if "--version" in args:
        print("2.0.0 (Claude Code)")
        return 0
    prompt = sys.stdin.read()
    s = load()
    log("claude", token=os.environ.get("CLAUDE_CODE_OAUTH_TOKEN", ""), job=os.environ.get("SIM_JOB", ""),  # secret-scan:allow
        merged=any(p["state"] == "MERGED" for p in s["prs"]))
    name = re.search(r"name/id: (\S+)", prompt)
    page = "# %s\n\nThis page explains in plain words what the mechanic does for a reader.\n" % (
        name.group(1) if name else "page")
    if "json" in " ".join(args):
        print(json.dumps({"type": "result", "subtype": "success", "is_error": False, "result": page,
                          "usage": {"input_tokens": 0, "output_tokens": 0}, "num_turns": 1}))
    else:
        print(page)
    return 0


def sleep(args):
    s = load()
    for a in args:
        m = re.match(r"^([0-9.]+)([smhd]?)$", a)
        if m:
            s["clock"] += float(m.group(1)) * {"": 1, "s": 1, "m": 60, "h": 3600, "d": 86400}[m.group(2)]
    s["clock"] = int(s["clock"])
    if s["clock"] - s.get("job_start", 0) > JOB_LIMIT:
        s["job_limit_hit"] = True
        save(s)
        return fail("sleep: the job ran past GitHub's six-hour limit")
    settle(s)
    save(s)
    return 0


def wrapper(target, name):
    with open(target, "w") as f:
        f.write('#!/bin/sh\nexec "%s" -I "%s" %s "$@"\n' % (sys.executable, SELF, name))
    os.chmod(target, 0o755)


def main():
    cmd, args = sys.argv[1], sys.argv[2:]
    if cmd == "wrap":
        wrapper(args[0], args[1])
        return 0
    if cmd in ("run", "hand"):
        sys.path.insert(0, os.path.dirname(SELF))
        import release_sim_runner as runner
        return getattr(runner, cmd)(args)
    return {"gh": gh, "git": git, "npm": npm, "claude": claude, "sleep": sleep}[cmd](args)


if __name__ == "__main__":
    sys.exit(main())
PY
}

# Run directly, this file is also a test; sourced, it only defines the above.
[[ ${#BASH_SOURCE[@]} -eq 1 ]] || return 0
set -euo pipefail
# shellcheck source=./release-flow-test.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/release-flow-test.sh"

print_test_header "no release over an unfinished one (#1602)"
setup_test_env "release-sim-gh"
# The offline GitHub stands in for an Ubuntu runner: its Python YAML, Bash 5,
# flock and timeout in /usr/bin.
skip_unless_platform linux

# ── DSOPNP-1 ──
# Given: an earlier Release PR, opened by the workflow itself and still open
sim_new
sim_run dispatch
/usr/bin/git --git-dir "$SIM_DIR/gh/zBuild.git" branch -m "$(sim_get '.prs[0].headRefName')" release/auto-20200101 || true
sim_set '.prs[0].headRefName="release/auto-20200101"'
: >"$SIM_DIR/calls.jsonl"
# When
sim_run dispatch
# Then
assert_eq "[#1602/DSOPNP-1] another release fails while a Release PR is open" "failure" "$(sim_conclusion)"
sim_check "[#1602/DSOPNP-1] the error names that PR" grep -qE '(#|pull/|PR )100([^0-9]|$)' <<<"$(sim_refusal)"
assert_eq "[#1602/DSOPNP-1] it pushes no branch and opens no PR" "0 0" \
    "$(sim_branch_pushes) $(sim_gh_count pr create)"

# ── DSFORK-1 ── Given: an open PR from a fork, on a branch named like a Release PR
sim_new
sim_set '.prs += [{"number": 99, "state": "OPEN", "headRefName": "release/auto-fork", "baseRefName": "main", "isCrossRepository": true, "mergedAt": null, "opened": 0, "labels": []}]'
: >"$SIM_DIR/calls.jsonl"
# When
sim_run dispatch
# Then
assert_eq "[#1602/DSFORK-1] a fork's PR named like a Release PR does not stop a release" "success 1" \
    "$(sim_conclusion) $(sim_gh_count pr create)"

# ── DSUNPB-1 ──
# Given: an earlier release published, then that PR merged by a person and never
# published since its merge
sim_new
sim_person_releases v1.0.0.0
sim_run dispatch
/usr/bin/git --git-dir "$SIM_DIR/gh/zBuild.git" branch -m "$(sim_get '.prs[0].headRefName')" release/auto-20200101 || true
sim_set '.prs[0].headRefName="release/auto-20200101"'
sim_person_merges 100 || true
: >"$SIM_DIR/calls.jsonl"
# When
sim_run dispatch
# Then
sim_check "[#1602/DSUNPB-1] the only release there is was published before that PR merged" \
    test "$(sim_get '(.releases|length) == 1 and .releases[0].at < .prs[0].mergedAt')" = true
assert_eq "[#1602/DSUNPB-1] another release fails while a merged one is unpublished" "failure" "$(sim_conclusion)"
sim_check "[#1602/DSUNPB-1] the error names that PR" grep -qE '(#|pull/|PR )100([^0-9]|$)' <<<"$(sim_refusal)"
assert_eq "[#1602/DSUNPB-1] it pushes no branch and opens no PR" "0 0" \
    "$(sim_branch_pushes) $(sim_gh_count pr create)"
# Given: the same release, now published by the Publish job
sim_run merged 100
sim_commit "more work"
: >"$SIM_DIR/calls.jsonl"
# When: a patch, so only the refusal is tested, not how a minor release is versioned
sim_run dispatch cadence=patch
# Then
assert_eq "[#1602/DSUNPB-1] once it is published another release is prepared" "success 1" \
    "$(sim_conclusion) $(sim_gh_count pr create)"

# Cleanup
unset SIM_DIR
cleanup_test_env
print_test_results
exit $((FAIL > 0))
