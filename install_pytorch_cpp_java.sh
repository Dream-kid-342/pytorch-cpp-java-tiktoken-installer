#!/usr/bin/env bash
# ==============================================================================
#  PyTorch Native Development Installer
#  Supports: Linux | macOS | Windows (Git Bash / WSL)
#  Environments: C++ with LibTorch | Java JNI + LibTorch
# ==============================================================================
set -euo pipefail

# ─────────────────────────────────────────────────────────────────────────────
#  GLOBALS
# ─────────────────────────────────────────────────────────────────────────────
SCRIPT_VERSION="1.0.0"
LOG_FILE=""          # set after install dir is chosen
INSTALL_DIR=""
PYTORCH_VERSION=""
PYTORCH_BUILD=""
LANG_CHOICE=""       # "cpp" | "java"
COMPUTE=""           # "cpu" | "cu126" | "cu130" | "cu132"
BUILD_MODE=""        # "Debug" | "Release"
TIKTOKEN_ENABLED=0
OS_TYPE=""           # "linux" | "macos" | "windows"
ARCH=""
COMPILER=""
CMAKE_VER=""
CUDA_VER=""
JDK_AVAILABLE=0
LIBTORCH_URL=""
LIBTORCH_ZIP=""

# ─────────────────────────────────────────────────────────────────────────────
#  COLOR HELPERS
# ─────────────────────────────────────────────────────────────────────────────
RED='\033[0;31m'; YELLOW='\033[1;33m'; GREEN='\033[0;32m'
CYAN='\033[0;36m'; BOLD='\033[1m'; RESET='\033[0m'

info()    { echo -e "${CYAN}[INFO]${RESET}  $*"; }
ok()      { echo -e "${GREEN}[OK]${RESET}    $*"; }
warn()    { echo -e "${YELLOW}[WARN]${RESET}  $*"; }
err()     { echo -e "${RED}[ERROR]${RESET} $*" >&2; }
die()     { err "$*"; exit 1; }
sep()     { echo "----------------------------------------"; }
header()  { echo -e "\n${BOLD}$*${RESET}"; sep; }

log() {
    local msg="$*"
    echo -e "$msg"
    if [[ -n "$LOG_FILE" ]]; then
        echo "[$(date '+%Y-%m-%d %H:%M:%S')] $msg" >> "$LOG_FILE"
    fi
}

log_ok()   { log "[OK]   $*"; }
log_err()  { log "[ERR]  $*"; }
log_info() { log "[INFO] $*"; }

# ─────────────────────────────────────────────────────────────────────────────
#  1. SYSTEM DETECTION
# ─────────────────────────────────────────────────────────────────────────────
detect_system() {
    echo ""
    echo "========================================"
    echo " PyTorch Native Development Installer"
    echo "========================================"
    echo ""

    # OS
    case "$(uname -s)" in
        Linux*)
            if grep -qi microsoft /proc/version 2>/dev/null; then
                OS_TYPE="windows"
            else
                OS_TYPE="linux"
            fi
            ;;
        Darwin*)  OS_TYPE="macos" ;;
        MINGW*|MSYS*|CYGWIN*) OS_TYPE="windows" ;;
        *)        die "Unsupported OS: $(uname -s)" ;;
    esac

    # Arch
    ARCH=$(uname -m)

    # CPU
    local cpu_info=""
    if [[ "$OS_TYPE" == "macos" ]]; then
        cpu_info=$(sysctl -n machdep.cpu.brand_string 2>/dev/null || echo "Unknown")
    elif [[ -f /proc/cpuinfo ]]; then
        cpu_info=$(grep -m1 "model name" /proc/cpuinfo | cut -d: -f2 | xargs || echo "Unknown")
    else
        cpu_info="Unknown"
    fi

    # RAM — works on macOS, Linux, and WSL/Git Bash on Windows
    local ram_info=""
    if [[ "$OS_TYPE" == "macos" ]]; then
        local mem_bytes
        mem_bytes=$(sysctl -n hw.memsize 2>/dev/null || echo 0)
        ram_info=$(awk -v b="$mem_bytes" 'BEGIN{printf "%.1f GB", b/1024/1024/1024}')
    elif [[ -f /proc/meminfo ]]; then
        # Linux native and WSL both expose /proc/meminfo
        ram_info=$(awk '/^MemTotal:/{printf "%.1f GB", $2/1024/1024}' /proc/meminfo)
    elif command -v wmic &>/dev/null; then
        # Git Bash on Windows (no WSL)
        local kb
        kb=$(wmic OS get TotalVisibleMemorySize /value 2>/dev/null | grep -oP '[0-9]+')
        ram_info=$(awk -v k="${kb:-0}" 'BEGIN{printf "%.1f GB", k/1024/1024}')
    else
        ram_info="Unknown"
    fi

    # Disk free — column index differs by OS/tool
    local disk_info
    if command -v df &>/dev/null; then
        # Use -P (POSIX) to get a stable column layout: Avail is always $4
        disk_info=$(df -Ph "$HOME" 2>/dev/null | awk 'NR==2{print $4}')
        # On some Windows/Git Bash builds df -P is not recognised; fall back
        if [[ -z "$disk_info" ]]; then
            disk_info=$(df "$HOME" 2>/dev/null | awk 'NR==2{
                # pick the column that looks like a size (ends with G/M/T or is numeric kB)
                for(i=1;i<=NF;i++) if($i~/^[0-9]/) { print $i" kB"; break }
            }')
        fi
    fi
    [[ -z "$disk_info" ]] && disk_info="Unknown" 

    # Compiler
    if command -v g++ &>/dev/null; then
        COMPILER="g++ $(g++ --version 2>/dev/null | head -1 | grep -oP '\d+\.\d+\.\d+' | head -1)"
    elif command -v clang++ &>/dev/null; then
        COMPILER="clang++ $(clang++ --version 2>/dev/null | head -1 | grep -oP '\d+\.\d+\.\d+' | head -1)"
    else
        COMPILER="Not found"
    fi

    # CMake
    if command -v cmake &>/dev/null; then
        CMAKE_VER=$(cmake --version 2>/dev/null | head -1 | grep -oP '\d+\.\d+\.\d+' | head -1)
    else
        CMAKE_VER="Not found"
    fi

    # CUDA
    if command -v nvcc &>/dev/null; then
        CUDA_VER=$(nvcc --version 2>/dev/null | grep -oP 'release \K[\d.]+' | head -1)
        CUDA_VER="CUDA ${CUDA_VER}"
    else
        CUDA_VER="Not available"
    fi

    # Java
    if command -v javac &>/dev/null; then
        JDK_AVAILABLE=1
        local jdk_ver
        jdk_ver=$(javac -version 2>&1 | grep -oP '[\d.]+' | head -1)
        JDK_INFO="JDK ${jdk_ver}"
    else
        JDK_INFO="Not found"
    fi

    echo "OS:           $(echo "$OS_TYPE" | tr '[:lower:]' '[:upper:]') ($ARCH)"
    echo "CPU:          $cpu_info"
    echo "RAM:          $ram_info"
    echo "Disk (free):  $disk_info"
    echo "Compiler:     $COMPILER"
    echo "CMake:        $CMAKE_VER"
    echo "CUDA:         $CUDA_VER"
    echo "Java JDK:     $JDK_INFO"
    echo ""
    echo "========================================"
    echo ""
}

