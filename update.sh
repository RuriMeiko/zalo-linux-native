#!/bin/bash
# One command to install Zalo on a new Linux machine, or update an existing
# installation from the project's GitHub repository.
#
#   curl -fsSL https://raw.githubusercontent.com/RuriMeiko/zalo-linux-native/main/update.sh | bash
#
# or, from a checkout:
#
#   bash update.sh              # install, or update to the newest main
#   bash update.sh --check      # only report whether an update exists
#   bash update.sh --rollback   # undo the last update
#   bash update.sh --ref NAME   # use a branch or tag other than main
#
# This is a thin wrapper: all payload work is done by the verified scripts in
# the repository (scripts/update-native.mjs for updates, install.sh for a first
# install). The repository is trusted as code, exactly like a git clone.
set -euo pipefail

ZALO_REMOTE='https://github.com/RuriMeiko/zalo-linux-native.git'
ZALO_REPO_DIR="$HOME/zalo-linux-native"
ZALO_INSTALL_DIR="$HOME/.local/share/zalo"
ZALO_REF='main'

MODE='update'
while [[ $# -gt 0 ]]; do
    case "$1" in
        --check) MODE='check'; shift ;;
        --rollback) MODE='rollback'; shift ;;
        --ref)
            [[ $# -ge 2 ]] || { echo 'ERROR: --ref needs a branch or tag name.' >&2; exit 2; }
            ZALO_REF="$2"; shift 2 ;;
        -h|--help)
            sed -n '2,17p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
            exit 0 ;;
        *) echo "ERROR: unknown option '$1' (try --help)." >&2; exit 2 ;;
    esac
done

die() { echo "ERROR: $*" >&2; exit 1; }
step() { printf '\n>>> %s\n' "$*"; }

# --- prerequisites --------------------------------------------------------
[[ "$(uname -s)" == 'Linux' && "$(uname -m)" == 'x86_64' ]] || \
    die 'Zalo currently supports Linux x86_64 only.'
