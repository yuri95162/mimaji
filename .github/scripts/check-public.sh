#!/usr/bin/env bash
# Run in a clean Linux AMD64 checkout. Never print matched credentials.
set -euo pipefail
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
if git ls-files | grep -Ei '(^|/)(access\.txt|vault\.json|\.env(\..*)?|inbox\.key|mail-grant\.sha256|signing\.properties|keystore\.properties|local\.properties)$|\.(p12|dpapi|keystore|pfx|key|jks|pem|mmj)$' >"$tmp/blocked"; then
  echo 'Sensitive filename in tracked files. Remove it before publishing.'
  exit 1
fi
curl --proto '=https' --proto-redir '=https' -fsSL --retry 3 https://github.com/gitleaks/gitleaks/releases/download/v8.24.3/gitleaks_8.24.3_linux_x64.tar.gz -o "$tmp/scanner.tgz"
echo "9991e0b2903da4c8f6122b5c3186448b927a5da4deef1fe45271c3793f4ee29c  $tmp/scanner.tgz" | sha256sum -c -
tar -xzf "$tmp/scanner.tgz" -C "$tmp" gitleaks
mkdir "$tmp/tree"
git archive HEAD | tar -xf - -C "$tmp/tree"
"$tmp/gitleaks" dir --redact=100 "$tmp/tree"