# ─────────────────────────────────────────────────────────────────────────────
#  2. DEPENDENCY CHECKS & AUTO-INSTALL
# ─────────────────────────────────────────────────────────────────────────────
install_pkg() {
    local pkg="$1"
    info "Attempting to install: $pkg"
    if [[ "$OS_TYPE" == "linux" ]]; then
        if command -v apt-get &>/dev/null; then
            sudo apt-get install -y "$pkg" || warn "apt-get install $pkg failed"
        elif command -v dnf &>/dev/null; then
            sudo dnf install -y "$pkg" || warn "dnf install $pkg failed"
        elif command -v pacman &>/dev/null; then
            sudo pacman -S --noconfirm "$pkg" || warn "pacman install $pkg failed"
        else
            warn "No known package manager found. Please install $pkg manually."
        fi
    elif [[ "$OS_TYPE" == "macos" ]]; then
        if command -v brew &>/dev/null; then
            brew install "$pkg" || warn "brew install $pkg failed"
        else
            warn "Homebrew not found. Install from https://brew.sh then retry."
        fi
    else
        # Windows (Git Bash / WSL detected as windows)
        if command -v choco &>/dev/null; then
            choco install -y "$pkg" || warn "choco install $pkg failed"
        elif command -v scoop &>/dev/null; then
            scoop install "$pkg" || warn "scoop install $pkg failed"
        elif command -v winget &>/dev/null; then
            winget install --silent "$pkg" || warn "winget install $pkg failed"
        else
            warn "No package manager found on Windows (tried choco/scoop/winget)."
            warn "Install $pkg manually, then re-run the installer."
        fi
    fi
}

# extract_zip <zipfile> <destdir>
# Uses unzip if available; falls back to PowerShell or Python on Windows.
extract_zip() {
    local zipfile="$1"
    local destdir="$2"
    if command -v unzip &>/dev/null; then
        unzip -q "$zipfile" -d "$destdir" || die "unzip extraction failed."
    elif [[ "$OS_TYPE" == "windows" ]] && command -v powershell &>/dev/null; then
        info "Using PowerShell Expand-Archive..."
        local win_zip win_dest
        win_zip=$(cygpath -w "$zipfile" 2>/dev/null || echo "$zipfile")
        win_dest=$(cygpath -w "$destdir" 2>/dev/null || echo "$destdir")
        powershell -NoProfile -Command             "Expand-Archive -LiteralPath '$win_zip' -DestinationPath '$win_dest' -Force"             || die "PowerShell extraction failed."
    elif command -v python3 &>/dev/null; then
        info "Using Python zipfile module..."
        python3 -c "
import zipfile, sys
with zipfile.ZipFile(sys.argv[1]) as z:
    z.extractall(sys.argv[2])
" "$zipfile" "$destdir" || die "Python extraction failed."
    elif command -v python &>/dev/null; then
        info "Using Python zipfile module (python)..."
        python -c "
import zipfile, sys
with zipfile.ZipFile(sys.argv[1]) as z:
    z.extractall(sys.argv[2])
" "$zipfile" "$destdir" || die "Python extraction failed."
    else
        die "No extraction tool found (tried: unzip, PowerShell, python3, python). Install unzip and re-run."
    fi
}

check_dependencies() {
    # Called AFTER language is known so we only check what the chosen mode needs.
    header "Checking Required Dependencies (${LANG_CHOICE^^} mode)"

    local missing=()
    local missing_labels=()

    # ── Always required ───────────────────────────────────────────────────────

    # git (needed if tiktoken is enabled; harmless to require always)
    if ! command -v git &>/dev/null; then
        missing+=("git"); missing_labels+=("git")
        warn "git: not found"
    else
        ok "git: $(git --version 2>/dev/null | head -1)"
    fi

    # cmake
    if ! command -v cmake &>/dev/null; then
        missing+=("cmake"); missing_labels+=("cmake")
        warn "cmake: not found"
    else
        ok "cmake: $CMAKE_VER"
    fi

    # C++ compiler (always needed — both C++ and Java JNI compile native code)
    if ! command -v g++ &>/dev/null && ! command -v clang++ &>/dev/null; then
        local cpkg="g++"
        [[ "$OS_TYPE" == "macos" ]] && cpkg="llvm"
        missing+=("$cpkg"); missing_labels+=("C++ compiler ($cpkg)")
        warn "C++ compiler: not found"
    else
        ok "C++ compiler: $COMPILER"
    fi

    # make or ninja
    if ! command -v make &>/dev/null && ! command -v ninja &>/dev/null; then
        missing+=("make"); missing_labels+=("make")
        warn "make/ninja: not found"
    else
        ok "Build tool: $(command -v ninja &>/dev/null && echo ninja || echo make)"
    fi

    # curl or wget (for LibTorch download)
    if ! command -v curl &>/dev/null && ! command -v wget &>/dev/null; then
        missing+=("curl"); missing_labels+=("curl (download tool)")
        warn "curl/wget: not found"
    else
        ok "Download tool: $(command -v curl &>/dev/null && echo curl || echo wget)"
    fi

    # unzip (for LibTorch extraction)
    if ! command -v unzip &>/dev/null; then
        missing+=("unzip"); missing_labels+=("unzip")
        warn "unzip: not found"
    else
        ok "unzip: found"
    fi

    # ── Java-only: JDK ───────────────────────────────────────────────────────
    if [[ "$LANG_CHOICE" == "java" ]]; then
        if ! command -v javac &>/dev/null; then
            local jpkg="default-jdk"
            [[ "$OS_TYPE" == "macos" ]] && jpkg="openjdk"
            missing+=("$jpkg"); missing_labels+=("Java JDK ($jpkg)")
            warn "Java JDK: not found (required for Java JNI mode)"
        else
            local jver
            jver=$(javac -version 2>&1 | grep -oP '[\d.]+' | head -1)
            JDK_AVAILABLE=1
            ok "Java JDK: $jver"
        fi
    else
        # C++ mode — skip JDK entirely, don't mention it
        :
    fi

    # ── Offer to install only what is missing ─────────────────────────────────
    if [[ ${#missing[@]} -gt 0 ]]; then
        echo ""
        warn "Missing tools for ${LANG_CHOICE^^} mode:"
        for lbl in "${missing_labels[@]}"; do
            echo "  • $lbl"
        done
        echo ""
        read -rp "Attempt automatic installation of the above? [y/n]: " ans
        if [[ "$ans" =~ ^[Yy]$ ]]; then
            for pkg in "${missing[@]}"; do
                install_pkg "$pkg"
            done
            # Re-verify the critical ones
            local still_missing=0
            for tool in git cmake unzip; do
                if ! command -v "$tool" &>/dev/null; then
                    err "$tool still missing after install attempt."
                    still_missing=1
                fi
            done
            if ! command -v g++ &>/dev/null && ! command -v clang++ &>/dev/null; then
                err "C++ compiler still missing."
                still_missing=1
            fi
            if [[ "$LANG_CHOICE" == "java" ]] && ! command -v javac &>/dev/null; then
                err "Java JDK still missing."
                still_missing=1
            fi
            [[ $still_missing -eq 1 ]] && die "Some tools could not be installed. Fix them manually and re-run."
        else
            die "Required tools missing. Install them manually and re-run."
        fi
    fi

    echo ""
    ok "All required tools for ${LANG_CHOICE^^} mode are present."
    echo ""
}

# ─────────────────────────────────────────────────────────────────────────────
#  3-8. INTERACTIVE QUESTIONNAIRE
# ─────────────────────────────────────────────────────────────────────────────
ask_pytorch_build() {
    header "PyTorch Build"
    echo "  1) Stable"
    echo "  2) Nightly Preview"
    echo "  3) Custom Version"
    echo ""
    while true; do
        read -rp "Choice [1-3]: " choice
        case "$choice" in
            1) PYTORCH_BUILD="stable";  PYTORCH_VERSION="2.6.0"; break ;;
            2) PYTORCH_BUILD="nightly"; PYTORCH_VERSION="nightly"; break ;;
            3)
                PYTORCH_BUILD="custom"
                echo ""
                echo "Enter PyTorch version (e.g. 2.6.0 / 2.4.0 / 2.1.0):"
                read -rp "Version: " PYTORCH_VERSION
                [[ -n "$PYTORCH_VERSION" ]] && break
                warn "Version cannot be empty."
                ;;
            *) warn "Please enter 1, 2, or 3." ;;
        esac
    done
    echo ""
    ok "PyTorch build: $PYTORCH_BUILD ($PYTORCH_VERSION)"
}

