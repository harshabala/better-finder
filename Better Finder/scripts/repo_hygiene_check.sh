#!/bin/bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT_DIR"

offenders=()

while IFS= read -r -d '' file; do
  case "$file" in
    .DS_Store|*/.DS_Store|*/.build/*|DerivedData/*|*.app/*|*.dmg|*.dSYM/*|*.xctest/*|*.xcresult/*)
      offenders+=("$file")
      ;;
  esac
done < <(git ls-files -z)

if [[ ${#offenders[@]} -eq 0 ]]; then
  echo "Repo hygiene check passed."
  exit 0
fi

echo "Tracked generated artifacts detected: ${#offenders[@]}"

preview_limit=40
for ((i = 0; i < ${#offenders[@]} && i < preview_limit; i++)); do
  echo " - ${offenders[$i]}"
done

if [[ ${#offenders[@]} -gt $preview_limit ]]; then
  remaining=$((${#offenders[@]} - preview_limit))
  echo " ... and ${remaining} more"
fi

cat <<'EOF'

Why this fails:
- Generated output is still tracked in git.
- This creates noisy diffs, brittle builds, and accidental artifact commits.

Recommended cleanup:
1. Remove tracked generated files from the index without deleting local files:
   git rm -r --cached -- .DS_Store 'Better Finder/.DS_Store' 'Better Finder/.build' 'Better Finder/Better Finder.app' 'Better Finder/Better Finder 2.app' 'Better Finder/Better Finder 3.app' 'Better Finder/BetterFinder_Installer.dmg'
2. Keep the repo outside synced folders like iCloud Drive / Documents when possible.
3. Re-run: ./Better\ Finder/scripts/repo_hygiene_check.sh
EOF

exit 1
