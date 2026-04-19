#!/usr/bin/env bash
#
# Deployment script for stefan-jansen/machine-learning-for-trading
# Target: Ubuntu 24.04.3 LTS (Noble Numbat)
#
# Installs system prerequisites, TA-Lib from source, Miniconda,
# clones the repo, and creates the `ml4t` conda environment.
#
# Usage:
#   chmod +x deploy.sh
#   ./deploy.sh [install-dir]
#
# Default install-dir: $HOME/ml4t

set -Eeuo pipefail

# ---------- Configuration ---------------------------------------------------
INSTALL_DIR="${1:-$HOME/ml4t}"
REPO_URL="https://github.com/stefan-jansen/machine-learning-for-trading.git"
REPO_DIR="${INSTALL_DIR}/machine-learning-for-trading"

MINICONDA_DIR="${INSTALL_DIR}/miniconda3"
MINICONDA_INSTALLER_URL="https://repo.anaconda.com/miniconda/Miniconda3-latest-Linux-x86_64.sh"

TA_LIB_VERSION="0.4.0"
TA_LIB_URL="https://github.com/ta-lib/ta-lib/releases/download/v${TA_LIB_VERSION}/ta-lib-${TA_LIB_VERSION}-src.tar.gz"
TA_LIB_URL_FALLBACK="https://artiya4u.keybase.pub/TA-lib/ta-lib-${TA_LIB_VERSION}-src.tar.gz"

CONDA_ENV_NAME="ml4t"
PYTHON_VERSION="3.10"

# ---------- Logging ---------------------------------------------------------
log()   { printf '\033[1;34m[ml4t]\033[0m %s\n' "$*"; }
warn()  { printf '\033[1;33m[ml4t WARN]\033[0m %s\n' "$*" >&2; }
err()   { printf '\033[1;31m[ml4t ERR]\033[0m %s\n' "$*" >&2; }
die()   { err "$*"; exit 1; }

on_err() {
    err "Deployment failed at line $1"
    err "Re-run this script after resolving the issue; completed steps are idempotent."
}
trap 'on_err $LINENO' ERR

# ---------- Pre-flight checks ----------------------------------------------
require_cmd() { command -v "$1" >/dev/null 2>&1 || die "Required command missing: $1"; }

check_os() {
    [[ -f /etc/os-release ]] || die "Cannot determine OS (missing /etc/os-release)"
    # shellcheck disable=SC1091
    . /etc/os-release
    [[ "${ID:-}" == "ubuntu" ]] || warn "Expected Ubuntu, found '${ID:-unknown}' - continuing anyway"
    if [[ "${VERSION_ID:-}" != "24.04" ]]; then
        warn "Expected Ubuntu 24.04, found '${VERSION_ID:-unknown}' - continuing anyway"
    fi
}

check_sudo() {
    if [[ $EUID -eq 0 ]]; then
        SUDO=""
    elif command -v sudo >/dev/null 2>&1; then
        SUDO="sudo"
        sudo -v || die "sudo authentication failed"
    else
        die "Must run as root or have sudo installed"
    fi
}

# ---------- Steps -----------------------------------------------------------
install_system_packages() {
    log "Installing Ubuntu system packages"
    export DEBIAN_FRONTEND=noninteractive
    $SUDO apt-get update -y
    $SUDO apt-get install -y --no-install-recommends \
        build-essential \
        ca-certificates \
        curl \
        wget \
        git \
        bzip2 \
        tar \
        xz-utils \
        unzip \
        pkg-config \
        libssl-dev \
        libbz2-dev \
        libffi-dev \
        liblzma-dev \
        libreadline-dev \
        libsqlite3-dev \
        zlib1g-dev \
        libhdf5-dev \
        libatlas-base-dev \
        libgomp1 \
        gfortran \
        graphviz \
        libgraphviz-dev \
        libxml2-dev \
        libxslt1-dev \
        libpq-dev \
        libfreetype6-dev \
        libpng-dev \
        libjpeg-dev
    $SUDO apt-get clean
}

install_ta_lib() {
    if ldconfig -p | grep -q 'libta_lib\|libta-lib'; then
        log "TA-Lib already installed - skipping"
        return
    fi
    log "Building TA-Lib ${TA_LIB_VERSION} from source"
    local tmp; tmp="$(mktemp -d)"
    (
        cd "$tmp"
        if ! wget -q "$TA_LIB_URL" -O ta-lib.tar.gz; then
            warn "Primary TA-Lib URL failed, trying fallback"
            wget -q "$TA_LIB_URL_FALLBACK" -O ta-lib.tar.gz
        fi
        tar -xzf ta-lib.tar.gz
        cd "ta-lib"
        # Ubuntu 24.04 ships newer autotools; regenerate config.guess/sub for arm64 support.
        if command -v autoreconf >/dev/null 2>&1; then
            autoreconf -fi || true
        fi
        ./configure --prefix=/usr
        make -j"$(nproc)"
        $SUDO make install
        $SUDO ldconfig
    )
    rm -rf "$tmp"
}