confirm_os() {
    header "Operating System Confirmation"
    echo "Detected: $(echo "$OS_TYPE" | tr '[:lower:]' '[:upper:]')"
    echo ""
    read -rp "Continue? [y/n]: " ans
    [[ "$ans" =~ ^[Yy]$ ]] || die "Aborted by user."
}

ask_language() {
    header "Development Language"
    echo "  1) C++ (LibTorch only)"
    echo "  2) Java JNI + LibTorch"
    echo ""
    while true; do
        read -rp "Choice [1-2]: " choice
        case "$choice" in
            1) LANG_CHOICE="cpp";  break ;;
            2) LANG_CHOICE="java"; break ;;
            *) warn "Please enter 1 or 2." ;;
        esac
    done
    echo ""
    ok "Language: $LANG_CHOICE"
}

ask_compute() {
    header "Compute Platform"
    echo "  1) CPU"
    echo "  2) CUDA 12.6"
    echo "  3) CUDA 13.0"
    echo "  4) CUDA 13.2"
    echo ""
    if [[ "$CUDA_VER" != "Not available" ]]; then
        info "Detected: $CUDA_VER"
    else
        info "No CUDA detected on this machine."
    fi
    echo ""
    while true; do
        read -rp "Choice [1-4]: " choice
        case "$choice" in
            1) COMPUTE="cpu";   break ;;
            2) COMPUTE="cu126"; break ;;
            3) COMPUTE="cu130"; break ;;
            4) COMPUTE="cu132"; break ;;
            *) warn "Please enter 1-4." ;;
        esac
    done

    if [[ "$COMPUTE" != "cpu" && "$CUDA_VER" == "Not available" ]]; then
        warn "CUDA requested but nvcc not found."
        read -rp "Fall back to CPU? [y/n]: " ans
        if [[ "$ans" =~ ^[Yy]$ ]]; then
            COMPUTE="cpu"
            ok "Switched to CPU."
        else
            die "Cannot continue with unavailable CUDA. Aborting."
        fi
    fi
    echo ""
    ok "Compute: $COMPUTE"
}

ask_build_mode() {
    header "Build Mode"
    echo "  1) Debug"
    echo "  2) Release"
    echo ""
    while true; do
        read -rp "Choice [1-2]: " choice
        case "$choice" in
            1) BUILD_MODE="Debug";   break ;;
            2) BUILD_MODE="Release"; break ;;
            *) warn "Please enter 1 or 2." ;;
        esac
    done
    echo ""
    ok "Build mode: $BUILD_MODE"
}

ask_install_dir() {
    header "Installation Directory"
    local default_dir="$HOME/pytorch_native_project"
    echo "Default: $default_dir"
    echo ""
    read -rp "Press Enter to use default, or type a custom path: " custom
    if [[ -n "$custom" ]]; then
        INSTALL_DIR="$custom"
    else
        INSTALL_DIR="$default_dir"
    fi
    echo ""
    ok "Install directory: $INSTALL_DIR"
}

ask_tiktoken() {
    if [[ "$LANG_CHOICE" == "cpp" ]]; then
        header "Optional: cpp-tiktoken Tokenizer"
        echo "  1) Yes — include cpp-tiktoken support"
        echo "  2) No  — skip tokenizer"
        echo ""
        while true; do
            read -rp "Choice [1-2]: " choice
            case "$choice" in
                1) TIKTOKEN_ENABLED=1; break ;;
                2) TIKTOKEN_ENABLED=0; break ;;
                *) warn "Please enter 1 or 2." ;;
            esac
        done
        echo ""
        [[ $TIKTOKEN_ENABLED -eq 1 ]] && ok "Tokenizer: ENABLED" || ok "Tokenizer: DISABLED"
    fi
}

# ─────────────────────────────────────────────────────────────────────────────
#  9. LIBTORCH DOWNLOAD
# ─────────────────────────────────────────────────────────────────────────────
build_libtorch_url() {
    local base="https://download.pytorch.org/libtorch"
    local ver="${PYTORCH_VERSION}"

    if [[ "$PYTORCH_BUILD" == "nightly" ]]; then
        # Nightly builds
        case "$OS_TYPE" in
            linux)
                LIBTORCH_URL="${base}/nightly/${COMPUTE}/libtorch-cxx11-abi-shared-with-deps-latest.zip"
                ;;
            macos)
                # macOS only has CPU
                local mac_arch
                mac_arch=$(uname -m)
                LIBTORCH_URL="${base}/nightly/cpu/libtorch-macos-${mac_arch}-latest.zip"
                ;;
            windows)
                LIBTORCH_URL="${base}/nightly/${COMPUTE}/libtorch-win-shared-with-deps-latest.zip"
                ;;
        esac
    else
        # Stable / Custom builds
        case "$OS_TYPE" in
            linux)
                if [[ "$COMPUTE" == "cpu" ]]; then
                    LIBTORCH_URL="${base}/cpu/libtorch-cxx11-abi-shared-with-deps-${ver}%2Bcpu.zip"
                else
                    LIBTORCH_URL="${base}/${COMPUTE}/libtorch-cxx11-abi-shared-with-deps-${ver}%2B${COMPUTE}.zip"
                fi
                ;;
            macos)
                # macOS only has CPU
                LIBTORCH_URL="${base}/cpu/libtorch-macos-${ARCH}-${ver}.zip"
                ;;
            windows)
                if [[ "$COMPUTE" == "cpu" ]]; then
                    LIBTORCH_URL="${base}/cpu/libtorch-win-shared-with-deps-${ver}%2Bcpu.zip"
                else
                    LIBTORCH_URL="${base}/${COMPUTE}/libtorch-win-shared-with-deps-${ver}%2B${COMPUTE}.zip"
                fi
                ;;
        esac
    fi

    LIBTORCH_ZIP="${INSTALL_DIR}/third_party/libtorch.zip"
}

download_file() {
    local url="$1"
    local dest="$2"
    info "Downloading: $url"
    if command -v curl &>/dev/null; then
        curl -L --progress-bar -o "$dest" "$url" || die "Download failed: $url"
    elif command -v wget &>/dev/null; then
        wget --show-progress -q -O "$dest" "$url" || die "Download failed: $url"
    else
        die "No download tool (curl/wget) found."
    fi
}

