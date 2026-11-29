---
name: puter-cli-login
description: >-
  Install, patch, and log in to Puter CLI (puter-sh from @heyputer/shell or
  puter-cli) on a headless or remote Linux machine by printing the browser auth
  URL and replaying the loopback redirect callback locally. Use whenever the
  user wants to log in to Puter CLI, authenticate puter-sh without a local
  browser, or deploy sites to *.puter.site from a headless/remote environment.
---

# puter-cli-login

Authenticate with Puter CLI (`puter-sh`) on a headless/remote machine where
`puter-sh login` cannot open a local browser directly.

## Why Patching Is Needed

By default, `puter-sh login` calls `getAuthToken()` in
`@heyputer/puter.js/src/init.cjs`, which:
1. Starts an ephemeral HTTP callback server on `127.0.0.1:<random_port>`.
2. Calls `open.default(signIn.href)` to launch a local browser — failing or
   hanging silently on headless machines without printing the URL.
3. Times out after 60 seconds (`TIMEOUT_MS = 60000` in `ProfileModule.js`).

Patching `init.cjs` to print `PUTER_LOGIN_URL=...` and extending the timeout to
5 minutes lets a user on any machine complete sign-in and paste back the
redirected loopback URL.

## Workflow

### 1. Install `puter-sh` (if missing)

Check if `puter-sh` is available; if not, install `@heyputer/shell` (the
successor to `puter-cli`):

```bash
which puter-sh || npm install -g @heyputer/shell
```

### 2. Patch `puter-sh` for Headless URL Printing

Run the bundled idempotent patch script:

```bash
bash ~/.gemini/config/skills/puter-cli-login/scripts/patch-puter-login.sh
```

This script:
- Symlinks `puter-sh` into `~/.local/bin/puter-sh` if not already on `$PATH`.
- Patches `@heyputer/puter.js/src/init.cjs` to print
  `PUTER_LOGIN_URL=<url>` instead of calling `open.default(signIn.href)`.
- Bumps `TIMEOUT_MS` in `src/modules/ProfileModule.js` from `60000` to `300000`
  (5 minutes).

### 3. Start `puter-sh login` in the Background

Run `puter-sh login` asynchronously (with a short wait, e.g., `WaitMsBeforeAsync: 5000`), then read its task log to extract the printed line:

```text
PUTER_LOGIN_URL=https://puter.com/?action=authme&redirectURL=http%3A%2F%2F127.0.0.1%3A<PORT>%2F%3Fstate%3D<STATE>
```

### 4. Send the URL to the User

Give the user the bare clickable URL and tell them:
- If their browser is on the same machine, login completes automatically.
- If they are on a remote machine, after signing in their browser will redirect
  to `http://127.0.0.1:<PORT>/?state=<STATE>&token=<TOKEN>` and show a
  connection error — ask them to copy-paste that full redirected URL from the
  address bar back to you.

### 5. Replay the Callback Locally

When the user replies with the redirected `http://127.0.0.1:<PORT>/?state=...&token=...` URL, send it to the running local listener:

```bash
curl -sS -o /dev/null -w "HTTP %{http_code}\n" "<REDIRECTED_URL>"
```

Expect `HTTP 200`, after which the background `puter-sh login` task prints:
`✔ Successfully logged in as <username>!` and saves the profile.

> If the 5-minute listener already timed out before the user pasted the URL,
> start a fresh `puter-sh login` and repeat from Step 3.

### 6. Verify & Deploy (Optional)

Verify the saved session:

```bash
puter-sh sites
```

To deploy a static site without uploading `.git`, stage only the web assets in
a clean temporary directory and deploy to the target subdomain:

```bash
puter-sh site deploy "<clean_staging_dir>" "<subdomain>"
```

## Security

- **Never commit, save to notes, or echo auth tokens** in git repos or
  persistent markdown files.
