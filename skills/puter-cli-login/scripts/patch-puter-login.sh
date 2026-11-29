#!/usr/bin/env bash
set -euo pipefail

# Ensure puter-sh is symlinked into ~/.local/bin if installed under npm global prefix
NPM_BIN="$(npm prefix -g)/bin"
if [ -x "$NPM_BIN/puter-sh" ] && ! command -v puter-sh >/dev/null 2>&1; then
  mkdir -p "$HOME/.local/bin"
  ln -sf "$NPM_BIN/puter-sh" "$HOME/.local/bin/puter-sh"
  echo "Symlinked $NPM_BIN/puter-sh -> $HOME/.local/bin/puter-sh"
fi

NPM_ROOT="$(npm root -g)"
PKG_DIR=""
for candidate in "$NPM_ROOT/@heyputer/shell" "$NPM_ROOT/puter-cli"; do
  if [ -d "$candidate" ]; then
    PKG_DIR="$candidate"
    break
  fi
done

if [ -z "$PKG_DIR" ]; then
  echo "Error: Neither @heyputer/shell nor puter-cli found in $NPM_ROOT" >&2
  echo "Install first with: npm install -g @heyputer/shell" >&2
  exit 1
fi

echo "Found Puter CLI package at: $PKG_DIR"

node - "$PKG_DIR" <<'EOF'
const fs = require('node:fs');
const path = require('node:path');

const pkgDir = process.argv[2];

// 1. Patch @heyputer/puter.js/src/init.cjs to print PUTER_LOGIN_URL instead of opening browser
const initCandidates = [
  path.join(pkgDir, 'node_modules/@heyputer/puter.js/src/init.cjs'),
  path.resolve(pkgDir, '../@heyputer/puter.js/src/init.cjs'),
];
const initPath = initCandidates.find((p) => fs.existsSync(p));
if (!initPath) {
  console.error('Could not find @heyputer/puter.js/src/init.cjs');
  process.exit(1);
}

let initSrc = fs.readFileSync(initPath, 'utf8');
if (initSrc.includes('PUTER_LOGIN_URL=')) {
  console.log('init.cjs already patched:', initPath);
} else {
  const openBlock = /Promise\.resolve\(open\.default\(signIn\.href\)\)\.catch\(error => \{\s*server\.close\(\);\s*reject\(error\);\s*\}\);/;
  if (!openBlock.test(initSrc)) {
    console.error('Unexpected init.cjs format — please patch manually:', initPath);
    process.exit(1);
  }
  initSrc = initSrc.replace(
    openBlock,
    "console.log('\\nPUTER_LOGIN_URL=' + signIn.href + '\\n');"
  );
  fs.writeFileSync(initPath, initSrc, 'utf8');
  console.log('Patched init.cjs to print PUTER_LOGIN_URL:', initPath);
}

// 2. Bump browserLogin TIMEOUT_MS from 60000 to 300000 (5 minutes)
const profilePath = path.join(pkgDir, 'src/modules/ProfileModule.js');
if (fs.existsSync(profilePath)) {
  let profileSrc = fs.readFileSync(profilePath, 'utf8');
  if (profileSrc.includes('const TIMEOUT_MS = 60000;')) {
    profileSrc = profileSrc.replace(
      'const TIMEOUT_MS = 60000;',
      'const TIMEOUT_MS = 300000;'
    );
    fs.writeFileSync(profilePath, profileSrc, 'utf8');
    console.log('Bumped login timeout to 5 minutes in:', profilePath);
  } else {
    console.log('ProfileModule.js timeout already updated or customized:', profilePath);
  }
}
EOF