install_miniconda() {
    if [[ -x "${MINICONDA_DIR}/bin/conda" ]]; then
        log "Miniconda already installed at ${MINICONDA_DIR} - skipping"
        return
    fi
    log "Installing Miniconda to ${MINICONDA_DIR}"
    mkdir -p "$INSTALL_DIR"
    local installer; installer="$(mktemp --suffix=.sh)"
    wget -q "$MINICONDA_INSTALLER_URL" -O "$installer"
    bash "$installer" -b -p "$MINICONDA_DIR"
    rm -f "$installer"

    # Activate for this shell
    # shellcheck disable=SC1091
    source "${MINICONDA_DIR}/etc/profile.d/conda.sh"
    conda config --set auto_activate_base false
    conda config --add channels conda-forge
    conda config --set channel_priority flexible
}

clone_repo() {
    if [[ -d "${REPO_DIR}/.git" ]]; then
        log "Repo exists at ${REPO_DIR} - pulling latest"
        git -C "$REPO_DIR" pull --ff-only || warn "git pull failed - keeping existing checkout"
    else
        log "Cloning ${REPO_URL} into ${REPO_DIR}"
        mkdir -p "$INSTALL_DIR"
        git clone --depth 1 "$REPO_URL" "$REPO_DIR"
    fi
}

create_conda_env() {
    # shellcheck disable=SC1091
    source "${MINICONDA_DIR}/etc/profile.d/conda.sh"

    if conda env list | awk '{print $1}' | grep -qx "$CONDA_ENV_NAME"; then
        log "Conda env '${CONDA_ENV_NAME}' already exists - updating"
    else
        log "Creating conda env '${CONDA_ENV_NAME}' (Python ${PYTHON_VERSION})"
        conda create -y -n "$CONDA_ENV_NAME" "python=${PYTHON_VERSION}"
    fi

    log "Installing mamba into base for faster solves"
    conda install -y -n base -c conda-forge mamba || warn "mamba install failed, falling back to conda"

    local env_file="${REPO_DIR}/installation/ml4t-base.yml"
    [[ -f "$env_file" ]] || die "Environment file not found: ${env_file}"

    log "Updating ${CONDA_ENV_NAME} from ${env_file} (this takes a while)"
    if command -v mamba >/dev/null 2>&1; then
        mamba env update -n "$CONDA_ENV_NAME" -f "$env_file"
    else
        conda env update -n "$CONDA_ENV_NAME" -f "$env_file"
    fi

    log "Installing TA-Lib Python bindings into ${CONDA_ENV_NAME}"
    conda run -n "$CONDA_ENV_NAME" pip install --no-cache-dir TA-Lib
}

register_jupyter_kernel() {
    # shellcheck disable=SC1091
    source "${MINICONDA_DIR}/etc/profile.d/conda.sh"
    log "Registering Jupyter kernel for ${CONDA_ENV_NAME}"
    conda run -n "$CONDA_ENV_NAME" python -m ipykernel install --user \
        --name "$CONDA_ENV_NAME" --display-name "Python (${CONDA_ENV_NAME})" \
        || warn "ipykernel not available; skipping kernel registration"
}

write_activate_helper() {
    local helper="${INSTALL_DIR}/activate.sh"
    log "Writing activation helper: ${helper}"
    cat > "$helper" <<EOF
# Source this file to activate the ml4t environment:
#   source ${helper}
export PATH="${MINICONDA_DIR}/bin:\$PATH"
source "${MINICONDA_DIR}/etc/profile.d/conda.sh"
conda activate ${CONDA_ENV_NAME}
cd "${REPO_DIR}"
EOF
    chmod +x "$helper"
}

print_summary() {
    cat <<EOF

================================================================
  ml4t deployment complete.
================================================================
  Repo:         ${REPO_DIR}
  Miniconda:    ${MINICONDA_DIR}
  Conda env:    ${CONDA_ENV_NAME} (Python ${PYTHON_VERSION})

  To start working:

    source ${INSTALL_DIR}/activate.sh
    jupyter lab

  Next steps (see ${REPO_DIR}/installation/README.md):
    - Register a Nasdaq Data Link (Quandl) API key.
    - Run:  zipline ingest -b quandl
    - Install chapter-specific extras as needed.
================================================================
EOF
}

main() {
    check_os
    check_sudo
    mkdir -p "$INSTALL_DIR"
    install_system_packages
    install_ta_lib
    install_miniconda
    clone_repo
    create_conda_env
    register_jupyter_kernel
    write_activate_helper
    print_summary
}

main "$@"
