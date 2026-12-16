#!/usr/bin/env bash
# Exercise the actual cutover and rollback logic without starting a PM2 daemon.
set -euo pipefail
cd "$(dirname "$0")/.."
PACK=$PWD
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
export WORK_4082=$tmp/live NAME_4082=test-4082 DEPLOY_ENV=$tmp/no-env
export PATH="$tmp/bin:$PATH" TMP_WORK="$tmp"
mkdir -p "$tmp/bin" "$tmp/live/ygopro/"{2pick,expansions/script}
cat > "$tmp/bin/pm2" <<'SH'
#!/usr/bin/env bash
echo "$1" >> "$TMP_WORK/events"
if [[ $1 == start ]]; then echo "$*" >> "$TMP_WORK/starts"; fi
SH
cat > "$tmp/bin/readlink" <<'SH'
#!/usr/bin/env bash
[[ $2 == /proc/1234/exe ]] || exit 1
echo "$TMP_WORK/old/bin/node"
SH
# Only the PM2/host interactions are mocked. Packaging and file checks are real.
python_bin=$(command -v python3)
export python_bin
cat > "$tmp/bin/python3" <<'SH'
#!/usr/bin/env bash
if [[ $1 == */runtime.py ]]; then
    case "$2" in
        owner) echo 1234 ;;
        deploy-owner) echo "${TEST_OWNER:-1234}" ;;
        ready)
            if [[ -f $TMP_WORK/fail ]]; then
                mv "$TMP_WORK/fail" "$TMP_WORK/failed"
                exit 42
            fi
            echo verified >> "$TMP_WORK/events" ;;
    esac
    exit 0
fi
exec "$python_bin" "$@"
SH
chmod +x "$tmp/bin/"*
run="$tmp/live/ygopro"
printf 'old script' > "$run/expansions/script/special.lua"
printf 'old names' > "$run/2pick/cardnames.txt"
cp 2pick/408.cdb "$run/cards.cdb"
python3 - "$run/lflist.conf" <<'PY'
import json,sys
d=json.load(open("2pick/limits.json", encoding="utf8"))
with open(sys.argv[1],"w") as out:
    print("!2006.3.1",file=out)
    for limit,key in enumerate(("forbidden","limit1","limit2")):
        for code in d[key]:
            print(code,limit,file=out)
PY
(cd "$run" && sha256sum expansions/script/special.lua 2pick/cardnames.txt > rules.sha256)
cp "$run/rules.sha256" "$tmp/expected"
if bash push-rules.sh; then echo "accepted legacy runtime"; exit 1; fi
cp rules408.lock "$run/"
touch "$tmp/fail"
status=0
bash push-rules.sh || status=$?
[[ $status == 42 ]]
[[ $(cat "$tmp/expected") == "$(cat "$run/rules.sha256")" ]]
(cd "$run" && sha256sum -c rules.sha256)
grep -q verified "$tmp/events"
# Management must use the deployed instance, even with an older global PM2 on PATH.
mkdir -p "$tmp/live/.tools" "$tmp/live/.runtime/bin" "$tmp/old/bin"
cp "$(command -v luac5.4)" "$tmp/live/.tools/luac5.4"
cp "$tmp/bin/pm2" "$tmp/live/.runtime/bin/pm2"
cp "$tmp/bin/pm2" "$tmp/live/.runtime/bin/node"
cp "$tmp/bin/pm2" "$tmp/old/bin/node"
printf '#!/usr/bin/env bash\nexit 88\n' > "$tmp/bin/pm2"
bash pm2.sh
grep -q status "$tmp/events"
bash push-rules.sh
[[ $(cat 2pick/cardnames.txt) == "$(cat "$run/2pick/cardnames.txt")" ]]
(cd "$run" && sha256sum -c rules.sha256)
# Inject a failure after the new directory has replaced the old one.
touch "$tmp/fail"
mkdir "$tmp/stage"
touch "$tmp/stage/candidate" "$tmp/live/original"
mkdir -p "$tmp/runtime"
cp -r "$tmp/live/.runtime/bin" "$tmp/runtime/"
export PATH="$tmp/runtime/bin:$PATH"
sed -n '/^BACKUP=.*TARGET/,$p' deploy.sh > "$tmp/cutover.sh"
status=0
TARGET="$tmp/live" BASE="$tmp/stage" PACK="$PACK" NAME=test-4082 CFG_SOURCE=generated \
    bash -eu "$tmp/cutover.sh" || status=$?
[[ $status == 42 && -f "$tmp/live/original" && -f "$tmp/stage/candidate" ]]
grep -Fq -- "--interpreter $tmp/runtime/bin/node" "$tmp/starts"
grep -Fq -- "--interpreter $tmp/old/bin/node" "$tmp/starts"
# Real digest verification must also roll back. A stopped entry stays offline on failure.
cp -a "$run" "$tmp/stage/ygopro"
echo corrupt >> "$tmp/stage/ygopro/expansions/script/special.lua"
before=$(wc -l < "$tmp/starts")
status=0
TARGET="$tmp/live" BASE="$tmp/stage" PACK="$PACK" NAME=test-4082 CFG_SOURCE=generated TEST_OWNER=stopped \
    bash -eu "$tmp/cutover.sh" || status=$?
[[ $status == 1 && -f "$tmp/live/original" && -f "$tmp/stage/candidate" ]]
[[ $(wc -l < "$tmp/starts") == $((before+1)) ]]
(cd "$run" && sha256sum -c rules.sha256)

# Run only the real staging section in a disposable directory.
sed -n '/^    STAGE=$(mktemp/,/^    BASE=\$STAGE$/p' deploy.sh > "$tmp/staging.sh"
cat >> "$tmp/staging.sh" <<'SH'
echo "$BASE" > "$TMP_WORK/staged"
touch "$BASE/partial"
if [[ $1 == exit ]]; then exit 42; fi
kill -s "$1" "$$"
SH
for failure in exit TERM HUP INT; do
    status=0
    TARGET="$tmp/live" bash -eu "$tmp/staging.sh" "$failure" || status=$?
    case "$failure" in
        exit) [[ $status == 42 ]] ;;
        *TERM*) [[ $status == 143 ]] ;;
        *HUP*) [[ $status == 129 ]] ;;
        *INT*) [[ $status == 130 ]] ;;
    esac
    [[ ! -e $(cat "$tmp/staged") && -f "$tmp/live/original" && -f "$tmp/stage/candidate" ]]
done
echo "Staging, PM2 cutover and rules rollback checks passed"