install_libtorch() {
    header "Downloading LibTorch"
    build_libtorch_url

    local tp_dir="${INSTALL_DIR}/third_party"
    mkdir -p "$tp_dir"

    local lt_dir="${tp_dir}/libtorch"

    if [[ -d "$lt_dir" && -f "${lt_dir}/share/cmake/Torch/TorchConfig.cmake" ]]; then
        ok "LibTorch already present at $lt_dir — skipping download."
        log_ok "LibTorch already installed"
        return
    fi

    info "URL: $LIBTORCH_URL"
    download_file "$LIBTORCH_URL" "$LIBTORCH_ZIP"

    info "Extracting LibTorch..."
    extract_zip "$LIBTORCH_ZIP" "$tp_dir"
    rm -f "$LIBTORCH_ZIP" 

    # The zip normally extracts to a folder called 'libtorch'
    if [[ ! -d "$lt_dir" ]]; then
        # Try to find the extracted folder
        local extracted
        extracted=$(find "$tp_dir" -maxdepth 1 -type d -name "libtorch*" | head -1)
        [[ -n "$extracted" ]] && mv "$extracted" "$lt_dir" || die "Could not locate extracted LibTorch directory."
    fi

    log_ok "LibTorch installed"
    echo ""
    echo "=========================================="
    echo " PyTorch Installed"
    echo ""
    echo " Location:  $lt_dir"
    echo " Headers:   $lt_dir/include"
    echo " Libraries: $lt_dir/lib"
    echo "=========================================="
    echo ""
}

# ─────────────────────────────────────────────────────────────────────────────
#  10. OPTIONAL CPP-TIKTOKEN
# ─────────────────────────────────────────────────────────────────────────────
install_tiktoken() {
    if [[ $TIKTOKEN_ENABLED -eq 0 ]]; then return; fi

    header "Installing cpp-tiktoken"
    local tk_dir="${INSTALL_DIR}/third_party/cpp-tiktoken"
    local tk_url="https://github.com/gh-markt/cpp-tiktoken.git"
    local pcre2_dir="${tk_dir}/pcre2"
    local pcre2_url="https://github.com/PCRE2Project/pcre2.git"

    # ── Clone or update cpp-tiktoken ─────────────────────────────────────────
    if [[ -d "$tk_dir/.git" ]]; then
        info "cpp-tiktoken already cloned — pulling latest..."
        git -C "$tk_dir" pull || warn "git pull failed for cpp-tiktoken"
    else
        info "Cloning cpp-tiktoken..."
        git clone "$tk_url" "$tk_dir" || die "git clone cpp-tiktoken failed."
    fi

    # ── Clone or update pcre2 into cpp-tiktoken/pcre2 (flat, not nested) ────
    if [[ -d "$pcre2_dir/.git" ]]; then
        info "pcre2 already cloned — pulling latest..."
        git -C "$pcre2_dir" pull || warn "git pull failed for pcre2"
    else
        info "Cloning pcre2 into cpp-tiktoken/pcre2..."
        # Clone directly into the target dir so we get cpp-tiktoken/pcre2/*
        # not cpp-tiktoken/pcre2/pcre2/*
        git clone "$pcre2_url" "$pcre2_dir" || die "git clone pcre2 failed."
    fi

    log_ok "cpp-tiktoken cloned"
    log_ok "pcre2 cloned into $pcre2_dir"
    echo ""
    echo "Tokenizer enabled"
    echo "  cpp-tiktoken : $tk_dir"
    echo "  pcre2        : $pcre2_dir"
    echo ""
}

# ─────────────────────────────────────────────────────────────────────────────
#  11-12. PROJECT STRUCTURE + CMAKE
# ─────────────────────────────────────────────────────────────────────────────
create_dirs() {
    header "Creating Project Structure"
    mkdir -p "${INSTALL_DIR}/build"
    mkdir -p "${INSTALL_DIR}/third_party"
    if [[ "$LANG_CHOICE" == "java" ]]; then
        mkdir -p "${INSTALL_DIR}/java/native"
    fi
    ok "Directories created."
}

