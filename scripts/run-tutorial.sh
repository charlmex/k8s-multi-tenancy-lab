#!/usr/bin/env bash
# Runs the tutorial exactly as written: every ```bash block in tutorial/*.md,
# in order, in one shell. CI uses this so the tutorial can't drift from what
# works. You can use it too, as a shortcut: `make tutorial`.
#
# An HTML comment just before a block changes how it runs. Comments don't
# show on GitHub, so readers only see the commands.
#   <!-- ci: skip -->                  not run (installs, clean-up)
#   <!-- ci: expect-fail REGEX -->     must fail, with output matching REGEX
#   <!-- ci: expect-output REGEX -->   must succeed, with output matching REGEX
#
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

chapters=(tutorial/[0-9]*.md)
OUT_SCRIPT="$ROOT/.tutorial-run.sh"

python3 - "${chapters[@]}" >"$OUT_SCRIPT" <<'PY'
import re, shlex, sys

print("set -euo pipefail")
print('OUT=$(mktemp)')
print('fail() { echo; echo "TUTORIAL STEP FAILED: $1"; [[ -n ${GITHUB_ACTIONS:-} ]] && echo "::error title=Tutorial step failed::$1"; exit 1; }')

for path in sys.argv[1:]:
    lines = open(path).read().splitlines()
    print(f'echo; echo "################ {path}"')
    mode, regex = "run", ""
    i = 0
    while i < len(lines):
        line = lines[i]
        m = re.match(r"\s*<!--\s*ci:\s*(skip|expect-fail|expect-output)\s*(.*?)\s*-->\s*$", line)
        if m:
            mode, regex = m.group(1), m.group(2)
            i += 1
            continue
        if line.strip() == "```bash":
            start = i + 1
            j = start
            while lines[j].strip() != "```":
                j += 1
            body = "\n".join(lines[start:j])
            where = f"{path}:{start}"
            if mode == "skip":
                pass
            elif mode == "run":
                print(f'echo; echo "---- {where}"')
                print("set -x")
                print(body)
                print("{ set +x; } 2>/dev/null")
            elif mode == "expect-fail":
                print(f'echo; echo "---- {where} (should fail)"')
                print(f"printf '%s\\n' {shlex.quote(body)}")
                print("set +e")
                print("{\n" + body + "\n} >\"$OUT\" 2>&1")
                print('rc=$?; set -e; cat "$OUT"')
                print(f'[[ $rc -ne 0 ]] || fail "{where}: expected this command to fail, but it succeeded"')
                print(f'grep -Eiq {shlex.quote(regex)} "$OUT" || fail "{where}: failed, but the output does not match /{regex}/"')
            elif mode == "expect-output":
                print(f'echo; echo "---- {where} (check output)"')
                print(f"printf '%s\\n' {shlex.quote(body)}")
                print("set +e")
                print("{\n" + body + "\n} >\"$OUT\" 2>&1")
                print('rc=$?; set -e; cat "$OUT"')
                print(f'[[ $rc -eq 0 ]] || fail "{where}: command failed"')
                print(f'grep -Eiq {shlex.quote(regex)} "$OUT" || fail "{where}: output does not match /{regex}/"')
            mode, regex = "run", ""
            i = j + 1
            continue
        # Any other line between a marker and its block cancels nothing,
        # but a new heading does: markers only apply to the next block.
        if line.startswith("#"):
            mode, regex = "run", ""
        i += 1

print('echo; echo "Tutorial finished: every step ran as written."')
PY

bash "$OUT_SCRIPT"
