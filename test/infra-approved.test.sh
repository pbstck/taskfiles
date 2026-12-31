#!/usr/bin/env bash
# Tests of taskfile/infra-approved.yml. They need task, terraform, jq and shasum.
# Usage: ./test/infra-approved.test.sh
set -uo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
cp -R "$ROOT/taskfile" "$ROOT/test" "$WORK"
cd "$WORK/test" || exit 1

export CI=true GITHUB_SHA=aaaaaaa1111
export GITHUB_OUTPUT="$WORK/output" GITHUB_STEP_SUMMARY="$WORK/summary"
unset APPROVED_PLAN_FINGERPRINT TF_WORKSPACE
FAILED=0

ok() { echo "ok    $1"; }
ko() { echo "FAIL  $1"; tail -20 "$WORK/log"; FAILED=1; }
check() { local name=$1; shift; if "$@"; then ok "$name"; else ko "$name"; fi; }
run() { : > "$GITHUB_OUTPUT"; : > "$GITHUB_STEP_SUMMARY"; task -y "$@" > "$WORK/log" 2>&1; }
refused() { ! run "$@"; }
hash_of_plan() { run plan/prod && sed -n 's/^plan_fingerprint=//p' "$GITHUB_OUTPUT"; }
deploy() { APPROVED_PLAN_FINGERPRINT=$1 run deploy/prod; }
image_in_prod() { TF_WORKSPACE=prod terraform -chdir=infra show -json | jq -r '.values.root_module.resources[0].values.input | (.value? // .) | .image? // "none"'; }
no_file_left() { ! ls infra/plan.* > /dev/null 2>&1; }

echo "# With Terraform"
A=$(hash_of_plan)
check "plan writes a SHA-256" grep -qE '^[0-9a-f]{64}$' <<< "$A"
check "plan writes the changes to the summary" grep -q '^Plan: 1 to add' "$GITHUB_STEP_SUMMARY"
check "plan leaves no file" no_file_left
check "the secret is not in the log" bash -c "! grep -q first-secret '$WORK/log' '$GITHUB_OUTPUT' '$GITHUB_STEP_SUMMARY'"
check "the same plan has the same hash" test "$A" = "$(hash_of_plan)"
check "a different value changes the hash" test "$A" != "$(TF_VAR_size=2 hash_of_plan)"
check "a different secret does not change the hash" test "$A" = "$(TF_VAR_password=second-secret hash_of_plan)"

check "deploy refuses an empty fingerprint" refused deploy/prod
if deploy "$(printf 0%.0s {1..64})"; then ko "deploy refuses a different plan"; else ok "deploy refuses a different plan"; fi
check "the refusal tells what to do" grep -q 'Re-run all jobs' "$GITHUB_STEP_SUMMARY"
check "a refused deploy leaves no file" no_file_left
check "a refused deploy applies nothing" test "$(image_in_prod)" = none
check "deploy applies the approved plan" deploy "$A"
check "the approved version is in prod" test "$(image_in_prod)" = aaaaaaa
check "a deploy leaves no file" no_file_left
if deploy "$A"; then ko "deploy refuses a plan that is already applied"; else ok "deploy refuses a plan that is already applied"; fi

NONE=$(hash_of_plan)
check "a plan with no change has a hash" grep -qE '^[0-9a-f]{64}$' <<< "$NONE"
check "deploy accepts a plan with no change" deploy "$NONE"
OUTPUTS=$(TF_VAR_note=b hash_of_plan)
check "a plan with only output changes has a different hash" test -n "$OUTPUTS" -a "$OUTPUTS" != "$NONE"
check "the summary shows the output changes" grep -q '^Changes to Outputs' "$GITHUB_STEP_SUMMARY"
check "deploy/dev applies with no fingerprint" run deploy/dev
if TF_VAR_size=text run plan/prod; then ko "a plan with an error fails"; else ok "a plan with an error fails"; fi
check "a plan with an error writes no fingerprint" test ! -s "$GITHUB_OUTPUT"

echo "# With the names of infra.yml"
check "terraform/plan gives a fingerprint" bash -c "task -y infra:terraform/plan STAGE=prod > '$WORK/log' 2>&1 && grep -q '^plan_fingerprint=' '$GITHUB_OUTPUT'"
check "terraform/apply applies with no fingerprint in dev" run infra:terraform/apply STAGE=dev
check "terraform/apply refuses an empty fingerprint in beta" refused infra:terraform/apply STAGE=beta
check "terraform/apply refuses an empty fingerprint in prod" refused infra:terraform/apply STAGE=prod
refuses_workspace() { ! TF_WORKSPACE=prod run infra:terraform/apply STAGE=dev && grep -q 'TF_WORKSPACE is set' "$WORK/log"; }
check "terraform/apply refuses the TF_WORKSPACE of another stage" refuses_workspace
SIZE=$(run infra:terraform/plan STAGE=prod "ADDITIONAL_VARIABLE=-var size=7" && sed -n 's/^plan_fingerprint=//p' "$GITHUB_OUTPUT")
check "ADDITIONAL_VARIABLE changes the plan" test -n "$SIZE" -a "$SIZE" != "$(hash_of_plan)"
apply_size() { APPROVED_PLAN_FINGERPRINT=$SIZE run infra:terraform/apply STAGE=prod "ADDITIONAL_VARIABLE=-var size=7"; }
check "terraform/apply applies the approved plan in prod" apply_size
check "lint/check passes" run infra:lint/check
export GITHUB_SHA=bbbbbbb2222
GLOBAL=$(run -t Taskfile.global.yml plan/prod && sed -n 's/^plan_fingerprint=//p' "$GITHUB_OUTPUT")
check "global.yml: plan/prod gives a fingerprint" test -n "$GLOBAL"
check "global.yml: deploy/prod refuses an empty fingerprint" refused -t Taskfile.global.yml deploy/prod
apply_global() { APPROVED_PLAN_FINGERPRINT=$GLOBAL run -t Taskfile.global.yml deploy/prod; }
check "global.yml: deploy/prod applies the approved plan" apply_global
check "global.yml: the approved version is in prod" test "$(image_in_prod)" = bbbbbbb
export GITHUB_SHA=aaaaaaa1111

