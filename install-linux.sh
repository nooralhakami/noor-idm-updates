#!/usr/bin/env bash
# NOOR IDM Linux (Headless VPS / CLI / MCP) Installer
set -euo pipefail

PREFIX="${HOME}/.local/bin"
VERSION="latest"
FROM_LOCAL=""
FROM_SOURCE=0
NO_SERVICE=0
NO_AI=0
NO_DEPS=0

while [ $# -gt 0 ]; do
  case "$1" in
    --prefix) PREFIX="${2:?missing --prefix value}"; shift 2 ;;
    --version) VERSION="${2:?missing --version value}"; shift 2 ;;
    --from-local) FROM_LOCAL="${2:?missing --from-local path}"; shift 2 ;;
    --from-source) FROM_SOURCE=1; shift ;;
    --no-service) NO_SERVICE=1; shift ;;
    --no-ai) NO_AI=1; shift ;;
    --no-deps) NO_DEPS=1; shift ;;
    -h|--help)
      echo "Usage: install-linux.sh [--prefix DIR] [--version TAG|latest] [--from-local BIN] [--from-source] [--no-service] [--no-ai] [--no-deps]"
      exit 0
      ;;
    *) echo "Unknown option: $1" >&2; exit 1 ;;
  esac
done

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." 2>/dev/null && pwd || echo "")"
ARCH_RAW="$(uname -m)"
case "$ARCH_RAW" in
  x86_64|amd64) ARCH="x86_64"; YTDLP_ASSET="yt-dlp_linux" ;;
  aarch64|arm64) ARCH="aarch64"; YTDLP_ASSET="yt-dlp_linux_aarch64" ;;
  *) echo "Unsupported architecture: $ARCH_RAW" >&2; exit 1 ;;
esac

mkdir -p "$PREFIX"
BIN_DEST="${PREFIX}/noor-idm"

if [ -n "$FROM_LOCAL" ]; then
  echo "== Installing local binary: $FROM_LOCAL -> $BIN_DEST =="
  cp "$FROM_LOCAL" "$BIN_DEST"
  chmod +x "$BIN_DEST"
elif [ "$FROM_SOURCE" -eq 1 ]; then
  echo "== Building NOOR IDM headless from source =="
  command -v cargo >/dev/null 2>&1 || { echo "Error: cargo not found. Install Rust first: https://rustup.rs" >&2; exit 1; }
  if [ ! -f "${REPO_ROOT}/src-tauri/Cargo.toml" ]; then
    echo "Error: src-tauri/Cargo.toml not found relative to installer." >&2; exit 1
  fi
  cargo build --release --no-default-features --manifest-path "${REPO_ROOT}/src-tauri/Cargo.toml"
  cp "${REPO_ROOT}/src-tauri/target/release/noor-idm" "$BIN_DEST"
  chmod +x "$BIN_DEST"
elif [ -f "${SCRIPT_DIR}/noor-idm" ]; then
  echo "== Installing bundled binary -> $BIN_DEST =="
  cp "${SCRIPT_DIR}/noor-idm" "$BIN_DEST"
  chmod +x "$BIN_DEST"
else
  TAR_NAME="noor-idm-linux-${ARCH}-headless.tar.gz"
  if [ "$VERSION" = "latest" ]; then
    DL_URL="https://github.com/nooralhakami/noor-idm-updates/releases/latest/download/${TAR_NAME}"
  else
    DL_URL="https://github.com/nooralhakami/noor-idm-updates/releases/download/${VERSION}/${TAR_NAME}"
  fi
  TMP_DIR="$(mktemp -d)"
  trap 'rm -rf "$TMP_DIR"' EXIT
  echo "== Downloading $DL_URL =="
  curl -fsSL "$DL_URL" -o "${TMP_DIR}/${TAR_NAME}"
  tar -xzf "${TMP_DIR}/${TAR_NAME}" -C "$TMP_DIR"
  FOUND_BIN="$(find "$TMP_DIR" -type f -name noor-idm | head -n 1)"
  [ -n "$FOUND_BIN" ] || { echo "Error: noor-idm binary not found in archive." >&2; exit 1; }
  cp "$FOUND_BIN" "$BIN_DEST"
  chmod +x "$BIN_DEST"
