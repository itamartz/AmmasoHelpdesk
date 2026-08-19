#!/usr/bin/env bash
# Idempotent Cloud Agent bootstrap for the AmmasoHelpdesk solution.
#
# IMPORTANT PLATFORM NOTE
#   AmmasoHelpdesk is a Windows-only .NET Framework 4.5 WPF desktop application
#   (WPF, COM/MSTSCLib Remote Desktop, System.DirectoryServices, System.Management,
#   System.Windows.Forms). WPF is not implemented on Linux (neither Mono nor
#   modern .NET), so the WPF projects cannot be built or run on a Linux Cloud
#   Agent. This script installs the best-available Linux toolchain (Mono + xbuild
#   + NuGet) so agents can restore packages, compile the non-WPF code, and perform
#   static analysis/editing. Fully building and running the desktop app requires
#   a Windows host with Visual Studio / MSBuild + .NET Framework 4.5.
set -euo pipefail

NUGET_DIR="/usr/local/lib/nuget"
NUGET_EXE="${NUGET_DIR}/nuget.exe"

log() { echo "[install] $*"; }

ensure_mono() {
  if command -v mono >/dev/null 2>&1 && command -v xbuild >/dev/null 2>&1 \
     && xbuild /version >/dev/null 2>&1; then
    log "Mono/xbuild already present: $(mono --version | head -1)"
    return 0
  fi

  log "Installing Mono toolchain (mono-complete)..."
  export DEBIAN_FRONTEND=noninteractive
  sudo apt-get -o Acquire::Retries=15 update -y || true

  # The package mirror can intermittently return HTTP 400 for individual .deb
  # files, leaving packages half-configured. Retry the install and repair the
  # dependency graph until mono-complete is fully configured and xbuild runs.
  for attempt in $(seq 1 15); do
    sudo apt-get -o Acquire::Retries=15 -o Acquire::http::Timeout=30 \
      -y --fix-missing install mono-complete || true
    sudo apt-get -o Acquire::Retries=15 -y --fix-broken install || true
    sudo dpkg --configure -a || true
    if command -v xbuild >/dev/null 2>&1 && xbuild /version >/dev/null 2>&1; then
      log "Mono ready after attempt ${attempt}: $(mono --version | head -1)"
      return 0
    fi
    log "Mono not ready yet (attempt ${attempt}); retrying..."
    sleep 3
  done

  echo "[install] ERROR: failed to install a working Mono toolchain." >&2
  return 1
}

ensure_nuget() {
  if [ ! -f "${NUGET_EXE}" ] || ! mono "${NUGET_EXE}" help >/dev/null 2>&1; then
    log "Downloading nuget.exe..."
    sudo mkdir -p "${NUGET_DIR}"
    sudo curl -fsSL -o "${NUGET_EXE}" \
      https://dist.nuget.org/win-x86-commandline/latest/nuget.exe
  fi
  log "NuGet ready: $(mono "${NUGET_EXE}" help 2>/dev/null | head -1)"
}

sync_certs() {
  # Populate Mono's trust store so NuGet can talk to api.nuget.org over TLS.
  sudo cert-sync /etc/ssl/certs/ca-certificates.crt >/dev/null 2>&1 || true
}

restore_packages() {
  local sln="/workspace/HelpDesk/HelpDesk.sln"
  if [ -f "${sln}" ]; then
    log "Restoring NuGet packages for HelpDesk.sln..."
    mono "${NUGET_EXE}" restore "${sln}" || \
      log "WARN: nuget restore reported issues (vendored packages may already be present)."
  else
    log "WARN: ${sln} not found; skipping restore."
  fi
}

ensure_mono
ensure_nuget
sync_certs
restore_packages

log "Bootstrap complete. Linux-buildable projects (e.g. ConsoleApplication1) can be"
log "built with: xbuild /p:Configuration=Debug <project>.csproj"
log "The WPF desktop app (AmmasoHelpdesk/HelpDesk) requires a Windows host."
