#!/usr/bin/env bash
set -euo pipefail

DOTFILES="$(cd "$(dirname "$0")" && pwd)"
OS="$(uname -s)"
ARCH="$(uname -m)"

info()  { printf "\033[1;34m▸ %s\033[0m\n" "$*"; }
warn()  { printf "\033[1;33m⚠ %s\033[0m\n" "$*"; }
error() { printf "\033[1;31m✗ %s\033[0m\n" "$*"; exit 1; }

# Helper: install binary from latest GitHub release tarball/zip
# Args: repo, url_pattern (grep -P), binary_name
install_github_bin() {
  local repo="$1" pattern="$2" cmd="$3"
  if command -v "$cmd" &>/dev/null; then return; fi
  info "Installing $cmd from $repo..."
  local url
  url=$(curl -sL "https://api.github.com/repos/$repo/releases/latest" \
    | grep -oP "\"browser_download_url\":\s*\"\\K[^\"]*${pattern}[^\"]*") || true
  if [ -z "$url" ]; then
    warn "Could not find release asset for $cmd — install manually"
    return
  fi
  local tmp
  tmp=$(mktemp -d)
  local archive="$tmp/archive"
  curl -sL "$url" -o "$archive"
  case "$url" in
    *.tar.gz|*.tgz) tar -xzf "$archive" -C "$tmp" ;;
    *.zip)          unzip -qo "$archive" -d "$tmp" ;;
    *.deb)          sudo dpkg -i "$archive"; rm -rf "$tmp"; return ;;
  esac
  # Find the binary and install to /usr/local/bin
  local bin
  bin=$(find "$tmp" -name "$cmd" -type f -perm -111 | head -1)
  if [ -z "$bin" ]; then
    bin=$(find "$tmp" -name "$cmd" -type f | head -1)
  fi
  if [ -n "$bin" ]; then
    sudo install -m 755 "$bin" /usr/local/bin/"$cmd"
  else
    warn "Could not find $cmd binary in archive — install manually"
  fi
  rm -rf "$tmp"
}

# ─── macOS ───────────────────────────────────────────
install_mac() {
  # Install Homebrew if missing
  if ! command -v brew &>/dev/null; then
    info "Installing Homebrew..."
    /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
    eval "$(/opt/homebrew/bin/brew shellenv)"
  fi

  info "Installing packages via Homebrew..."
  brew bundle install --file="$DOTFILES/Brewfile"

  # fzf key bindings
  "$(brew --prefix)/opt/fzf/install" --all --no-bash --no-fish --no-update-rc

  # iTerm2 Dynamic Profiles are personal (project paths, host aliases):
  # they live in the private companion repo — see setup_private.

  # SSH identity is provisioned separately by macos-ssh-vault.
  # Only show the hint if the vault hasn't already been deployed here.
  if [ ! -f "$HOME/.ssh/.ssh-vault-marker" ]; then
    echo ""
    warn "SSH identity (config + keys) is not yet provisioned on this machine."
    info "Next step — run macos-ssh-vault to deploy from your encrypted iCloud vault:"
    info "    git clone git@github.com:joon-aca/macos-ssh-vault.git ~/.macos-ssh-vault"
    info "    ~/.macos-ssh-vault/bootstrap ssh-canonical"
  fi
}

