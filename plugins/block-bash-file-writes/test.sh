#!/bin/bash
set -euo pipefail

HOOK="$(dirname "$0")/hooks/block-bash-file-writes.sh"
pass=0
fail=0

check() {
  local expected="$1" label="$2" cmd="$3"
  local input
  input=$(python3 -c "import json,sys;print(json.dumps({'tool_input':{'command':sys.argv[1]}}))" "$cmd")
  if printf '%s' "$input" | bash "$HOOK" >/dev/null 2>&1; then
    result="allow"
  else
    result="block"
  fi
  if [ "$result" = "$expected" ]; then
    printf "  PASS  %s\n" "$label"
    pass=$((pass + 1))
  else
    printf "  FAIL  %s  (expected %s, got %s)\n" "$label" "$expected" "$result"
    fail=$((fail + 1))
  fi
}

printf "=== sed / perl in-place edits ===\n"
check block "sed -i"                        "sed -i '' 's/a/b/' file.json"
check block "sed -i (second flag group)"    "sed -E -i '' 's/a/b/' file.json"
check block "sed --in-place"                "sed --in-place 's/a/b/' file.json"
check block "perl -i"                       "perl -i -e 's/a/b/' file.yml"
check block "perl -pi"                      "perl -pie 's/a/b/' file.yml"
check block "perl -0pi (digits in flags)"   "perl -0pi -e 's/a/b/' file.yml"
check block "perl -0i"                      "perl -e 'code' -0i file.yml"
check block "sed -i after &&"              "echo hello && sed -i '' 's/a/b/' f.json"
check block "perl -0pi after &&"           "echo hello && perl -0pi -e 's/x/y/' f.yml"
check allow "sed read-only (-n)"            "sed -n 1,40p file.ts"
check allow "perl read-only (-pe)"          "perl -pe 's/foo/bar/' file.yml"
check allow "grep -i (not sed/perl)"        "grep -i pattern file.ts"

printf "\n=== file redirection ===\n"
check block "> .ts file"                    "echo x > out.ts"
check block "> .json file"                  "echo x > out.json"
check block "> .yml file"                   "echo x > config.yml"
check block "> .env file"                   "echo x > .env"
check allow "pipe (not redirect)"           "echo x | grep y"

printf "\n=== inline script writes ===\n"
check block "python open(w)"                "python3 -c \"open('f','w').write('x')\""
check block "node writeFileSync"            "node -e \"fs.writeFileSync('f','x')\""
check allow "python read-only"              "python3 -c \"print('hello')\""
check block "python heredoc with ; and open(w)" "$(cat <<'CMD'
python3 - "$f" <<'EOF'
import sys;p=sys.argv[1];s=open(p).read()
s=s.replace('a','b')
open(p,'w').write(s)
EOF
CMD
)"
check block "python -c with ; before open(w)" "python3 -c \"import sys;open('f','w').write('x')\""
check block "python heredoc write_text"     "$(cat <<'CMD'
python3 - <<'EOF'
from pathlib import Path
Path('f').write_text('x')
EOF
CMD
)"
check block "python open(a) append"         "python3 -c \"print('x', file=open('f','a'))\""
check block "node heredoc appendFileSync"   "$(cat <<'CMD'
node - <<'EOF'
const fs = require('fs');
fs.appendFileSync('f', 'x');
EOF
CMD
)"
check allow "python heredoc read-only"      "$(cat <<'CMD'
python3 - <<'EOF'
print(open('f').read())
EOF
CMD
)"
check allow "python open() of file starting with a" "python3 -c \"print(open('app.py').read())\""
check allow "no python/node"                "git commit -m \"fix open write\""

printf "\n=== temp locations: redirect ===\n"
check allow "> /tmp/x.json"                 "echo x > /tmp/x.json"
check allow "gh api > scratchpad README.md" "gh api repos/x/y/contents/README.md -H \"Accept: application/vnd.github.raw\" 2>/dev/null > /private/tmp/claude-501/proj/uuid/scratchpad/README.md"
check allow "curl > \$S/page.html"          "S=/private/tmp/claude-501/proj/uuid/scratchpad; curl -s https://example.com > \$S/page.html"
check allow "> \${S}/x.json, S quoted"     "S=\"/tmp/work\"; echo x > \"\${S}/x.json\""
check allow "> \$TMPDIR/x.json"             "echo x > \$TMPDIR/x.json"
check block "temp then repo target"         "echo x > /tmp/a.json; echo y > src/b.ts"
check block "\$S set to repo"               "S=/Users/me/repo; echo x > \$S/a.json"
check block "\$S never set"                 "echo x > \$S/a.json"
check block "\$S used before set"           "echo x > \$S/a.json; S=/tmp/a"
check block "/tmp/../ escape"               "echo x > /tmp/../Users/me/a.json"

