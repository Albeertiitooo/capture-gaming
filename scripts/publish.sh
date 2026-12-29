#!/bin/bash
# Default to private. Require explicit public publishing after a visibility change.
set -euo pipefail
cd "$(dirname "$0")/.."
owner=Albeertiitooo
repo="$owner/capture-gaming"
remote="https://github.com/$repo.git"
export GH_HOST=github.com
unset GH_REPO
die(){ echo "$*" >&2; exit 1; }
[[ "$(gh api user --jq .login)" == "$owner" ]] || die "Unexpected GitHub account."
[[ "$(git branch --show-current)" == main ]] || die "Switch to main first."
[[ -z "$(git status --porcelain)" ]] || die "Commit all changes first."
version=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Info.plist)
tag="v$version"
zip="CaptureGaming-$version.zip"
[[ -s "docs/$tag.md" ]] || die "Missing release notes."
[[ "$(git remote get-url origin)" == "$remote" && "$(git remote get-url --push origin)" == "$remote" ]] || die "Unexpected origin."
expected=private
if [[ "${1:-}" == --public ]]; then expected=public; shift; fi
visibility_check(){
    [[ "$(gh api "repos/$repo" --jq '.full_name + ":" + .visibility')" == "$repo:$expected" ]] || die "Repository visibility does not match the requested release. Stopping."
}
visibility_check
if [[ "${1:-}" != --prepared ]]; then ./scripts/package.sh; fi
(cd dist; shasum -a 256 -c "$zip.sha256")
if ! git rev-parse --verify "refs/tags/$tag" >/dev/null 2>&1; then
    git tag -a "$tag" -m "Capture Gaming $version"
fi
[[ "$(git rev-parse "$tag^{commit}")" == "$(git rev-parse HEAD)" ]] || die "Version already points to a different commit."
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
cp "dist/$zip" "$stage/CaptureGaming.zip"
cp "docs/$tag.md" "$stage/notes.md"
printf '\nSHA-256 `%s`\n' "$(awk '{print $1}' "dist/$zip.sha256")" >> "$stage/notes.md"
visibility_check
git -c credential.helper= -c "credential.helper=!gh auth git-credential" push --atomic -u origin main "refs/tags/$tag"
visibility_check
gh release create "$tag" --repo "$repo" --verify-tag --title "Capture Gaming $version · Apple Silicon beta" --notes-file "$stage/notes.md" --latest "$stage/CaptureGaming.zip"
gh release view "$tag" --repo "$repo" --json url,assets --jq '.url, .assets[].name'
