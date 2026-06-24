# PyTorch Native Development Installer

`install_pytorch_cpp_java.sh` — a single Bash script that builds a complete, ready-to-run native PyTorch development environment from scratch. No manual CMake wrangling, no hunting for LibTorch URLs, no copy-pasting JNI boilerplate.

---

## Supported Platforms

| Platform | Method |
|----------|--------|
| Linux (Debian, Ubuntu, Arch, Fedora, …) | Run directly |
| macOS | Run directly (Homebrew recommended) |
| Windows | Git Bash or WSL |

Architectures: `x86_64`, `arm64` / Apple Silicon.

---

## Supported Development Environments

| Environment | What gets generated |
|-------------|---------------------|
| **C++ / LibTorch** | `CMakeLists.txt`, `main.cpp`, `run.sh`, `clean.sh`, `.vscode/` |
| **Java JNI + LibTorch** | `CMakeLists.txt`, `TorchJNI.java`, `torch_jni.cpp`, `run.sh`, `clean.sh`, `.vscode/` |

Only files relevant to your chosen language are created — the installer never creates Java files when you pick C++ and vice versa.

---

## Quick Start

```bash
chmod +x install_pytorch_cpp_java.sh
./install_pytorch_cpp_java.sh
```

Then follow the interactive prompts. When the installer finishes:

```bash
cd ~/pytorch_native_project
./run.sh
```

---

## What the Installer Does, Step by Step

### 1 — System Detection

Before asking anything the installer scans your machine and prints a summary:

```
========================================
 PyTorch Native Development Installer
========================================

OS:           LINUX (x86_64)
CPU:          Intel Core i7-12700H
RAM:          16.0 GB
Disk (free):  120G
Compiler:     g++ 12.3.0
CMake:        3.27.4
CUDA:         CUDA 12.6
Java JDK:     Not found

========================================
```

Detected items: OS and architecture, CPU model, total RAM, free disk space, C++ compiler and version, CMake version, CUDA availability (via `nvcc`), Java JDK availability.

### 2 — Dependency Check (language-aware)

Dependencies are checked **after** you select a language so the installer only flags what your chosen mode actually needs.

**C++ mode requires:** `git`, `cmake`, `g++` or `clang++`, `make` or `ninja`, `curl` or `wget`, `unzip` (or PowerShell / Python as fallback on Windows).

**Java mode requires:** everything above **plus** a JDK (`javac`).

If something is missing the installer lists it by name and offers to install it automatically using your system's package manager (`apt-get`, `dnf`, `pacman`, `brew`, `choco`, `scoop`, or `winget`). You can decline and install manually instead — the installer will not proceed until all required tools are present.

### 3 — Interactive Questionnaire

The installer asks six questions before downloading or writing anything:

| # | Question | Options |
|---|----------|---------|
| 1 | **PyTorch build** | Stable (2.4.0), Nightly, Custom version |
| 2 | **OS confirmation** | Confirm detected OS or abort |
| 3 | **Development language** | C++ or Java JNI |
| 4 | **Compute platform** | CPU, CUDA 12.6, CUDA 13.0, CUDA 13.2 |
| 5 | **Build mode** | Debug or Release |
| 6 | **Install directory** | Default `~/pytorch_native_project` or custom path |

C++ users also get asked whether to include the optional **cpp-tiktoken** tokenizer.

If you select a CUDA version but `nvcc` is not found on your machine, the installer warns you and offers a CPU fallback rather than downloading an incompatible package.

### 4 — LibTorch Download

The installer constructs the correct LibTorch download URL for your OS, architecture, compute platform, and version, then downloads and extracts it automatically:

```
third_party/libtorch/
├── include/        ← headers
├── lib/            ← shared libraries
└── share/cmake/    ← CMake find_package support
```

On Windows, if `unzip` is not installed, extraction falls back to PowerShell's `Expand-Archive` or Python's built-in `zipfile` module — no manual installation required.

### 5 — Optional: cpp-tiktoken Tokenizer (C++ only)

If enabled, the installer clones `https://github.com/gh-markt/cpp-tiktoken` into `third_party/cpp-tiktoken` and wires it into CMake automatically. If you re-run the installer with it already present, it runs `git pull` instead of re-cloning.

### 6 — Project File Generation

All source files, build scripts, and editor configuration are generated automatically based on your answers. Nothing is hardcoded — paths, versions, and feature flags are written in from the values you provided.

### 7 — Optional Build Test

At the end the installer offers to run a full build immediately. If you accept, it runs `cmake` + `cmake --build` and reports whether the build succeeded, with a pointer to `install.log` on failure.

---

## Generated Project Structure

### C++ project

```
pytorch_native_project/
├── CMakeLists.txt          Build system
├── main.cpp                Integration test (tensor ops + optional tokenizer)
├── run.sh                  Build and run in one command
├── clean.sh                Remove build artifacts
├── README.md               Project-level documentation
├── install.log             Installer activity log
├── build/                  CMake output directory
├── .vscode/
│   ├── settings.json
│   ├── tasks.json
│   └── c_cpp_properties.json
└── third_party/
    ├── libtorch/           PyTorch C++ library
    └── cpp-tiktoken/       Tokenizer (if enabled)
```

### Java JNI project

