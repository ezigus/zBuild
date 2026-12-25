#!/usr/bin/env bash
# tests/integration/release-sim-runner-test.sh — #1602: the workflow runner of the release tests, and
# that a release release.sh refuses fails its job.
# release-flow-test.sh sources this file and release-sim-gh-test.sh: a run on
# the code from before a change needs all three copied there.

# sim_write_runner <dir> — writes release_sim_runner.py there; it runs the
# workflows' own steps, so a test reads what those steps did.
sim_write_runner() {
    cat >"$1/release_sim_runner.py" <<'PY'
"""The release tests' workflow runner: GitHub's expressions, jobs and steps,
run against the stand-ins in release_sim.py."""
import json
import os
import re
import shutil
import subprocess
import sys

from release_sim import (APP_TOKEN, LOCAL_GIT, SECRETS, SIM, SLUG, install_claude, load, log, path,
                         pr_by, save)


# ── workflow expressions ────────────────────────────────────────────────────
TOKEN = re.compile(r"\s*(?:('(?:[^']|'')*')|(==|!=|&&|\|\||[!(),])|([0-9]+)|([A-Za-z_][\w.\-*]*))")  # secret-scan:allow


def truth(v):
    return v not in (None, False, "", 0)


def number(v):
    if v is None or v == "":
        return 0.0
    try:
        return float(v)
    except (TypeError, ValueError):
        return float("nan")


def equal(a, b):
    if isinstance(a, str) and isinstance(b, str):
        return a.lower() == b.lower()
    if type(a) is type(b):
        return a == b
    return number(a) == number(b)


def evaluate(expr, ctx, status="success"):
    toks, pos = [], 0
    expr = expr.strip()
    while pos < len(expr):
        m = TOKEN.match(expr, pos)
        if not m:
            raise ValueError("cannot read expression: " + expr)
        toks.append(m)
        pos = m.end()
    i = [0]

    def peek():
        return toks[i[0]].group(2) if i[0] < len(toks) else None

    def take():
        i[0] += 1
        return toks[i[0] - 1]

    def either():
        v = both()
        while peek() == "||":
            take()
            w = both()
            v = v if truth(v) else w
        return v

    def both():
        v = compare()
        while peek() == "&&":
            take()
            w = compare()
            v = w if truth(v) else v
        return v

    def compare():
        v = unary()
        while peek() in ("==", "!="):
            op = take().group(2)
            same = equal(v, unary())
            v = same if op == "==" else not same
        return v

    def unary():
        if peek() == "!":
            take()
            return not truth(unary())
        m = take()
        if m.group(1):
            return m.group(1)[1:-1].replace("''", "'")
        if m.group(2) == "(":
            v = either()
            take()
            return v
        if m.group(3):
            return int(m.group(3))
        word = m.group(4)
        if word in ("true", "false", "null"):
            return {"true": True, "false": False, "null": None}[word]
        if peek() == "(":
            take()
            a = []
            while peek() != ")":
                a.append(either())
                if peek() == ",":
                    take()
            take()
            return call(word, a)
        v = ctx
        for part in word.split("."):
            v = v.get(part) if isinstance(v, dict) else None
        return v

    def call(name, a):
        text = lambda v: "" if v is None else str(v)
        if name == "always":
            return True
        if name == "success":
            return status == "success"
        if name == "failure":
            return status == "failure"
        if name == "cancelled":
            return status == "cancelled"
        if name == "startsWith":
            return text(a[0]).lower().startswith(text(a[1]).lower())
        if name == "endsWith":
            return text(a[0]).lower().endswith(text(a[1]).lower())
        if name == "contains":
            return text(a[1]).lower() in text(a[0]).lower()
        if name == "format":
            out = text(a[0])
            for n, v in enumerate(a[1:]):
                out = out.replace("{%d}" % n, text(v))
            return out
        raise ValueError("unknown function " + name)

    return either()


def interpolate(value, ctx):
    if not isinstance(value, str):
        return value
    whole = re.fullmatch(r"\s*\$\{\{(.*?)\}\}\s*", value, re.S)
    if whole and value.count("${{") == 1:
        return evaluate(whole.group(1), ctx)

    def sub(m):
        v = evaluate(m.group(1), ctx)
        return "" if v is None else text_of(v)

    return re.sub(r"\$\{\{(.*?)\}\}", sub, value, flags=re.S)


def text_of(v):
    if v is None:
        return ""
    if isinstance(v, bool):
        return "true" if v else "false"
    return str(v)


def condition(expr, ctx, status):
    if expr is None:
        return status == "success"
    expr = str(expr).strip()
    if expr.startswith("${{") and expr.endswith("}}"):
        expr = expr[3:-2]
    if not re.search(r"\b(always|success|failure|cancelled)\(", expr) and status != "success":
        return False
    return truth(evaluate(expr, ctx, status))


# ── the runner ──────────────────────────────────────────────────────────────
def read_workflow(name):
    import yaml
    with open(path("workflows", os.path.basename(name))) as f:
        doc = yaml.safe_load(f)
    doc["on"] = doc.pop(True, doc.get("on")) or {}
    return doc


def kv_file(name):
    out, lines = {}, []
    if os.path.exists(name):
        with open(name) as f:
            lines = f.read().split("\n")
    i = 0
    while i < len(lines):
        m = re.match(r"^([\w\-]+)<<(.+)$", lines[i])
        if m:
            end = lines.index(m.group(2), i + 1)
            out[m.group(1)] = "\n".join(lines[i + 1:end])
            i = end + 1
            continue
        k, sep, v = lines[i].partition("=")
        if sep:
            out[k] = v
        i += 1
    return out


def base_env(job):
    return {"SIM_DIR": SIM, "SIM_JOB": job, "HOME": path("home"), "TMPDIR": path("tmp"),
            "PATH": "%s:%s:/usr/bin:/bin" % (path("npm-bin"), path("bin")),
            "GIT_ALLOW_PROTOCOL": "file", "GIT_TERMINAL_PROMPT": "0",
            "ZBUILD_DOC_STYLE_LINT": path("lint.sh"), "ZBUILD_DEV_ENGINE": "1", "LANG": "C.UTF-8"}


def run_job(wf, job_id, job, ctx):
    s = load()
    shutil.rmtree(path("npm-bin"), ignore_errors=True)
    if s["claude_preinstalled"]:
        install_claude()
    # job_time_used: how long the job's earlier work took before the release steps.
    s["job_start"] = s["clock"] - s.get("job_time_used", 0)
    save(s)
    runner = path("runner", job_id)
    shutil.rmtree(runner, ignore_errors=True)
    os.makedirs(runner)
    work = os.path.join(runner, "workspace")
    os.makedirs(work)
    env = base_env(job_id)
    env.update(GITHUB_ACTIONS="true", CI="true", GITHUB_REPOSITORY=SLUG, GITHUB_WORKSPACE=work,
               GITHUB_EVENT_NAME=ctx["github"]["event_name"], RUNNER_TEMP=path("tmp"),
               SIM_PERMS=json.dumps(job.get("permissions", wf.get("permissions")) or {}))
    sticky, extra_path = {}, []
    status, outputs = "success", {}
    ctx = dict(ctx, steps={}, runner={"temp": path("tmp")})
    for n, step in enumerate(job.get("steps", [])):
        sctx = dict(ctx, env={k: v for k, v in {**env, **sticky}.items()})
        for source in (wf.get("env"), job.get("env"), step.get("env")):
            for k, v in (source or {}).items():
                sctx["env"][k] = text_of(interpolate(v, sctx))
        if not condition(step.get("if"), sctx, status):
            continue
        name = step.get("name") or step.get("uses") or "step %d" % n
        out, new = "success", {}
        uses = step.get("uses", "")
        if uses.startswith("actions/checkout@"):
            with_ = {k: interpolate(v, sctx) for k, v in (step.get("with") or {}).items()}
            r = subprocess.run([LOCAL_GIT, "clone", "-q", "https://github.com/%s" % SLUG, work],
                               env=env, capture_output=True, text=True)
            if r.returncode == 0 and with_.get("ref"):
                r = subprocess.run([LOCAL_GIT, "-C", work, "checkout", "-q", str(with_["ref"])],
                                   env=env, capture_output=True, text=True)
            out = "success" if r.returncode == 0 else "failure"
            log("step", job=job_id, name=name, outcome=out, output=r.stdout + r.stderr)
        elif uses.startswith("actions/create-github-app-token@"):
            with_ = {k: interpolate(v, sctx) for k, v in (step.get("with") or {}).items()}
            if (with_.get("app-id") or with_.get("client-id")) and with_.get("private-key") == SECRETS["ZBUILD_APP_PRIVATE_KEY"]:
                new = {"token": APP_TOKEN}  # secret-scan:allow
            else:
                out = "failure"
            log("step", job=job_id, name=name, outcome=out, output="")
        elif "run" in step:
            s = load()
            s.update(step_start=s["clock"], step_name=name, step_limit=int(step.get("timeout-minutes") or 0) * 60)
            save(s)
            script = text_of(interpolate(step["run"], sctx)).replace("/tmp/", path("tmp") + "/")
            with open(os.path.join(runner, "step.sh"), "w") as f:
                f.write(script)
            files = {k: os.path.join(runner, "%s-%d" % (k, n)) for k in ("OUTPUT", "ENV", "PATH", "STEP_SUMMARY")}
            senv = dict(sctx["env"])
            for k, v in files.items():
                open(v, "w").close()
                senv["GITHUB_" + k] = v
            senv["PATH"] = ":".join(extra_path + [senv["PATH"]])
            shell = step.get("shell") or (job.get("defaults") or wf.get("defaults") or {}).get("run", {}).get("shell")
            argv = ["/bin/bash", "--noprofile", "--norc", "-eo", "pipefail"] if shell == "bash" else ["/bin/bash", "-e"]
            cwd = os.path.join(work, step.get("working-directory") or "")
            try:
                r = subprocess.run(argv + [os.path.join(runner, "step.sh")], env=senv, cwd=cwd, text=True,
                                   stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                                   timeout=120, start_new_session=True)
                out = "success" if r.returncode == 0 else "failure"
                text = r.stdout
            except subprocess.TimeoutExpired:
                out, text = "failure", "sim: step never ended"
            new = kv_file(files["OUTPUT"])
            sticky.update(kv_file(files["ENV"]))
            env.update(sticky)
            with open(files["PATH"]) as f:
                extra_path = [p for p in f.read().split("\n") if p] + extra_path
            log("step", job=job_id, name=name, outcome=out, output=text)
        if step.get("id"):
            ctx["steps"][step["id"]] = {"outputs": new, "outcome": out,
                                        "conclusion": "success" if step.get("continue-on-error") else out}
        if out == "failure" and not step.get("continue-on-error"):
            status = "failure"
        if load().get("job_limit_hit"):
            status = "cancelled"  # GitHub cancels a job at its limit; only always()/cancelled() steps run
    for k, v in (job.get("outputs") or {}).items():
        outputs[k] = text_of(interpolate(v, ctx))
    return status, outputs


LEVEL = {"none": 0, "read": 1, "write": 2}


def asks_more(wf, cap):
    """GitHub refuses to start a called workflow whose jobs ask for more than its caller has."""
    for job in wf["jobs"].values():
        asked = job.get("permissions", wf.get("permissions")) or {}
        if any(LEVEL.get(v, 0) > LEVEL.get(cap.get(k, "none"), 0) for k, v in asked.items()):
            return True
    return False


def run_workflow(name, github, inputs, secrets, results, cap=None):
    wf = read_workflow(name)
    if cap is not None and asks_more(wf, cap):
        return "startup_failure"
    jobs, done, pending = wf["jobs"], {}, list(wf["jobs"])
    while pending:
        job_id = next(j for j in pending if all(n in done for n in as_list(jobs[j].get("needs"))))
        pending.remove(job_id)
        job = jobs[job_id]
        needs = {n: done[n] for n in as_list(job.get("needs"))}
        status = "success" if all(v["result"] == "success" for v in needs.values()) else "failure"
        ctx = {"github": github, "inputs": inputs, "secrets": secrets, "needs": needs, "vars": {}}
        ctx["github"]["token"] = SECRETS["GITHUB_TOKEN"]
        if not condition(job.get("if"), ctx, status):
            done[job_id] = {"result": "skipped", "outputs": {}}
            continue
        if "uses" in job:
            called = os.path.basename(job["uses"].split("@")[0])
            declared = read_workflow(called)["on"]
            if "workflow_call" not in declared:
                done[job_id] = {"result": "startup_failure", "outputs": {}}
                continue
            spec = (declared["workflow_call"] or {}).get("inputs") or {}
            passed = {k: interpolate(v, ctx) for k, v in (job.get("with") or {}).items()}
            if set(passed) - set(spec):
                done[job_id] = {"result": "startup_failure", "outputs": {}}
                continue
            child = {k: passed.get(k, v.get("default", {"boolean": False, "number": 0}.get(v.get("type"), "")))
                     for k, v in spec.items()}
            inherited = secrets if job.get("secrets") == "inherit" else dict(
                {k: interpolate(v, ctx) for k, v in (job.get("secrets") or {}).items()},
                GITHUB_TOKEN=SECRETS["GITHUB_TOKEN"])  # secret-scan:allow
            sub = run_workflow(called, dict(github), child, inherited, results,
                               job.get("permissions", wf.get("permissions")))
            done[job_id] = {"result": sub, "outputs": {}}
            continue
        status, outputs = run_job(wf, job_id, job, ctx)
        done[job_id] = {"result": status, "outputs": outputs}
        results[job_id] = status
    states = [v["result"] for v in done.values()]
    for bad in ("startup_failure", "failure", "cancelled"):
        if bad in states:
            return bad
    return "success"


def as_list(v):
    return [] if v is None else ([v] if isinstance(v, str) else list(v))


def context(event, pr_number=None):
    github = {"event_name": event, "repository": SLUG, "ref": "refs/heads/main", "ref_name": "main",
              "run_id": "1", "server_url": "https://github.com", "event": {}}
    if event == "pull_request":
        pr = pr_by(load(), pr_number)
        github["event"] = {"action": "closed", "number": pr["number"], "pull_request": {
            "number": pr["number"], "merged": pr["state"] == "MERGED", "merged_at": pr["mergedAt"],
            "merge_commit_sha": (pr["mergeCommit"] or {}).get("oid"), "html_url": pr["url"],
            "title": pr["title"], "head": {"ref": pr["headRefName"], "sha": pr["headRefOid"], "repo": {
                "full_name": "someone/zBuild" if pr.get("isCrossRepository") else SLUG}},
            "base": {"ref": pr["baseRefName"]}}}
    return github


def dispatched(name, given, results):
    """A workflow_dispatch run: its own run, whose end its dispatcher never sees."""
    github, inputs = context("workflow_dispatch"), {}
    for k, v in read_workflow(name)["on"]["workflow_dispatch"]["inputs"].items():
        val = given.get(k, v.get("default", ""))
        inputs[k] = str(val).lower() == "true" if v.get("type") == "boolean" else val
    github["event"] = dict(inputs={k: text_of(v) for k, v in inputs.items()})  # GitHub's dispatch inputs
    return run_workflow(name, github, inputs, dict(SECRETS), results)


def run(args):
    """run dispatch [k=v…] | run weekly [k=v…] | run merged <pr-number>"""
    what, rest = args[0], args[1:]
    results = {}
    if what == "merged":
        conclusion = run_workflow("release.yml", context("pull_request", rest[0]), {}, dict(SECRETS), results)
    else:
        given = dict(a.split("=", 1) for a in rest)
        if what == "dispatch":
            conclusion = dispatched("release.yml", given, results)
        else:
            conclusion = run_workflow("zbuild-release-scheduled.yml", context("schedule"), {},
                                      dict(SECRETS), results)
            for d in load().get("dispatches", []):
                dispatched(d["name"], d["inputs"], {})
    print("conclusion=" + conclusion)
    for k, v in results.items():
        print("job %s=%s" % (k, v))
    return 0 if conclusion == "success" else 1


def hand(args):
    """A person's release.sh run in their own clone."""
    clone = path("hand-%d" % len([d for d in os.listdir(SIM) if d.startswith("hand-")]))
    env = base_env("hand")
    shutil.rmtree(path("npm-bin"), ignore_errors=True)
    install_claude()
    env.update(GH_TOKEN="ghp_personTOKENvalue0005", CLAUDE_CODE_OAUTH_TOKEN=SECRETS["CLAUDE_CODE_OAUTH_TOKEN"])  # secret-scan:allow
    subprocess.run([LOCAL_GIT, "clone", "-q", "https://github.com/%s" % SLUG, clone], env=env, check=True)
    r = subprocess.run(["/bin/bash", "scripts/release.sh", *args], cwd=clone, env=env, text=True,
                       stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=120)
    sys.stdout.write(r.stdout)
    return r.returncode
PY
}