generate_cmakelists_cpp() {
    local cmake_file="${INSTALL_DIR}/CMakeLists.txt"

    # Build the tiktoken block conditionally
    local TK_BLOCK=""
    local TK_LINK=""
    if [[ $TIKTOKEN_ENABLED -eq 1 ]]; then
        TK_LINK="pcre2-8"   # tiktoken needs pcre2
    fi

    cat > "$cmake_file" <<'HEREDOC_END'
cmake_minimum_required(VERSION 3.5 FATAL_ERROR)
project(pytorch_cpp_project LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

if(NOT CMAKE_BUILD_TYPE)
    set(CMAKE_BUILD_TYPE "Release" CACHE STRING "Build type" FORCE)
endif()

# ── Silence CMP0148 / policy warnings from LibTorch ──────────────────────────
if(POLICY CMP0148)
    cmake_policy(SET CMP0148 OLD)
endif()

# ── LibTorch ──────────────────────────────────────────────────────────────────
set(Torch_DIR "${CMAKE_SOURCE_DIR}/third_party/libtorch/share/cmake/Torch")
find_package(Torch REQUIRED)

# LibTorch sets CMAKE_CXX_FLAGS — make sure our standard is not overridden
set(CMAKE_CXX_FLAGS "${CMAKE_CXX_FLAGS} ${TORCH_CXX_FLAGS}")

include_directories(
    "${CMAKE_SOURCE_DIR}/third_party/libtorch/include"
    "${CMAKE_SOURCE_DIR}/third_party/libtorch/include/torch/csrc/api/include"
)

HEREDOC_END

    # Append tiktoken section only when enabled (needs shell variable)
    if [[ $TIKTOKEN_ENABLED -eq 1 ]]; then
        cat >> "$cmake_file" <<'HEREDOC_TK'
# ── pcre2 (required by cpp-tiktoken) ─────────────────────────────────────────
set(PCRE2_DIR "${CMAKE_SOURCE_DIR}/third_party/cpp-tiktoken/pcre2")

# Build only the 8-bit library; skip tests and tools
set(PCRE2_BUILD_PCRE2_8    ON  CACHE BOOL "" FORCE)
set(PCRE2_BUILD_PCRE2_16   OFF CACHE BOOL "" FORCE)
set(PCRE2_BUILD_PCRE2_32   OFF CACHE BOOL "" FORCE)
set(PCRE2_BUILD_TESTS      OFF CACHE BOOL "" FORCE)
set(PCRE2_BUILD_PCRE2GREP  OFF CACHE BOOL "" FORCE)
set(BUILD_SHARED_LIBS      OFF CACHE BOOL "" FORCE)

add_subdirectory("${PCRE2_DIR}" "${CMAKE_BINARY_DIR}/pcre2" EXCLUDE_FROM_ALL)

# ── cpp-tiktoken (header-only core + pcre2 for regex) ────────────────────────
set(TIKTOKEN_DIR "${CMAKE_SOURCE_DIR}/third_party/cpp-tiktoken")

include_directories(
    "${TIKTOKEN_DIR}/include"
    "${PCRE2_DIR}/src"
    "${CMAKE_BINARY_DIR}/pcre2"      # generated pcre2.h lands here
)

HEREDOC_TK
    fi

    # Continue with the common tail
    cat >> "$cmake_file" <<'HEREDOC_END2'
# ── Executable ────────────────────────────────────────────────────────────────
add_executable(pytorch_test main.cpp)

target_link_libraries(pytorch_test
    ${TORCH_LIBRARIES}
HEREDOC_END2

    if [[ $TIKTOKEN_ENABLED -eq 1 ]]; then
        echo "    pcre2-8" >> "$cmake_file"
    fi

    cat >> "$cmake_file" <<'HEREDOC_END3'
)

set_property(TARGET pytorch_test PROPERTY CXX_STANDARD 17)

# ── Runtime library path hint (Linux / macOS) ─────────────────────────────────
if(UNIX)
    set_target_properties(pytorch_test PROPERTIES
        BUILD_RPATH "${CMAKE_SOURCE_DIR}/third_party/libtorch/lib"
        INSTALL_RPATH "${CMAKE_SOURCE_DIR}/third_party/libtorch/lib"
    )
endif()

# ── MSVC: copy LibTorch DLLs next to the executable ──────────────────────────
if(MSVC)
    file(GLOB TORCH_DLLS "${TORCH_INSTALL_PREFIX}/lib/*.dll")
    add_custom_command(TARGET pytorch_test POST_BUILD
        COMMAND ${CMAKE_COMMAND} -E copy_if_different
            ${TORCH_DLLS}
            $<TARGET_FILE_DIR:pytorch_test>
    )
endif()
HEREDOC_END3

    ok "CMakeLists.txt generated"
}

generate_cmakelists_java() {
    local cmake_file="${INSTALL_DIR}/CMakeLists.txt"
    cat > "$cmake_file" <<CMAKE
cmake_minimum_required(VERSION 3.5 FATAL_ERROR)
project(pytorch_jni_project LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_BUILD_TYPE "${BUILD_MODE}" CACHE STRING "Build type" FORCE)

# ── Java JNI ──────────────────────────────────────────────────────────────────
find_package(JNI REQUIRED)

# ── LibTorch ──────────────────────────────────────────────────────────────────
set(Torch_DIR "\${CMAKE_SOURCE_DIR}/third_party/libtorch/share/cmake/Torch")
find_package(Torch REQUIRED)

include_directories(
    "\${CMAKE_SOURCE_DIR}/third_party/libtorch/include"
    "\${CMAKE_SOURCE_DIR}/third_party/libtorch/include/torch/csrc/api/include"
    \${JNI_INCLUDE_DIRS}
)

# ── JNI Shared Library ────────────────────────────────────────────────────────
add_library(torchjni SHARED java/native/torch_jni.cpp)

target_link_libraries(torchjni
    \${TORCH_LIBRARIES}
    \${JNI_LIBRARIES}
)

set_property(TARGET torchjni PROPERTY CXX_STANDARD 17)
CMAKE
    ok "CMakeLists.txt (Java JNI) generated"
}

# ─────────────────────────────────────────────────────────────────────────────
#  13. GENERATE main.cpp (C++ only)
# ─────────────────────────────────────────────────────────────────────────────
generate_main_cpp() {
    local main_file="${INSTALL_DIR}/main.cpp"

    if [[ $TIKTOKEN_ENABLED -eq 1 ]]; then
        cat > "$main_file" <<'MAINCPP'
#include <torch/torch.h>
#include <iostream>
#include <string>

// Include cpp-tiktoken if available
#if __has_include("tiktoken.hpp")
#  include "tiktoken.hpp"
#  define HAS_TIKTOKEN 1
#else
#  define HAS_TIKTOKEN 0
#endif

int main() {
    std::cout << "==============================" << std::endl;
    std::cout << " PyTorch C++ Integration Test " << std::endl;
    std::cout << "==============================" << std::endl;

    // ── Device detection ──────────────────────────────────────────────────────
    torch::Device device(torch::kCPU);
    if (torch::cuda::is_available()) {
        device = torch::Device(torch::kCUDA);
        std::cout << "CUDA Available: YES" << std::endl;
    } else {
        std::cout << "CUDA Available: NO" << std::endl;
    }
    std::cout << "Device: " << device << std::endl;

    // ── Tensor creation ───────────────────────────────────────────────────────
    auto tensor = torch::rand({3, 3}).to(device);
    std::cout << "\nTensor (3x3 random):" << std::endl;
    std::cout << tensor << std::endl;

    // ── Basic operations ──────────────────────────────────────────────────────
    auto t2 = tensor * 2;
    std::cout << "Tensor * 2:" << std::endl;
    std::cout << t2 << std::endl;

    auto mean = tensor.mean();
    std::cout << "Mean: " << mean.item<float>() << std::endl;

#if HAS_TIKTOKEN
    // ── Tokenizer ─────────────────────────────────────────────────────────────
    auto tokenizer = tiktoken::get_encoding("cl100k_base");
    std::string text = "Hello PyTorch C++";
    auto tokens = tokenizer.encode(text);

    std::cout << "\nTokenizer test:" << std::endl;
    std::cout << "Input: " << text << std::endl;
    std::cout << "Tokens: ";
    for (auto t : tokens) { std::cout << t << " "; }
    std::cout << std::endl;

    auto decoded = tokenizer.decode(tokens);
    std::cout << "Decoded: " << decoded << std::endl;
#endif

    std::cout << "\n==============================" << std::endl;
    std::cout << " ALL TESTS PASSED" << std::endl;
    std::cout << "==============================" << std::endl;

    return 0;
}
MAINCPP
    else
        cat > "$main_file" <<'MAINCPP'
#include <torch/torch.h>
#include <iostream>

int main() {
    std::cout << "==============================" << std::endl;
    std::cout << " PyTorch C++ Integration Test " << std::endl;
    std::cout << "==============================" << std::endl;

    // ── Device detection ──────────────────────────────────────────────────────
    torch::Device device(torch::kCPU);
    if (torch::cuda::is_available()) {
        device = torch::Device(torch::kCUDA);
        std::cout << "CUDA Available: YES" << std::endl;
    } else {
        std::cout << "CUDA Available: NO" << std::endl;
    }
    std::cout << "Device: " << device << std::endl;

    // ── Tensor creation ───────────────────────────────────────────────────────
    auto tensor = torch::rand({3, 3}).to(device);
    std::cout << "\nTensor (3x3 random):" << std::endl;
    std::cout << tensor << std::endl;

    // ── Basic operations ──────────────────────────────────────────────────────
    auto t2 = tensor * 2;
    std::cout << "Tensor * 2:" << std::endl;
    std::cout << t2 << std::endl;

    auto reshaped = tensor.view({1, 9});
    std::cout << "Reshaped (1x9):" << std::endl;
    std::cout << reshaped << std::endl;

    auto mean = tensor.mean();
    std::cout << "Mean: " << mean.item<float>() << std::endl;

    auto matmul = torch::mm(tensor, tensor);
    std::cout << "MatMul (self x self):" << std::endl;
    std::cout << matmul << std::endl;

    std::cout << "\n==============================" << std::endl;
    std::cout << " ALL TESTS PASSED" << std::endl;
    std::cout << "==============================" << std::endl;

    return 0;
}
MAINCPP
    fi
    ok "main.cpp generated"
}

# ─────────────────────────────────────────────────────────────────────────────
#  14. GENERATE JAVA JNI FILES
# ─────────────────────────────────────────────────────────────────────────────
generate_java_files() {
    cat > "${INSTALL_DIR}/java/TorchJNI.java" <<'JAVA'
/**
 * TorchJNI — Java interface to LibTorch via JNI.
 *
 * Compile:
 *   javac TorchJNI.java
 *   javah -jni TorchJNI
 *
 * Run:
 *   java -Djava.library.path=../build TorchJNI
 */
public class TorchJNI {

    static {
        System.loadLibrary("torchjni");
    }

    /** Creates a random 2x2 tensor and prints it via LibTorch. */
    public native void testTensor();

    /** Performs a basic tensor addition and returns the result as a String. */
    public native String addTensors(float[] a, float[] b);

    public static void main(String[] args) {
        System.out.println("==============================");
        System.out.println(" PyTorch JNI Integration Test");
        System.out.println("==============================");
        TorchJNI jni = new TorchJNI();
        jni.testTensor();
        System.out.println("ALL TESTS PASSED");
    }
}
JAVA
    ok "TorchJNI.java generated"

    cat > "${INSTALL_DIR}/java/native/torch_jni.cpp" <<'CPP'
/**
 * torch_jni.cpp — Native implementation of TorchJNI.
 *
 * Build with CMake (see CMakeLists.txt).
 * The resulting shared library (libtorchjni.so / torchjni.dll) must be
 * placed on java.library.path when running TorchJNI.
 */
#include <torch/torch.h>
#include <jni.h>
#include <iostream>
#include <string>
#include <sstream>

extern "C" {

// TorchJNI.testTensor
JNIEXPORT void JNICALL Java_TorchJNI_testTensor(JNIEnv* env, jobject obj) {
    try {
        torch::Device device(torch::kCPU);
        if (torch::cuda::is_available()) {
            device = torch::Device(torch::kCUDA);
            std::cout << "[JNI] CUDA Available: YES" << std::endl;
        } else {
            std::cout << "[JNI] CUDA Available: NO" << std::endl;
        }

        auto tensor = torch::rand({2, 2}).to(device);
        std::cout << "[JNI] Random 2x2 tensor:" << std::endl;
        std::cout << tensor << std::endl;

        auto result = tensor * tensor;
        std::cout << "[JNI] Tensor squared:" << std::endl;
        std::cout << result << std::endl;

    } catch (const std::exception& e) {
        std::cerr << "[JNI ERROR] " << e.what() << std::endl;
        jclass exClass = env->FindClass("java/lang/RuntimeException");
        if (exClass) env->ThrowNew(exClass, e.what());
    }
}

// TorchJNI.addTensors
JNIEXPORT jstring JNICALL Java_TorchJNI_addTensors(
        JNIEnv* env, jobject obj, jfloatArray a, jfloatArray b) {
    jsize len = env->GetArrayLength(a);
    jfloat* pa = env->GetFloatArrayElements(a, nullptr);
    jfloat* pb = env->GetFloatArrayElements(b, nullptr);

    auto ta = torch::from_blob(pa, {static_cast<long>(len)}, torch::kFloat).clone();
    auto tb = torch::from_blob(pb, {static_cast<long>(len)}, torch::kFloat).clone();

    env->ReleaseFloatArrayElements(a, pa, 0);
    env->ReleaseFloatArrayElements(b, pb, 0);

    auto result = ta + tb;
    std::ostringstream oss;
    oss << result;
    return env->NewStringUTF(oss.str().c_str());
}

} // extern "C"
CPP
    ok "torch_jni.cpp generated"
}

# ─────────────────────────────────────────────────────────────────────────────
#  15. GENERATE run.sh
# ─────────────────────────────────────────────────────────────────────────────
generate_run_sh() {
    local run_file="${INSTALL_DIR}/run.sh"

    if [[ "$LANG_CHOICE" == "cpp" ]]; then
        cat > "$run_file" <<RUNSH
#!/usr/bin/env bash
# run.sh — Build and run the PyTorch C++ project.
set -euo pipefail
DIR="\$(cd "\$(dirname "\$0")" && pwd)"
BUILD_DIR="\$DIR/build"

echo "===================="
echo " Building"
echo "===================="
mkdir -p "\$BUILD_DIR"
cd "\$BUILD_DIR"
cmake .. \\
    -DCMAKE_BUILD_TYPE=${BUILD_MODE} \\
    -DCMAKE_POLICY_DEFAULT_CMP0148=OLD \\
    -Wno-dev

cmake --build . --parallel "\$(nproc 2>/dev/null || sysctl -n hw.logicalcpu 2>/dev/null || echo 4)"

echo "===================="
echo " Running"
echo "===================="
# Set library path so the OS can find libtorch at runtime
LIBTORCH_LIB="\$DIR/third_party/libtorch/lib"
if [[ "\$(uname -s)" == "Darwin" ]]; then
    export DYLD_LIBRARY_PATH="\$LIBTORCH_LIB:\${DYLD_LIBRARY_PATH:-}"
elif [[ "\$(uname -s)" == *"MINGW"* || "\$(uname -s)" == *"MSYS"* || "\$(uname -s)" == *"CYGWIN"* ]]; then
    export PATH="\$LIBTORCH_LIB:\$PATH"
else
    export LD_LIBRARY_PATH="\$LIBTORCH_LIB:\${LD_LIBRARY_PATH:-}"
fi

if [[ -f "./pytorch_test" ]]; then
    ./pytorch_test
elif [[ -f "./\${BUILD_MODE}/pytorch_test.exe" ]]; then
    "./\${BUILD_MODE}/pytorch_test.exe"
elif [[ -f "./pytorch_test.exe" ]]; then
    "./pytorch_test.exe"
else
    echo "Binary not found. Check build output above."
    exit 1
fi
echo "===================="
RUNSH
    else
        cat > "$run_file" <<RUNSH
#!/usr/bin/env bash
# run.sh — Build the JNI library and run TorchJNI.
set -euo pipefail
DIR="\$(cd "\$(dirname "\$0")" && pwd)"
BUILD_DIR="\$DIR/build"
JAVA_DIR="\$DIR/java"

echo "===================="
echo " Building JNI Library"
echo "===================="
mkdir -p "\$BUILD_DIR"
cd "\$BUILD_DIR"
cmake .. -DCMAKE_BUILD_TYPE=${BUILD_MODE}
cmake --build . --parallel "\$(nproc 2>/dev/null || sysctl -n hw.logicalcpu 2>/dev/null || echo 4)"

echo "===================="
echo " Compiling Java"
echo "===================="
cd "\$JAVA_DIR"
javac TorchJNI.java

echo "===================="
echo " Running"
echo "===================="
# Set library path so the JVM can find dependent libraries at runtime on Windows/Linux/macOS
LIBTORCH_LIB="\$DIR/third_party/libtorch/lib"
if [[ "\$(uname -s)" == "Darwin" ]]; then
    export DYLD_LIBRARY_PATH="\$LIBTORCH_LIB:\${DYLD_LIBRARY_PATH:-}"
elif [[ "\$(uname -s)" == *"MINGW"* || "\$(uname -s)" == *"MSYS"* || "\$(uname -s)" == *"CYGWIN"* ]]; then
    export PATH="\$LIBTORCH_LIB:\$PATH"
else
    export LD_LIBRARY_PATH="\$LIBTORCH_LIB:\${LD_LIBRARY_PATH:-}"
fi

java -Djava.library.path="\$BUILD_DIR" TorchJNI
echo "===================="
RUNSH
    fi

    chmod +x "$run_file"
    ok "run.sh generated"
}

# ─────────────────────────────────────────────────────────────────────────────
#  16. GENERATE clean.sh
# ─────────────────────────────────────────────────────────────────────────────
generate_clean_sh() {
    local clean_file="${INSTALL_DIR}/clean.sh"
    cat > "$clean_file" <<'CLEANSH'
#!/usr/bin/env bash
# clean.sh — Remove build artifacts (optionally third_party too).
set -euo pipefail
DIR="$(cd "$(dirname "$0")" && pwd)"

echo "WARNING"
echo "This removes:"
echo "  build files"
echo "  generated binaries"
echo ""
read -rp "Continue? [y/n]: " ans
[[ "$ans" =~ ^[Yy]$ ]] || { echo "Aborted."; exit 0; }

echo "Cleaning build/..."
rm -rf "$DIR/build"/*
echo "[OK] build/ cleaned."

echo ""
read -rp "Full reset? Remove third_party/libtorch and third_party/cpp-tiktoken? [y/n]: " full
if [[ "$full" =~ ^[Yy]$ ]]; then
    rm -rf "$DIR/third_party/libtorch"
    rm -rf "$DIR/third_party/cpp-tiktoken"
    echo "[OK] third_party/ cleaned."
fi

echo "Done."
CLEANSH
    chmod +x "$clean_file"
    ok "clean.sh generated"
}

# ─────────────────────────────────────────────────────────────────────────────
#  17. GENERATE README.md
# ─────────────────────────────────────────────────────────────────────────────
generate_readme() {
    local readme="${INSTALL_DIR}/README.md"
    local tiktoken_status="Disabled"
    [[ $TIKTOKEN_ENABLED -eq 1 ]] && tiktoken_status="Enabled"

    cat > "$readme" <<README
# PyTorch Native Development Project

Auto-generated by **install_pytorch_cpp_java.sh** v${SCRIPT_VERSION}.

---

## Installation Summary

| Item | Value |
|------|-------|
| OS | ${OS_TYPE} |
| Architecture | ${ARCH} |
| Language | ${LANG_CHOICE} |
| PyTorch Version | ${PYTORCH_VERSION} |
| Build Type | ${PYTORCH_BUILD} |
| Compute Platform | ${COMPUTE} |
| Build Mode | ${BUILD_MODE} |
| Tokenizer (cpp-tiktoken) | ${tiktoken_status} |
| Compiler | ${COMPILER} |
| CMake | ${CMAKE_VER} |
| Install Path | ${INSTALL_DIR} |

### LibTorch

- **Version:** ${PYTORCH_VERSION}
- **Compute:** ${COMPUTE}
- **Download URL:** ${LIBTORCH_URL}
- **Location:** ${INSTALL_DIR}/third_party/libtorch
- **Headers:** ${INSTALL_DIR}/third_party/libtorch/include
- **Libraries:** ${INSTALL_DIR}/third_party/libtorch/lib

$(if [[ $TIKTOKEN_ENABLED -eq 1 ]]; then echo "### Tokenizer

- **Source:** https://github.com/gh-markt/cpp-tiktoken.git
- **Location:** ${INSTALL_DIR}/third_party/cpp-tiktoken"; fi)

---

## Project Structure

\`\`\`
pytorch_native_project/
$(if [[ "$LANG_CHOICE" == "cpp" ]]; then cat <<STRUCT
├── CMakeLists.txt        Build system
├── main.cpp              PyTorch + tiktoken integration test
├── run.sh                Automatic build and execution
├── clean.sh              Reset project
├── README.md             This file
├── install.log           Installer log
├── build/                Compiled output
└── third_party/
    ├── libtorch/         PyTorch C++ library
$([ $TIKTOKEN_ENABLED -eq 1 ] && echo "    └── cpp-tiktoken/     Tokenizer library" || true)
STRUCT
else cat <<STRUCT
├── CMakeLists.txt        Build system (JNI)
├── run.sh                Build and run
├── clean.sh              Reset project
├── README.md             This file
├── install.log           Installer log
├── build/                Compiled JNI library
├── third_party/
│   └── libtorch/         PyTorch C++ library
└── java/
    ├── TorchJNI.java     Java JNI interface class
    └── native/
        └── torch_jni.cpp Native C++ implementation
STRUCT
fi)
\`\`\`

---

## Build Instructions

\`\`\`bash
cd ${INSTALL_DIR}
./run.sh
\`\`\`

## Manual Build

\`\`\`bash
mkdir -p build && cd build
cmake .. -DCMAKE_BUILD_TYPE=${BUILD_MODE}
cmake --build . --parallel
\`\`\`

$(if [[ "$LANG_CHOICE" == "java" ]]; then echo "## Java Compilation

\`\`\`bash
cd java
javac TorchJNI.java
java -Djava.library.path=../build TorchJNI
\`\`\`"; fi)

## Cleanup

\`\`\`bash
./clean.sh
\`\`\`

---

## File Reference

| File | Purpose |
|------|---------|
| CMakeLists.txt | CMake build configuration |
$(if [[ "$LANG_CHOICE" == "cpp" ]]; then echo "| main.cpp | PyTorch integration test |"; fi)
$(if [[ "$LANG_CHOICE" == "java" ]]; then echo "| java/TorchJNI.java | Java JNI class |
| java/native/torch_jni.cpp | C++ JNI implementation |"; fi)
| run.sh | Automated build + run |
| clean.sh | Clean build artifacts |
| install.log | Installer activity log |
| third_party/libtorch | LibTorch (PyTorch C++ library) |
$(if [[ $TIKTOKEN_ENABLED -eq 1 ]]; then echo "| third_party/cpp-tiktoken | cpp-tiktoken tokenizer |"; fi)

---

*Generated by install_pytorch_cpp_java.sh — $(date)*
README
    ok "README.md generated"
}

# ─────────────────────────────────────────────────────────────────────────────
#  18. VS CODE SUPPORT
# ─────────────────────────────────────────────────────────────────────────────
generate_vscode() {
    local vsc_dir="${INSTALL_DIR}/.vscode"
    mkdir -p "$vsc_dir"

    # settings.json
    cat > "${vsc_dir}/settings.json" <<JSON
{
    "cmake.buildDirectory": "\${workspaceFolder}/build",
    "cmake.configureArgs": ["-DCMAKE_BUILD_TYPE=${BUILD_MODE}"],
    "files.associations": {
        "*.cpp": "cpp",
        "*.hpp": "cpp",
        "*.h": "cpp"
    },
    "editor.tabSize": 4,
    "editor.formatOnSave": true
}
JSON

    # tasks.json
    cat > "${vsc_dir}/tasks.json" <<JSON
{
    "version": "2.0.0",
    "tasks": [
        {
            "label": "CMake Configure",
            "type": "shell",
            "command": "cmake -S . -B build -DCMAKE_BUILD_TYPE=${BUILD_MODE}",
            "group": "build",
            "presentation": { "reveal": "always" }
        },
        {
            "label": "CMake Build",
            "type": "shell",
            "command": "cmake --build build --parallel",
            "group": { "kind": "build", "isDefault": true },
            "presentation": { "reveal": "always" }
        },
        {
            "label": "Run (run.sh)",
            "type": "shell",
            "command": "./run.sh",
            "group": "test",
            "presentation": { "reveal": "always" }
        },
        {
            "label": "Clean",
            "type": "shell",
            "command": "./clean.sh",
            "group": "none",
            "presentation": { "reveal": "always" }
        }
    ]
}
JSON

    # c_cpp_properties.json
    local tiktoken_inc=""
    if [[ $TIKTOKEN_ENABLED -eq 1 ]]; then
        tiktoken_inc=',
                "${workspaceFolder}/third_party/cpp-tiktoken/include"'
    fi

    cat > "${vsc_dir}/c_cpp_properties.json" <<JSON
{
    "configurations": [
        {
            "name": "Linux",
            "includePath": [
                "\${workspaceFolder}/**",
                "\${workspaceFolder}/third_party/libtorch/include",
                "\${workspaceFolder}/third_party/libtorch/include/torch/csrc/api/include"${tiktoken_inc}
            ],
            "defines": [],
            "compilerPath": "$(command -v g++ 2>/dev/null || command -v clang++ 2>/dev/null || echo "/usr/bin/g++")",
            "cStandard": "c17",
            "cppStandard": "c++17",
            "intelliSenseMode": "linux-gcc-x64"
        }
    ],
    "version": 4
}
JSON
    ok ".vscode/ support files generated"
}

# ─────────────────────────────────────────────────────────────────────────────
#  20. FINAL BUILD TEST
# ─────────────────────────────────────────────────────────────────────────────
run_build_test() {
    header "Running Build Test"
    local build_dir="${INSTALL_DIR}/build"
    mkdir -p "$build_dir"
    cd "$build_dir"

    info "Running cmake configure..."
    if cmake .. -DCMAKE_BUILD_TYPE="$BUILD_MODE" >> "$LOG_FILE" 2>&1; then
        log_ok "CMake configure"
    else
        log_err "CMake configure FAILED"
        warn "CMake configure failed. Check $LOG_FILE for details."
        warn "You can still run ./run.sh after resolving any issues."
        cd - >/dev/null
        return
    fi

    info "Building..."
    local jobs
    jobs=$(nproc 2>/dev/null || sysctl -n hw.logicalcpu 2>/dev/null || echo 4)
    if cmake --build . --parallel "$jobs" >> "$LOG_FILE" 2>&1; then
        log_ok "Build successful"
        ok "Build successful."
    else
        log_err "Build FAILED"
        warn "Build failed. Check $LOG_FILE for details."
        warn "Common fixes:"
        warn "  - Ensure the LibTorch URL matches your OS/compute platform."
        warn "  - On Linux: export LD_LIBRARY_PATH=\$LD_LIBRARY_PATH:third_party/libtorch/lib"
        warn "  - On macOS: export DYLD_LIBRARY_PATH=\$DYLD_LIBRARY_PATH:third_party/libtorch/lib"
    fi
    cd - >/dev/null
}

# ─────────────────────────────────────────────────────────────────────────────
#  SUMMARY PRINT
# ─────────────────────────────────────────────────────────────────────────────
print_summary() {
    local tiktoken_status="Disabled"
    [[ $TIKTOKEN_ENABLED -eq 1 ]] && tiktoken_status="Enabled"

    echo ""
    echo "================================"
    echo " INSTALLATION COMPLETE"
    echo "================================"
    echo ""
    echo " Project:    $INSTALL_DIR"
    echo " Language:   $LANG_CHOICE"
    echo " PyTorch:    $PYTORCH_VERSION ($COMPUTE)"
    echo " Build mode: $BUILD_MODE"
    echo " Tokenizer:  $tiktoken_status"
    echo " Log:        $LOG_FILE"
    echo ""
    echo " Paths:"
    echo "   LibTorch headers : $INSTALL_DIR/third_party/libtorch/include"
    echo "   LibTorch libs    : $INSTALL_DIR/third_party/libtorch/lib"
    [[ $TIKTOKEN_ENABLED -eq 1 ]] && \
        echo "   cpp-tiktoken     : $INSTALL_DIR/third_party/cpp-tiktoken"
    echo ""
    echo " Run:"
    echo "   cd $INSTALL_DIR"
    echo "   ./run.sh"
    echo ""
    if [[ "$OS_TYPE" == "linux" ]]; then
        echo " Tip (Linux — add to ~/.bashrc):"
        echo "   export LD_LIBRARY_PATH=\$LD_LIBRARY_PATH:$INSTALL_DIR/third_party/libtorch/lib"
        echo ""
    elif [[ "$OS_TYPE" == "macos" ]]; then
        echo " Tip (macOS — add to ~/.zshrc or ~/.bashrc):"
        echo "   export DYLD_LIBRARY_PATH=\$DYLD_LIBRARY_PATH:$INSTALL_DIR/third_party/libtorch/lib"
        echo ""
    fi
    echo "================================"
}

# ─────────────────────────────────────────────────────────────────────────────
#  MAIN
# ─────────────────────────────────────────────────────────────────────────────
main() {
    # ── Phase 1: Detect system ────────────────────────────────────────────────
    detect_system

    # ── Phase 3-8: Questionnaire ──────────────────────────────────────────────
    ask_pytorch_build
    confirm_os
    ask_language

    # Phase 2: Check only tools the chosen language needs (runs after language selection)
    check_dependencies

    ask_compute
    ask_build_mode
    ask_install_dir
    ask_tiktoken

    # ── Initialise log file ───────────────────────────────────────────────────
    mkdir -p "$INSTALL_DIR"
    LOG_FILE="${INSTALL_DIR}/install.log"
    : > "$LOG_FILE"
    log_info "Installer started: $(date)"
    log_info "OS: $OS_TYPE | Arch: $ARCH | Compiler: $COMPILER"
    log_info "Language: $LANG_CHOICE | Compute: $COMPUTE | Build: $BUILD_MODE"
    log_info "PyTorch: $PYTORCH_VERSION ($PYTORCH_BUILD)"

    # ── Phase 9: LibTorch ─────────────────────────────────────────────────────
    install_libtorch

    # ── Phase 10: Tokenizer ───────────────────────────────────────────────────
    install_tiktoken

    # ── Phase 11: Directories ────────────────────────────────────────────────
    create_dirs

    # ── Phase 12: CMakeLists.txt ──────────────────────────────────────────────
    header "Generating CMakeLists.txt"
    if [[ "$LANG_CHOICE" == "cpp" ]]; then
        generate_cmakelists_cpp
    else
        generate_cmakelists_java
    fi

    # ── Phase 13/14: Source files ────────────────────────────────────────────
    if [[ "$LANG_CHOICE" == "cpp" ]]; then
        header "Generating main.cpp"
        generate_main_cpp
    else
        header "Generating Java JNI files"
        generate_java_files
    fi

    # ── Phase 15: run.sh ─────────────────────────────────────────────────────
    header "Generating run.sh"
    generate_run_sh

    # ── Phase 16: clean.sh ───────────────────────────────────────────────────
    header "Generating clean.sh"
    generate_clean_sh

    # ── Phase 17: README.md ───────────────────────────────────────────────────
    header "Generating README.md"
    generate_readme

    # ── Phase 18: VS Code ────────────────────────────────────────────────────
    header "Generating VS Code support"
    generate_vscode

    # ── Phase 20: Build test ─────────────────────────────────────────────────
    echo ""
    read -rp "Run build test now? [y/n]: " do_build
    if [[ "$do_build" =~ ^[Yy]$ ]]; then
        run_build_test
    else
        info "Skipping build test. Run ./run.sh when ready."
    fi

    log_info "Installation complete: $(date)"

    # ── Summary ───────────────────────────────────────────────────────────────
    print_summary
}

main "$@"