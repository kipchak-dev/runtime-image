#!/bin/sh
# T4 (K-REG-5): the complete job of .github/workflows/build.yml is wired as complete.sh's tests assume. It needs both index
# stages, runs after a failed index job too (so that a failure is its own, reported by the script), only on master (a branch run gets no completion tag), holds only the
# permissions it needs (no signing, no attestation), runs the complete action for each line, and the index action records
# the digest that the complete action downloads. Each requirement has a negative control: the workflow with that
# requirement removed must fail this test. No network.
#
#   sh .github/lint/complete-job-test.sh
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$HERE/../.."
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
fail=0

verify() { # verify WORKFLOW INDEX_ACTION COMPLETE_ACTION: one line per failed requirement
python3 -I - "$1" "$2" "$3" <<'PY'
import sys, yaml
wf = yaml.safe_load(open(sys.argv[1]))
idx = yaml.safe_load(open(sys.argv[2]))
act = yaml.safe_load(open(sys.argv[3]))
bad = []
j = wf.get('jobs', {}).get('complete')
if not j:
    print('no job complete'); sys.exit(0)
need = j.get('needs', [])
need = [need] if isinstance(need, str) else need
for n in ('resolve', 'binary-index', 'derived-index'):
    if n not in need: bad.append('the job does not need ' + n)
cond = str(j.get('if', '')).replace(' ', '')
if '!cancelled()' not in cond:
    bad.append('the job does not run after a failed index job')
if "github.ref=='refs/heads/master'" not in cond:
    bad.append('the job runs for a branch other than master')
perm = j.get('permissions', {})
if perm != {'contents': 'read', 'packages': 'write'}:
    bad.append('the job holds permissions other than contents: read and packages: write')
if j.get('strategy', {}).get('matrix', {}).get('php') != '${{ fromJSON(needs.resolve.outputs.lines) }}':
    bad.append('the job is not run for each line')
uses = [s.get('uses', '') for s in j.get('steps', [])]
if './.github/actions/complete' not in uses:
    bad.append('the job does not run the complete action')
steps = j.get('steps', [])
c = [s for s in steps if s.get('uses') == './.github/actions/complete']
if c and c[0].get('with', {}).get('line') != '${{ matrix.php.line }}':
    bad.append('the complete action is not given the line')
# the index action records its digest in an artifact the complete action reads
ups = [s for s in idx['runs']['steps'] if str(s.get('uses', '')).startswith('actions/upload-artifact@')]
if not any(s.get('with', {}).get('name') == 'index-${{ inputs.line }}-${{ inputs.image }}' for s in ups):
    bad.append('the index action does not upload index-<line>-<image>')
downs = [s for s in act['runs']['steps'] if str(s.get('uses', '')).startswith('actions/download-artifact@')]
if not any(s.get('with', {}).get('pattern') == 'index-${{ inputs.line }}-*' and s.get('with', {}).get('merge-multiple') for s in downs):
    bad.append('the complete action does not download index-<line>-*')
run = [s for s in act['runs']['steps'] if 'complete.sh' in str(s.get('run', ''))]
if not run:
    bad.append('the complete action does not run complete.sh')
else:
    env = run[0].get('env', {})
    for k in ('LINE', 'SHA', 'RUN_ID', 'RUN_ATTEMPT', 'INDEX_DIR'):
        if k not in env: bad.append('complete.sh is not given ' + k)
print('\n'.join(bad))
PY
}

WF="$ROOT/.github/workflows/build.yml"; IDX="$ROOT/.github/actions/index/action.yml"; ACT="$ROOT/.github/actions/complete/action.yml"
got="$(verify "$WF" "$IDX" "$ACT")"
if [ -z "$got" ]; then echo "ok   the workflow meets every requirement"; else echo "FAIL the workflow:"; echo "$got"; fail=1; fi

control() { # control NAME PYTHON_ON_(wf, idx, act)
python3 -I - "$WF" "$IDX" "$ACT" "$W" "$2" <<'PY'
import sys, yaml
wf = yaml.safe_load(open(sys.argv[1])); idx = yaml.safe_load(open(sys.argv[2])); act = yaml.safe_load(open(sys.argv[3]))
j = wf['jobs']['complete']
exec(sys.argv[5])
yaml.safe_dump(wf, open(sys.argv[4] + '/wf.yml', 'w')); yaml.safe_dump(idx, open(sys.argv[4] + '/idx.yml', 'w')); yaml.safe_dump(act, open(sys.argv[4] + '/act.yml', 'w'))
PY
	if [ -n "$(verify "$W/wf.yml" "$W/idx.yml" "$W/act.yml")" ]; then echo "ok   control $1: the mutant fails"; else echo "FAIL control $1: the mutant passes"; fail=1; fi
}
control "the job does not need the last index stage" "j['needs'].remove('derived-index')"
control "the job stops when an index job failed" "j.pop('if')"
control "the job runs for a branch other than master" "j['if']='\${{ !cancelled() }}'"
control "the job holds a signing permission" "j['permissions']['id-token']='write'"
control "the job holds the attestation permission" "j['permissions']['attestations']='write'"
control "the job is not run for each line" "j['strategy']['matrix']['php']='[]'"
control "the job does not run the complete action" "j['steps']=[s for s in j['steps'] if s.get('uses')!='./.github/actions/complete']"
control "the index action does not record its digest" "idx['runs']['steps']=[s for s in idx['runs']['steps'] if not str(s.get('uses','')).startswith('actions/upload-artifact@')]"
control "the complete action does not read the records" "act['runs']['steps']=[s for s in act['runs']['steps'] if not str(s.get('uses','')).startswith('actions/download-artifact@')]"
control "the script is not given the run" "[s for s in act['runs']['steps'] if 'complete.sh' in str(s.get('run',''))][0]['env'].pop('RUN_ID')"

[ "$fail" -eq 0 ] && echo "all complete-job tests passed" || echo "complete-job tests FAILED"
exit "$fail"