# ─── Linux ───────────────────────────────────────────
install_linux() {
  # Verify sudo access upfront so sub-scripts (starship, etc.) don't fail
  if ! sudo -n true 2>/dev/null; then
    info "This script needs sudo — authenticating now..."
    sudo -v
  fi

  info "Installing apt packages..."
  sudo apt-get update
  sudo apt-get install -y \
    zsh zsh-autosuggestions zsh-syntax-highlighting \
    bat ripgrep fd-find fzf \
    tmux btop htop \
    git gh neovim \
    jq shfmt tree watch pv nmap wget pipx \
    nodejs curl unzip

  # emacs-nox without recommends: otherwise it pulls in mailutils -> postfix,
  # whose interactive debconf prompt stalls the bootstrap
  sudo apt-get install -y --no-install-recommends emacs-nox

  # Symlink fd/bat naming quirks on Ubuntu
  mkdir -p "$HOME/.local/bin"
  [ ! -e "$HOME/.local/bin/bat" ] && ln -sf /usr/bin/batcat "$HOME/.local/bin/bat"
  [ ! -e "$HOME/.local/bin/fd" ]  && ln -sf /usr/bin/fdfind "$HOME/.local/bin/fd"

  # ── Tools not in apt ──

  # starship — download to temp dir, then sudo copy to /usr/local/bin
  # (the official installer's sudo prompt fails in non-TTY environments)
  if ! command -v starship &>/dev/null; then
    info "Installing starship..."
    local tmpbin
    tmpbin=$(mktemp -d)
    curl -sS https://starship.rs/install.sh | sh -s -- -y -b "$tmpbin"
    sudo install -m 755 "$tmpbin/starship" /usr/local/bin/starship
    rm -rf "$tmpbin"
  fi

  # eza (official apt repo)
  if ! command -v eza &>/dev/null; then
    info "Installing eza..."
    sudo mkdir -p /etc/apt/keyrings
    wget -qO- https://raw.githubusercontent.com/eza-community/eza/main/deb.asc | sudo gpg --dearmor -o /etc/apt/keyrings/gierens.gpg
    echo "deb [signed-by=/etc/apt/keyrings/gierens.gpg] http://deb.gierens.de stable main" | sudo tee /etc/apt/sources.list.d/gierens.list
    sudo chmod 644 /etc/apt/keyrings/gierens.gpg /etc/apt/sources.list.d/gierens.list
    sudo apt-get update && sudo apt-get install -y eza
  fi

  # Map arch for GitHub release assets
  local gh_arch
  case "$ARCH" in
    x86_64)  gh_arch="x86_64" ;;
    aarch64) gh_arch="aarch64" ;;
    *)       gh_arch="$ARCH" ;;
  esac

  # git-delta
  install_github_bin "dandavison/delta" "delta.*${gh_arch}-unknown-linux-gnu\\.tar\\.gz" "delta"

  # dust
  install_github_bin "bootandy/dust" "dust.*${gh_arch}-unknown-linux-gnu\\.tar\\.gz" "dust"

  # procs
  local procs_arch
  case "$ARCH" in
    x86_64)  procs_arch="x86_64-linux" ;;
    aarch64) procs_arch="aarch64-linux" ;;
    *)       procs_arch="$ARCH-linux" ;;
  esac
  install_github_bin "dalance/procs" "procs.*${procs_arch}\\.zip" "procs"

  # yq (not in Ubuntu default repos)
  local yq_arch
  case "$ARCH" in
    x86_64)  yq_arch="amd64" ;;
    aarch64) yq_arch="arm64" ;;
    *)       yq_arch="$ARCH" ;;
  esac
  if ! command -v yq &>/dev/null; then
    info "Installing yq..."
    local yq_url tmp
    yq_url="https://github.com/mikefarah/yq/releases/latest/download/yq_linux_${yq_arch}"
    
    tmp="$(mktemp)"
    curl -fsSL "$yq_url" -o "$tmp"
    sudo install -m 0755 "$tmp" /usr/local/bin/yq
    rm -f "$tmp"
  fi

  # zoxide
  if ! command -v zoxide &>/dev/null; then
    info "Installing zoxide..."
    curl -sSfL https://raw.githubusercontent.com/ajeetdsouza/zoxide/main/install.sh | sh
  fi


}

# ─── Per-machine git config (never written into the symlinked ~/.gitconfig) ──
write_git_local() {
  local file="$HOME/.config/git/config.local"
  if [ -f "$file" ]; then
    info "Git local config already present: $file"
    return
  fi
  mkdir -p "$HOME/.config/git"
  case "$OS" in
    Darwin)
      cat >"$file" <<'EOF'