fi

if [ "$NO_DEPS" -eq 0 ]; then
  export PATH="${PREFIX}:${PATH}"
  if ! command -v yt-dlp >/dev/null 2>&1; then
    echo "== Installing yt-dlp (${YTDLP_ASSET}) -> ${PREFIX}/yt-dlp =="
    curl -fsSL "https://github.com/yt-dlp/yt-dlp/releases/latest/download/${YTDLP_ASSET}" -o "${PREFIX}/yt-dlp"
    chmod +x "${PREFIX}/yt-dlp"
  else
    echo "yt-dlp found: $(command -v yt-dlp)"
  fi

  if ! command -v ffmpeg >/dev/null 2>&1; then
    echo "== Installing ffmpeg =="
    SUDO=""
    [ "$(id -u)" -ne 0 ] && command -v sudo >/dev/null 2>&1 && SUDO="sudo"
    if command -v apt-get >/dev/null 2>&1 && { [ "$(id -u)" -eq 0 ] || [ -n "$SUDO" ]; }; then
      $SUDO apt-get update -qq && $SUDO apt-get install -y ffmpeg
    elif command -v dnf >/dev/null 2>&1 && { [ "$(id -u)" -eq 0 ] || [ -n "$SUDO" ]; }; then
      $SUDO dnf install -y ffmpeg
    elif command -v pacman >/dev/null 2>&1 && { [ "$(id -u)" -eq 0 ] || [ -n "$SUDO" ]; }; then
      $SUDO pacman -Sy --noconfirm ffmpeg
    elif command -v apk >/dev/null 2>&1 && { [ "$(id -u)" -eq 0 ] || [ -n "$SUDO" ]; }; then
      $SUDO apk add --no-cache ffmpeg
    else
      echo "Note: please install ffmpeg manually (e.g. sudo apt-get install -y ffmpeg)."
    fi
  else
    echo "ffmpeg found: $(command -v ffmpeg)"
  fi
fi

if [ "$NO_SERVICE" -eq 0 ]; then
  if command -v systemctl >/dev/null 2>&1 && systemctl --user status >/dev/null 2>&1; then
    UNIT_DIR="${HOME}/.config/systemd/user"
    mkdir -p "$UNIT_DIR"
    cat > "${UNIT_DIR}/noor-idm.service" <<EOF
[Unit]
Description=NOOR IDM Headless Download & Media Engine
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
ExecStart=${BIN_DEST} --daemon
Restart=on-failure
RestartSec=5
NoNewPrivileges=true
PrivateTmp=true
Environment=PATH=${PREFIX}:/usr/local/bin:/usr/bin:/bin

[Install]
WantedBy=default.target
EOF
    systemctl --user daemon-reload
    systemctl --user enable --now noor-idm.service
    echo "Systemd user service enabled: noor-idm.service"
  else
    echo "Note: systemd user session not active. Run manually with: ${BIN_DEST} --daemon &"
    echo "Or install packaging/linux/noor-idm.service into /etc/systemd/system/."
  fi
fi

if [ "$NO_AI" -eq 0 ]; then
  echo "== Connecting installed AI MCP clients =="
  "$BIN_DEST" ai-connect --all || true
  SKILL_SRC=""
  for cand in "${SCRIPT_DIR}/SKILL.md" "${REPO_ROOT}/ai-plugins/skill/SKILL.md"; do
    if [ -f "$cand" ]; then SKILL_SRC="$cand"; break; fi
  done
  if [ -n "$SKILL_SRC" ]; then
    for agent_dir in "${HOME}/.claude" "${HOME}/.gemini" "${HOME}/.codex" "${HOME}/.config/opencode"; do
      if [ -d "$agent_dir" ]; then
        mkdir -p "${agent_dir}/skills/noor-idm"
        cp "$SKILL_SRC" "${agent_dir}/skills/noor-idm/SKILL.md"
      fi
    done
  fi
fi

echo "== Verifying installation =="
"$BIN_DEST" --mcp --self-test
"$BIN_DEST" status || true
echo ""
echo "Done! Add ${PREFIX} to your PATH if not already present."