```
pytorch_native_project/
├── CMakeLists.txt          Build system (JNI shared library)
├── run.sh                  Build native lib, compile Java, run
├── clean.sh                Remove build artifacts
├── README.md               Project-level documentation
├── install.log             Installer activity log
├── build/                  Compiled JNI library output
├── .vscode/
│   ├── settings.json
│   ├── tasks.json
│   └── c_cpp_properties.json
├── third_party/
│   └── libtorch/
└── java/
    ├── TorchJNI.java       Java class with native method declarations
    └── native/
        └── torch_jni.cpp   C++ JNI implementation
```

---

## Generated Files Reference

### `CMakeLists.txt`

Configured for C++17. Uses `find_package(Torch REQUIRED)` pointed at `third_party/libtorch`. In Java mode also uses `find_package(JNI REQUIRED)` and builds a shared library named `torchjni`. cpp-tiktoken is added as a subdirectory and linked when enabled. Includes a MSVC post-build step that copies the required `.dll` files next to the executable on Windows.

### `main.cpp` (C++ only)

A self-contained integration test that:
- Detects CUDA and selects the appropriate device
- Creates and prints a 3×3 random tensor
- Runs basic tensor operations (multiplication, reshape, mean, matmul)
- Encodes and decodes a sample string via cpp-tiktoken (when enabled, guarded by `#if __has_include`)

### `TorchJNI.java` + `torch_jni.cpp` (Java only)

`TorchJNI.java` declares two native methods: `testTensor()` and `addTensors(float[], float[])`. It includes a `main()` entry point so you can run it directly with `java`. `torch_jni.cpp` implements both methods using LibTorch — `testTensor` creates a 2×2 random tensor, detects CUDA, and prints results; `addTensors` accepts two float arrays, adds them as tensors, and returns the result as a string back to Java.

### `run.sh`

Runs the full cycle automatically:

**C++ mode:** `mkdir build` → `cmake ..` → `cmake --build .` → runs the binary.

**Java mode:** builds the JNI shared library via CMake, compiles `TorchJNI.java`, then runs it with `-Djava.library.path` pointing at the build directory.

Parallelises the build using `nproc` (Linux) or `sysctl -n hw.logicalcpu` (macOS), with a fallback of 4 jobs.

### `clean.sh`

Two-stage cleanup with confirmation prompts at each stage:
1. Removes `build/*` (compiled output only)
2. Optionally removes `third_party/libtorch` and `third_party/cpp-tiktoken` for a full reset

### `.vscode/`

| File | Purpose |
|------|---------|
| `settings.json` | Sets build directory and build type; associates `.h`/`.hpp` with C++ |
| `tasks.json` | Four tasks: CMake Configure, CMake Build (default), Run, Clean |
| `c_cpp_properties.json` | Points IntelliSense at LibTorch headers and cpp-tiktoken headers |

### `install.log`

Timestamped log of everything the installer did: downloads, versions, paths, errors, and build results. Useful for debugging if a build fails after installation.

---

## After Installation

### Build and run

```bash
cd ~/pytorch_native_project
./run.sh
```

### Rebuild after editing source

`run.sh` always runs CMake before building, so just run it again — CMake will detect what changed and only recompile what is necessary.

### Clean build artifacts

```bash
./clean.sh
```

### Add LibTorch to your library path (recommended)

**Linux:**
```bash
export LD_LIBRARY_PATH=$LD_LIBRARY_PATH:~/pytorch_native_project/third_party/libtorch/lib
```
Add to `~/.bashrc` to make it permanent.

**macOS:**
```bash
export DYLD_LIBRARY_PATH=$DYLD_LIBRARY_PATH:~/pytorch_native_project/third_party/libtorch/lib
```
Add to `~/.zshrc` or `~/.bashrc`.

---

## Requirements Summary

| Tool | Required for | Auto-install |
|------|-------------|--------------|
| `git` | Cloning cpp-tiktoken | Yes |
| `cmake` ≥ 3.18 | Building everything | Yes |
| `g++` / `clang++` | Compiling C++ and JNI | Yes |
| `make` or `ninja` | CMake backend | Yes |
| `curl` or `wget` | Downloading LibTorch | Yes |
| `unzip` | Extracting LibTorch | Yes (or PowerShell/Python fallback) |
| `javac` (JDK) | Java JNI mode only | Yes |

---

## Troubleshooting

**Build fails with "cannot find -ltorch"**
The LibTorch library path is not on the linker search path. Set `LD_LIBRARY_PATH` (Linux) or `DYLD_LIBRARY_PATH` (macOS) as shown above, then re-run `./run.sh`.

**"CUDA not available" at runtime even though I selected CUDA**
Your CUDA driver version may not match the LibTorch CUDA build. Verify with `nvidia-smi`. If the driver is too old, re-run the installer and select a lower CUDA version or CPU.

**PowerShell extraction fails on Windows**
Ensure you are running Git Bash as Administrator, or install `unzip` via `choco install unzip` or `scoop install unzip` and re-run.

**Java `UnsatisfiedLinkError` at runtime**
The JVM cannot find `libtorchjni`. Pass the correct path explicitly:
```bash
java -Djava.library.path=/path/to/pytorch_native_project/build TorchJNI
```

**cmake cannot find Torch**
The `Torch_DIR` is set automatically to `third_party/libtorch/share/cmake/Torch`. If LibTorch extraction was incomplete, delete `third_party/libtorch` and re-run the installer.

---

## Version

Installer version: `1.0.0`
Default stable PyTorch version: `2.4.0`
Supported CUDA targets: `12.6`, `13.0`, `13.2`