# Per-machine git config. Not in the dotfiles repo.
[credential]
	helper =
	helper = osxkeychain
[credential "https://github.com"]
	helper =
	helper = !gh auth git-credential
[credential "https://gist.github.com"]
	helper =
	helper = !gh auth git-credential
EOF
      ;;
    Linux)
      cat >"$file" <<'EOF'
# Per-machine git config. Not in the dotfiles repo.
[credential]
	helper =
	helper = cache --timeout=28800
[credential "https://github.com"]
	helper =
	helper = !gh auth git-credential
[credential "https://gist.github.com"]
	helper =
	helper = !gh auth git-credential
EOF
      ;;
  esac
  info "Wrote $file"
}

# ─── Private companion repo (personal, not secret) ───
# Applied only when it's on disk. If it isn't, offer to clone it — but only on
# an interactive run, default No, so VMs and unattended installs never get it.
# A "no" is remembered; delete $PRIVATE_DECLINED to be asked again.
PRIVATE="$HOME/.mydotfiles-private"
PRIVATE_DECLINED="$HOME/.config/mydotfiles/private-declined"

offer_private_clone() {
  if [ -f "$PRIVATE_DECLINED" ]; then
    info "Private dotfiles: declined on this machine (rm $PRIVATE_DECLINED to be asked again)"
    return 1
  fi
  if [ ! -t 0 ] || [ ! -t 1 ]; then
    info "Private dotfiles: not cloned (non-interactive run)"
    return 1
  fi
  if ! command -v gh >/dev/null 2>&1; then
    info "Private dotfiles: not cloned (gh not installed)"
    return 1
  fi

  # Same owner as this public repo, so nothing personal is hardcoded here.
  local owner repo
  owner="$(git -C "$DOTFILES" remote get-url origin | sed -E 's#(git@github\.com:|https://github\.com/)([^/]+)/.*#\2#')"
  repo="$owner/$(basename "$PRIVATE" | sed 's/^\.//')"
  # Signed in = the *active* account has a token. Not `gh auth status`: that
  # fails if any stored account is stale, even when the active one works.
  local signed_in=1 sign_in_note=""
  gh auth token --hostname github.com >/dev/null 2>&1 || signed_in=0
  if [ "$signed_in" = 1 ]; then
    if ! gh repo view "$repo" >/dev/null 2>&1; then
      info "Private dotfiles: $repo not reachable with the active gh account (check: gh auth status)"
      return 1
    fi
  else
    # A fresh machine: brew/apt just installed gh, nobody has signed in yet.
    sign_in_note=" Signs in to GitHub first."
  fi

  local reply
  printf "\033[1;33m? Clone private dotfiles %s into %s? Personal machines only.%s [y/N] \033[0m" "$repo" "$PRIVATE" "$sign_in_note"
  read -r reply
  case "$reply" in
    [yY]|[yY][eE][sS])
      if [ "$signed_in" = 0 ]; then
        if ! gh auth login --hostname github.com; then
          warn "Private dotfiles: GitHub sign-in failed — re-run bootstrap.sh to try again"
          return 1
        fi
        if ! gh repo view "$repo" >/dev/null 2>&1; then
          warn "Private dotfiles: signed in, but this account can't see $repo — re-run bootstrap.sh after switching accounts (gh auth switch)"
          return 1
        fi
      fi
      gh repo clone "$repo" "$PRIVATE"
      ;;
    *)
      mkdir -p "$(dirname "$PRIVATE_DECLINED")"
      date >"$PRIVATE_DECLINED"
      info "Private dotfiles: skipped (remembered in $PRIVATE_DECLINED)"
      return 1
      ;;
  esac
}

setup_private() {
  if [ -d "$PRIVATE/.git" ] || offer_private_clone; then
    "$PRIVATE/install.sh"
  fi
}

