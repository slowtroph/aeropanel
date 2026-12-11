#!/bin/zsh
# Publishes a release: updates compat.json and CHANGELOG.md, builds, commits, tags, pushes
# and creates the GitHub release. The Homebrew tap picks it up on its own.
#
#   scripts/release.sh [--version X.Y.Z] [--aerospace VERSION] [--note TEXT]... [--trailer TEXT]... [--dry-run]
#
#   --version    release number; default: the patch number of compat.json plus one
#   --aerospace  newest AeroSpace version the release was checked with (scripts/check-cli.sh runs against it)
#   --note       a line for the changelog (repeatable)
#   --trailer    a trailer for the release commit, e.g. "Co-Authored-By: …" (repeatable)
#   --dry-run    build and show the changes, then undo them; nothing is committed or pushed
set -euo pipefail
cd "${0:A:h}/.."

VERSION=""
AERO=""
DRY=0
notes=()
trailers=()
while (( $# )); do
  case $1 in
    --version) VERSION=$2; shift ;;
    --aerospace) AERO=$2; shift ;;
    --note) notes+=("$2"); shift ;;
    --trailer) trailers+=(--trailer "$2"); shift ;;
    --dry-run) DRY=1 ;;
    -h|--help) sed -n '2,12p' "$0"; exit 0 ;;
    *) echo "Unknown option: $1" >&2; exit 2 ;;
  esac
  shift
done

[[ -z $(git status --porcelain) ]] || { echo "The working tree has uncommitted changes." >&2; exit 1; }
[[ $(git rev-parse --abbrev-ref HEAD) == main ]] || { echo "Releases are made from main." >&2; exit 1; }
git pull --quiet --ff-only

CURRENT=$(plutil -extract aeropanel raw -o - compat.json)
if [[ -z $VERSION ]]; then
  parts=(${(s:.:)CURRENT})
  VERSION="${parts[1]}.${parts[2]}.$(( parts[3] + 1 ))"
fi
git rev-parse -q --verify "refs/tags/v$VERSION" >/dev/null && { echo "Tag v$VERSION exists already." >&2; exit 1; }

python3 - "$VERSION" "$AERO" "${notes[@]}" <<'EOF'
import datetime, json, pathlib, sys
version, aero, *notes = sys.argv[1:]
p = pathlib.Path("compat.json")
c = json.loads(p.read_text())
c["aeropanel"] = version
if aero:
    c["checkedWith"] = aero
p.write_text(json.dumps(c, indent=2) + "\n")
lines = [n if n.startswith("- ") else f"- {n}" for n in notes if n.strip()]
if aero:
    lines.append(f"- Checked with AeroSpace {aero}.")
if not lines:
    lines = ["- Maintenance release."]
entry = f"## {version} – {datetime.date.today().isoformat()}\n\n" + "\n".join(lines) + "\n\n"
ch = pathlib.Path("CHANGELOG.md")
s = ch.read_text()
head = "# Changelog\n\n"
assert s.startswith(head), "CHANGELOG.md must start with '# Changelog'"
ch.write_text(head + entry + s[len(head):])
EOF

CHECKED=$(plutil -extract checkedWith raw -o - compat.json)
./build.sh --universal
if command -v aerospace >/dev/null; then
  scripts/check-cli.sh "$(command -v aerospace)"
fi

if (( DRY )); then
  git --no-pager diff
  git checkout -- compat.json CHANGELOG.md
  echo "Dry run: nothing committed. Would release $VERSION (checked with AeroSpace $CHECKED)."
  exit 0
fi

git commit -q -am "Release $VERSION" "${trailers[@]}"
git tag -a "v$VERSION" -m "AeroPanel $VERSION"
git push -q origin main "v$VERSION"

notes_file=$(mktemp)
python3 - "$VERSION" > "$notes_file" <<'EOF'
import pathlib, re, sys
version = sys.argv[1]
s = pathlib.Path("CHANGELOG.md").read_text()
m = re.search(rf"^## {re.escape(version)} .*?\n\n(.*?)(?=^## |\Z)", s, re.S | re.M)
print(m.group(1).strip() if m else "")
print()
print("Install or update with Homebrew:")
print()
print("```sh")
print("brew tap slowtroph/tap && brew trust slowtroph/tap   # once")
print("brew install aeropanel                              # or: brew upgrade aeropanel")
print("```")
print()
print("Or build from source, see the README.")
EOF
gh release create "v$VERSION" --title "AeroPanel $VERSION · checked with AeroSpace $CHECKED" --notes-file "$notes_file"
rm -f "$notes_file"
echo "Released AeroPanel $VERSION (checked with AeroSpace $CHECKED)."
