# PinOLS

![C++20](https://img.shields.io/badge/C%2B%2B-20-blue.svg) ![License: GPLv3](https://img.shields.io/badge/License-GPLv3-blue.svg) ![Platforms](https://img.shields.io/badge/Platform-Linux%20%7C%20macOS%20%7C%20Windows-lightgrey.svg) ![ImGui Docking](https://img.shields.io/badge/ImGui-Docking%20Branch-green.svg)

PinOLS is an open-source ECU map editor and binary analysis tool written in modern C++ (C++20). It aims to be a fast, cross-platform, and extensible alternative to discontinued tuning software.

## Overview

PinOLS provides a focused set of tools for inspecting, editing, and analyzing ECU binaries. It is designed for performance and interactivity, offering GPU-accelerated plotting and a dockable GUI for efficient workflows.

Key highlights:
- High-performance single-file C++20 application
- Cross-platform: Linux, macOS, and Windows
- Extensible plugin architecture for checksums, ECU definitions, and formats

## Features

- Core editing: 16-bit binary editing, inline cell edits, undo/redo history, copy/paste using tab-separated values
- Visualization: 2D plots (ImPlot), 3D mesh viewer with orbit camera, synchronized hex editor
- Automated map detection: 2D/3D maps, axes and table detection, map browser with metadata
- Search: value, hex bytes, byte sequence and absolute address search with navigation
- Analysis: file statistics, histograms, diff highlighting, split-screen compare
- Smoothing and interpolation: linear, moving average, Gaussian, Catmull–Rom spline
- Engineering conveniences: factor/offset/unit preview and conversion
- Projects: save/load sessions (maps, bookmarks, notes, edit history)
- ECU ecosystem: support for common vendors and a plugin checksum framework
- Standards: A2L / DAMOS parser support (map definitions)
- UI: dockable ImGui layout with customizable panels and productivity shortcuts

## Dependencies

### System packages (examples)

- Arch Linux: sudo pacman -S gcc glfw-x11 mesa nlohmann-json
- Ubuntu/Debian: sudo apt install build-essential libglfw3-dev libgl1-mesa-dev nlohmann-json3-dev
- Fedora: sudo dnf install gcc-c++ glfw-devel mesa-libGL-devel json-devel
- macOS: brew install glfw nlohmann-json
- Windows: use vcpkg: vcpkg install glfw3 nlohmann-json opengl

### Bundled libraries
PinOLS vendors a small set of libraries that are auto-cloned and built as part of the project:

- Dear ImGui — Immediate-mode GUI (https://github.com/ocornut/imgui)
- ImPlot — Plotting library (https://github.com/epezent/implot)

## Building from source

1. Clone the repository:

   git clone https://github.com/Nedjmeddine-moh/Pinols.git
   cd Pinols

2. Prepare bundled dependencies (one-time):

   mkdir -p deps
   git clone --depth 1 https://github.com/ocornut/imgui.git deps/imgui
   git clone --depth 1 https://github.com/epezent/implot.git deps/implot

3. Build (Makefile):

   make

4. Run the application:

   ./build/pinols

Makefile targets:

- make       — compile PinOLS
- make run   — compile and launch
- make clean — remove build artifacts
- make distclean — remove build and dependencies

## Project structure

pinols/
├── pinols.cpp          # Single-file application source
├── Makefile            # Build configuration
├── README.md           # Project documentation
├── LICENSE             # GNU GPL v3
└── deps/
    ├── imgui/          # Dear ImGui sources
    └── implot/         # ImPlot sources

## Usage & Shortcuts

Common shortcuts:
- Ctrl+N — New document
- Ctrl+O — Open file
- Ctrl+S — Save binary
- Ctrl+W — Close tab
- Ctrl+Z — Undo
- Ctrl+Y — Redo
- Ctrl+F — Find by value
- Ctrl+H — Find by hex
- E      — Edit selected cell

The interface is fully dockable. Panels can be rearranged by dragging window titles.

## Plugin development example

Plugins are plain C++ objects or functors registered at runtime. Example (illustrative):

```cpp
// Example: simple checksum plugin
struct Plugin {
    std::string name;
    std::string type; // e.g. "checksum"
    std::function<bool(std::vector<uint8_t>&)> checksum_fn;
};

Plugin my_checksum;
my_checksum.name = "Example ECU Checksum";
my_checksum.type = "checksum";
my_checksum.checksum_fn = [](std::vector<uint8_t>& data) -> bool {
    // Implement checksum algorithm
    return true;
};
plugin_mgr.plugins.push_back(std::move(my_checksum));
```

## Contributing

Contributions are welcome. If you plan to contribute, please:

1. Open an issue to discuss large changes or new features.
2. Fork the repository and create a branch for your work.
3. Submit a pull request with a clear description and tests where applicable.

Please follow good commit hygiene and include a short description of changes in your PR.

## License

This project is licensed under the GNU General Public License v3.0. See the LICENSE file for details.

## Acknowledgments

- Dear ImGui (Omar Cornut)
- ImPlot (Evan Pezent)
- nlohmann/json (Niels Lohmann)
- The open-source tuning and ECU research communities

Built as an open-source alternative to discontinued tuning software.