# Run directly, this file is also a test; sourced, it only defines the above.
[[ ${#BASH_SOURCE[@]} -eq 1 ]] || return 0
set -euo pipefail
# shellcheck source=./release-flow-test.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/release-flow-test.sh"

print_test_header "a refused release fails its job (#1602)"
setup_test_env "release-sim-runner"
# The offline GitHub stands in for an Ubuntu runner: its Python YAML, Bash 5,
# flock and timeout in /usr/bin.
skip_unless_platform linux

# ── DSREF-1 ──
# Given: release.sh passes its dry run and refuses while preparing
sim_new
echo 2 >"$SIM_DIR/lint_fail"
# When
sim_run dispatch
# Then
sim_check "[#1602/DSREF-1] release.sh was reached a second time, to prepare" \
    test "$(cat "$SIM_DIR/lint.count" 2>/dev/null || echo 0)" -ge 2
assert_eq "[#1602/DSREF-1] a refused release fails the job" "failure" "$(sim_conclusion)"
assert_eq "[#1602/DSREF-1] no PR is opened" "0" "$(sim_gh_count pr create)"

# ── DSDRY-1 ──
# Given: release.sh exits nonzero under --dry-run only
sim_new
echo 1 >"$SIM_DIR/lint_fail"
# When
sim_run dispatch dry_run=true
# Then
assert_eq "[#1602/DSDRY-1] a failed dry-run validation fails the job" "failure" "$(sim_conclusion)"
sim_check "[#1602/DSDRY-1] the step that failed is the one that ran release.sh and was refused" \
    grep -qF 'doc/coverage gate FAILED' <<<"$(sim_refusal)"

# Cleanup
unset SIM_DIR
cleanup_test_env
print_test_results
exit $((FAIL > 0))