# These plans are difficult to make with Terraform. A false terraform gives the JSON.
echo "# With a false terraform"
mkdir "$WORK/bin"
cat > "$WORK/bin/terraform" <<'FAKE'
#!/usr/bin/env bash
case $1 in
  plan) echo "Plan: test"; touch plan.tfplan ;;
  show) cat "$FAKE_PLAN" ;;
  apply) touch "$FAKE_APPLIED" ;;
esac
FAKE
chmod +x "$WORK/bin/terraform"
export PATH="$WORK/bin:$PATH" FAKE_PLAN="$WORK/plan.json" FAKE_APPLIED="$WORK/applied"

cat > "$WORK/base.json" <<'JSON'
{"format_version": "1.2", "complete": true, "errored": false, "timestamp": "t1", "prior_state": {"x": 1},
 "resource_changes": [
  {"address": "b", "change": {"actions": ["update"],
    "before": {"n": 1, "pw": "s0", "l": [{"k": "s1", "v": "a"}]}, "before_sensitive": {"pw": true, "l": [{"k": true}]},
    "after": {"n": 2, "pw": "s2", "l": [{"k": "s3", "v": "b"}]}, "after_sensitive": {"pw": true, "l": [{"k": true}]}}},
  {"address": "a", "change": {"actions": ["create"], "before": null, "before_sensitive": false,
    "after": {"z": 1}, "after_sensitive": true, "after_unknown": {"id": true}}},
  {"address": "n", "change": {"actions": ["no-op"], "before": {"q": 1}, "after": {"q": 1}}}],
 "output_changes": {"o": {"actions": ["update"], "before": "s4", "after": "s5", "before_sensitive": true, "after_sensitive": true}},
 "action_invocations": [{"address": "action.x", "config_values": {"u": 1, "pw": "s6"}, "config_sensitive": {"pw": true}}]}
JSON
cp "$WORK/base.json" "$FAKE_PLAN"
BASE=$(hash_of_plan)
check "the base plan has a hash" test -n "$BASE"
hash_with() { jq "$1" "$WORK/base.json" > "$FAKE_PLAN"; hash_of_plan; }
same() { check "same hash: $1" test "$BASE" = "$(hash_with "$2")"; }
different() { local h; h=$(hash_with "$2"); check "different hash: $1" test -n "$h" -a "$BASE" != "$h"; }
bad_plan() {
  printf '%s' "$2" > "$FAKE_PLAN"; rm -f "$FAKE_APPLIED"
  if run plan/prod; then ko "plan fails: $1"; else check "plan fails: $1" test ! -s "$GITHUB_OUTPUT"; fi
  # The hash of an empty text: what shasum gives when jq fails.
  if deploy e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855; then ko "deploy fails: $1"
  else check "deploy fails: $1" test ! -e "$FAKE_APPLIED"; fi
}

same "secret attribute" '.resource_changes[0].change.after.pw = "x"'
same "secret in a list" '.resource_changes[0].change.after.l[0].k = "x"'
same "secret object" '.resource_changes[1].change.after = {"z": 9}'
same "secret output" '.output_changes.o.after = "x"'
same "secret of an action" '.action_invocations[0].config_values.pw = "x"'
same "time and prior state" '.timestamp = "t2" | .prior_state = {}'
same "order of the resources" '.resource_changes |= reverse'
same "resource with no change" '.resource_changes[2].change.after.q = 5'
different "value" '.resource_changes[0].change.after.n = 3'
different "value before the change" '.resource_changes[0].change.before.n = 0'
different "value in a list" '.resource_changes[0].change.after.l[0].v = "c"'
different "type of change" '.resource_changes[0].change.actions = ["delete", "create"]'
different "one more resource" '.resource_changes += [.resource_changes[1] | .address = "c"]'
different "value that is no longer secret" '.resource_changes[0].change.after_sensitive = {}'
different "value of an action" '.action_invocations[0].config_values.u = 2'
different "no action" 'del(.action_invocations)'
bad_plan "incomplete plan" '{"format_version": "1.2", "complete": false}'
bad_plan "plan with an error" '{"format_version": "1.2", "errored": true}'
bad_plan "not a plan" '{}'
bad_plan "not JSON" 'text'
bad_plan "empty" ''

[ "$FAILED" = 0 ] && echo "All the tests pass." || { echo "Some tests fail."; exit 1; }
