#!/usr/bin/env bash
# tests/lib/release-sim-programs.sh — the release tests' offline runner, part 2:
# stand-ins for the programs a runner has besides gh (git, npm, claude, sleep),
# and release_sim.py's entry point. tests/integration/release-sim-gh-test.sh
# writes part 1, the fake GitHub, and calls this to finish the file.

# sim_write_programs <dir> — appends part 2 to <dir>/release_sim.py.
sim_write_programs() {
    cat >>"$1/release_sim.py" <<'PY'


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
    s, seconds = load(), 0.0
    for a in args:
        m = re.match(r"^([0-9.]+)([smhd]?)$", a)
        if m:
            seconds += float(m.group(1)) * {"": 1, "s": 1, "m": 60, "h": 3600, "d": 86400}[m.group(2)]
    return elapse(s, seconds)


def elapse(s, seconds):
    """Time passes. GitHub ends a step past its timeout-minutes, or the job past six
    hours, by killing what the step runs: so does this, and records which."""
    s["clock"] = int(s["clock"] + seconds)
    job_end = s.get("job_start", 0) + JOB_LIMIT
    step_end = s["step_start"] + s["step_limit"] if s.get("step_limit") else job_end + 1
    if s["clock"] > min(step_end, job_end):
        s["clock"] = min(step_end, job_end)
        if step_end <= job_end:
            s["step_timeout_hit"] = s.get("step_name")
        else:
            s["job_limit_hit"] = True
    else:
        settle(s)
        save(s)
        return 0
    settle(s)
    save(s)
    print("sim: the step ran past its limit", file=sys.stderr)
    os.killpg(os.getpgrp(), signal.SIGKILL)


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