# Install a global npm CLI into the user prefix. Never sudo.
install_npm_global() {
  local pkg="$1" bin="$2"
  if command -v "$bin" >/dev/null 2>&1; then
    return
  fi
  info "Installing $pkg..."
  npm install -g "$pkg"
}

# ─── Common installs (both platforms) ────────────────
install_common() {
  # Ensure ~/.local/bin is on PATH (Cursor CLI and user npm bins land here)
  if [ -d "$HOME/.local/bin" ]; then
    export PATH="$HOME/.local/bin:$PATH"
  fi

  # Cursor CLI (agent / cursor-agent). Official installer; skips shell-rc edits
  # when ~/.local/bin is already on PATH.
  if command -v agent >/dev/null 2>&1; then
    info "Cursor CLI already installed"
  else
    info "Installing Cursor CLI..."
    curl -fsS https://cursor.com/install | bash
  fi

  info "Installing AI CLI tools..."

  if ! command -v npm >/dev/null 2>&1; then
    warn "npm not found — skipping Claude Code and Codex"
    return
  fi

  local npm_prefix
  npm_prefix="$(npm config get prefix)"
  if [ ! -w "$npm_prefix" ] && [ ! -w "$npm_prefix/lib" ]; then
    warn "npm prefix $npm_prefix is not writable — skipping global npm installs"
    return
  fi

  install_npm_global "@anthropic-ai/claude-code" claude
  install_npm_global "@openai/codex" codex
  # Antigravity (agy) uses its own installer, not npm/brew.
  if ! command -v agy >/dev/null 2>&1; then
    info "Installing Antigravity CLI (agy)..."
    curl -fsSL https://antigravity.dev/install | bash
  fi
}

# ─── Home directory config setup ─────────────────────
setup_home() {
  # Symlink all configs
  info "Symlinking configs..."
  ln -sf "$DOTFILES/shell/.zshrc"           "$HOME/.zshrc"
  mkdir -p "$HOME/.zsh"
  ln -sf "$DOTFILES/shell/aliases.zsh"      "$HOME/.zsh/aliases.zsh"
  ln -sf "$DOTFILES/shell/functions.zsh"    "$HOME/.zsh/functions.zsh"
  ln -sf "$DOTFILES/git/.gitconfig"         "$HOME/.gitconfig"
  mkdir -p "$HOME/.config/git"
  ln -sf "$DOTFILES/git/gitignore_home"     "$HOME/.config/git/ignore"
  ln -sf "$DOTFILES/tmux/.tmux.conf"        "$HOME/.tmux.conf"
  ln -sf "$DOTFILES/emacs/.emacs"           "$HOME/.emacs"
  mkdir -p "$HOME/.config"
  ln -sf "$DOTFILES/starship/starship.toml" "$HOME/.config/starship.toml"
  ln -sf "$DOTFILES/shell/.bash_profile"    "$HOME/.bash_profile"
  ln -sf "$DOTFILES/shell/.bashrc"          "$HOME/.bashrc"

  # Set zsh as default shell
  if [[ "$SHELL" != */zsh ]]; then
    info "Setting zsh as default shell..."
    sudo chsh -s "$(which zsh)" "$(whoami)"
  fi

  write_git_local

  info "Done! Run 'exec zsh' or open a new terminal."
}

# ─── Main ────────────────────────────────────────────
setup_home

if [[ "${1:-}" != "--home-only" && "${1:-}" != "-h" ]]; then
  case "$OS" in
    Darwin) install_mac ;;
    Linux)  install_linux ;;
    *)      error "Unsupported OS: $OS" ;;
  esac
  # Package setup provides gh on fresh machines; only then offer the private repo.
  setup_private
  install_common
  "$DOTFILES/claude/install-claude.sh"
else
  # Keep home-only runs independent of package installation, as before.
  setup_private
  if command -v jq &>/dev/null; then
    "$DOTFILES/claude/install-claude.sh"
  else
    warn "jq not found — skipping Claude settings generation. Re-run claude/install-claude.sh after installing jq."
  fi
fi
