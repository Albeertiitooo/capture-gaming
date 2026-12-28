#!/bin/bash
# Publish only the configured personal private repository. No force pushes.
set -euo pipefail
cd "$(dirname "$0")/.."
owner=Albeertiitooo
repo="$owner/capture-gaming"
remote="https://github.com/$repo.git"
export GH_HOST=github.com
unset GH_REPO
die(){ echo "$*" >&2; exit 1; }
[[ "$(gh api user --jq .login)" == "$owner" ]] || die "Revisa la cuenta de GitHub."
[[ "$(git branch --show-current)" == main ]] || die "Cambia a main."
[[ -z "$(git status --porcelain)" ]] || die "Hay archivos sin confirmar."
version=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Info.plist)
tag="v$version"
zip="CaptureGaming-$version.zip"
[[ -s "docs/$tag.md" ]] || die "Faltan las notas de versión."
if git remote get-url origin >/dev/null 2>&1; then
    [[ "$(git remote get-url origin)" == "$remote" && "$(git remote get-url --push origin)" == "$remote" ]] || die "Origen inesperado."
else
    [[ "${1:-}" == "--create" ]] || die "Primera publicación pendiente."
    gh repo create "$repo" --private --description "Capture Gaming · Xbox Remote Play, HDMI USB y vídeo Metal para Apple Silicon"
    git remote add origin "$remote"
fi
private_check(){
    [[ "$(gh api "repos/$repo" --jq '.full_name + ":" + .visibility')" == "$repo:private" ]] || die "No se ha podido validar la privacidad. Publicación detenida."
}
private_check
if ! git rev-parse --verify "refs/tags/$tag" >/dev/null 2>&1; then
    git tag -a "$tag" -m "Capture Gaming $version"
fi
[[ "$(git rev-parse "$tag^{commit}")" == "$(git rev-parse HEAD)" ]] || die "La versión ya está asociada a otro commit."
if [[ "${2:-}" != --prepared ]]; then ./scripts/package.sh; fi
(cd dist; shasum -a 256 -c "$zip.sha256")
private_check
git -c credential.helper= -c "credential.helper=!gh auth git-credential" push --atomic -u origin main "refs/tags/$tag"
private_check
gh release create "$tag" --repo "$repo" --verify-tag --title "Capture Gaming $version · Beta para Apple Silicon" --notes-file "docs/$tag.md" --latest "dist/$zip" "dist/$zip.sha256"
gh release view "$tag" --repo "$repo" --json url,assets --jq '.url, .assets[].name'