node_ok() {
    command -v node >/dev/null 2>&1 || return 1
    local major
    major="$(node -p 'Number(process.versions.node.split(".")[0])' 2>/dev/null)" || return 1
    (( major >= 18 && major <= 22 ))
}
# Zalo needs Node 18-22. If the default node is missing or too new, use an
# nvm-installed one, or fetch the official Node 22 into a private directory so
# a single command works on any machine without touching the system node.
ensure_node() {
    node_ok && return 0
    # Scan the usual places for an already-installed Node 18-22 before downloading.
    local cand major dir
    local -a cands=()
    # Every node on PATH (the first one may be too new while another is fine).
    while IFS= read -r cand; do cands+=("$cand"); done < <(type -aP node nodejs 2>/dev/null | awk '!seen[$0]++')
    for cand in "$HOME"/.nvm/versions/node/*/bin/node \
                "$HOME"/.local/share/fnm/node-versions/*/installation/bin/node \
                "$HOME"/.fnm/node-versions/*/installation/bin/node \
                "$HOME"/.volta/tools/image/node/*/bin/node \
                "$HOME"/.asdf/installs/nodejs/*/bin/node \
                "$HOME"/.local/share/mise/installs/node/*/bin/node \
                "$HOME"/n/bin/node /usr/local/n/versions/node/*/bin/node \
                "$HOME"/.local/share/zalo-node/*/bin/node \
                /usr/local/bin/node /usr/lib/nodejs/*/bin/node /opt/node*/bin/node \
                /usr/local/lib/nodejs/*/bin/node /snap/node/current/bin/node; do
        cands+=("$cand")
    done
    for cand in "${cands[@]}"; do
        [[ -x "$cand" ]] || continue
        major="$("$cand" -p 'Number(process.versions.node.split(".")[0])' 2>/dev/null)" || continue
        if (( major >= 18 && major <= 22 )); then
            PATH="$(dirname -- "$cand"):$PATH"
            node_ok && { echo "Using existing Node.js $("$cand" --version) at $cand"; return 0; }
        fi
    done
    step 'Node.js 18-22 not found; downloading Node.js 22 (official build, checksum verified)'
    command -v curl >/dev/null 2>&1 && command -v tar >/dev/null 2>&1 && command -v sha256sum >/dev/null 2>&1 || \
        die 'curl, tar and sha256sum are needed to fetch Node.js.'
    local base='https://nodejs.org/dist/latest-v22.x' sums line file want tmp
    sums="$(curl -fsSL "$base/SHASUMS256.txt")" || die 'Could not download the Node.js checksum list.'
    line="$(printf '%s\n' "$sums" | grep -E ' node-v22\.[0-9.]+-linux-x64\.tar\.xz$' | head -n1)"
    [[ -n "$line" ]] || die 'No Node.js 22 linux-x64 build found in the checksum list.'
    want="${line%% *}"; file="${line##* }"
    tmp="$(mktemp -d)"
    curl -fsSL "$base/$file" -o "$tmp/$file" || die 'Node.js download failed.'
    [[ "$(sha256sum "$tmp/$file" | cut -d' ' -f1)" == "$want" ]] || die 'Node.js checksum mismatch; aborting.'
    mkdir -p "$HOME/.local/share/zalo-node"
    tar -xJf "$tmp/$file" -C "$HOME/.local/share/zalo-node" || die 'Could not unpack Node.js.'
    rm -rf "$tmp"
    PATH="$HOME/.local/share/zalo-node/${file%.tar.xz}/bin:$PATH"
    node_ok || die 'The downloaded Node.js does not run on this machine.'
}
ensure_node
command -v git >/dev/null 2>&1 || die 'git is required.'

# --- locate or fetch the project checkout --------------------------------
# The checkout is the source of truth: the installed payload is a verified copy
# of one commit, and updates are produced from this checkout.
cd -- "$HOME"
if [[ ! -d "$ZALO_REPO_DIR/.git" ]]; then
    step "Fetching the project into $ZALO_REPO_DIR"
    git clone --branch "$ZALO_REF" "$ZALO_REMOTE" "$ZALO_REPO_DIR"
else
    step "Updating $ZALO_REPO_DIR"
    git -C "$ZALO_REPO_DIR" fetch --quiet --prune origin "$ZALO_REF"
    # Never reset a tree that holds local work: this checkout may be somebody's
    # editing directory. A dirty tree is used as-is and only reported.
    if [[ -n "$(git -C "$ZALO_REPO_DIR" status --porcelain)" ]]; then
        echo "Note: $ZALO_REPO_DIR has local changes; using it as-is." >&2
    else
        git -C "$ZALO_REPO_DIR" checkout --quiet --detach "origin/$ZALO_REF"
    fi
fi
PROJECT_DIR="$ZALO_REPO_DIR"

# --- no installation yet: do a first install -----------------------------
if [[ ! -f "$ZALO_INSTALL_DIR/launch-installed.sh" ]]; then
    [[ "$MODE" == 'check' ]] && { echo 'Zalo is not installed; run without --check to install.'; exit 10; }
    [[ "$MODE" == 'rollback' ]] && die 'Zalo is not installed; there is nothing to roll back.'
    step 'No installation found; installing'
    exec bash "$PROJECT_DIR/install.sh"
fi

# --- already installed: update through the verified updater --------------
cd -- "$PROJECT_DIR"
UPDATER="$PROJECT_DIR/scripts/update-native.mjs"
[[ -f "$UPDATER" ]] || die "The project checkout is incomplete ($UPDATER missing)."

ARGS=(--app-dir "$ZALO_INSTALL_DIR" --repo "$ZALO_REMOTE" --ref "$ZALO_REF")
case "$MODE" in
    check)    step 'Checking for an update'; ARGS+=(--check) ;;
    rollback) step 'Rolling back the last update'; ARGS+=(--rollback) ;;
    update)   step 'Installing the newest version' ;;
esac

# update-native.mjs exit codes:
#   0  up to date / updated successfully
#  10  an update is available (--check only)
#   3  Zalo is running, close it first
#   2  usage error
#   1  failure
# Zalo cannot be replaced while it runs: close this installation's instance
# first (and reopen it afterwards) so one command is enough.
ZALO_WAS_RUNNING=0
if [[ "$MODE" != 'check' ]]; then
    for pid_dir in /proc/[0-9]*; do
        pid="${pid_dir#/proc/}"
        [[ "$(cat "$pid_dir/comm" 2>/dev/null)" == electron ]] || continue
        cmd="$(tr '\0' ' ' <"$pid_dir/cmdline" 2>/dev/null)" || continue
        [[ "$cmd" == *"--type="* || "$cmd" != *"$ZALO_INSTALL_DIR"* ]] && continue
        step 'Closing the running Zalo'
        ZALO_WAS_RUNNING=1
        kill "$pid" 2>/dev/null || true
    done
    for _ in $(seq 1 20); do
        pgrep -f "electron.*$ZALO_INSTALL_DIR" >/dev/null 2>&1 || break
        sleep 0.5
    done
fi
set +e
node "$UPDATER" "${ARGS[@]}"
CODE=$?
set -e
case "$CODE" in
    0)  [[ "$MODE" == 'update' ]] && echo 'Done.'
        if [[ "$ZALO_WAS_RUNNING" == 1 ]]; then
            step 'Reopening Zalo'
            (setsid nohup "$ZALO_INSTALL_DIR/launch-installed.sh" >/dev/null 2>&1 &)
        fi ;;
    10) echo 'An update is available. Run this command again without --check to install it.' ;;
    3)  echo 'Zalo is running. Quit it from the tray, then run this command again.' >&2 ;;
    *)  die "Update failed (exit $CODE). The previous installation was kept." ;;
esac
exit "$CODE"