printf "\n=== temp locations: sed / perl ===\n"
check allow "cd /tmp && sed -i"             "cd /tmp/mavie-ci-deadlock && sed -i '' 's/📱 //g' ci-deadlock.html"
check allow "cd \"\$S\" && sed -i"          "S=/private/tmp/claude-501/p/u/scratchpad; cd \"\$S\" && sed -i '' 's/a/b/' x.html"
check allow "sed -i on /tmp file"           "sed -i '' 's/a/b/' /tmp/a/x.html"
check allow "perl -pi on \$TMPDIR file"     "perl -pi -e 's/a/b/' \$TMPDIR/x.yml"
check block "cd /tmp, sed on repo abs path" "cd /tmp/a && sed -i '' s/a/b/ /Users/me/repo/f.ts"
check block "cd /tmp, sed on ../ path"      "cd /tmp/a && sed -i '' s/a/b/ ../repo/f.ts"
check block "cd /tmp, then cd repo"         "cd /tmp/a && cd /Users/me/repo && sed -i '' s/a/b/ f.ts"
check block "cd /tmp, then cd home"         "cd /tmp/a && cd && sed -i '' s/a/b/ f.ts"
check block "cd /tmp, then cd ~/repo"       "cd /tmp/a && cd ~/repo && sed -i '' s/a/b/ f.ts"
check block "sed -i on temp and repo file"  "sed -i '' 's/a/b/' /tmp/x.html src/f.ts"
check block "cd repo && sed -i"             "cd /Users/me/repo && sed -i '' s/a/b/ f.ts"
check block "cd /tmpfoo (not a temp root)"  "cd /tmpfoo && sed -i '' s/a/b/ f.ts"
check block "temp redirect, sed on repo"    "echo x > /tmp/a.json; sed -i '' s/a/b/ Makefile"
check block "cd /tmp, sed on \$(...) path"  "cd /tmp/a && sed -i '' s/a/b/ \"\$(git rev-parse --show-toplevel)/f.ts\""
check block "cd /tmp, sed on backtick path" "cd /tmp/a && sed -i '' s/a/b/ \`git rev-parse --show-toplevel\`/f.ts"

printf "\n=== temp locations: inline scripts ===\n"
check allow "cd /tmp && python heredoc"     "$(cat <<'CMD'
cd /tmp/mavie-ci-deadlock && python3 - <<'EOF'
import re
s=open('ci-deadlock.html').read()
s=re.sub(r'a', 'b', s)
open('ci-deadlock.html','w').write(s)
EOF
CMD
)"
check allow "python open(/tmp literal, w)"  "python3 -c \"open('/tmp/x.json','w').write('x')\""
check allow "node writeFileSync(/tmp)"      "node -e \"require('fs').writeFileSync('/private/tmp/x.json','x')\""
check block "cd /tmp, python writes repo"   "cd /tmp/a && python3 -c \"open('/Users/me/repo/f.ts','w').write('x')\""
check block "python writes temp and repo"   "python3 -c \"open('/tmp/a.json','w').write('x'); open('src/b.ts','w').write('y')\""
check block "python open(var, w), no cd"    "python3 -c \"import sys;open(sys.argv[1],'w').write('x')\" /tmp/x.json"
check block "cd /tmp, python with \$f arg"  "cd /tmp/a && python3 - \"\$f\" <<'EOF'
open(__import__('sys').argv[1],'w').write('x')
EOF"

printf "\n=== edge cases ===\n"
check allow "empty command"                 ""
check allow "ls -lai (not sed/perl)"        "ls -lai somefile"

printf "\n%d passed, %d failed\n" "$pass" "$fail"
[ "$fail" -eq 0 ] || exit 1
