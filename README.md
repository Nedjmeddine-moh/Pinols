&lt;p align="center"&gt;
  &lt;img src="https://img.shields.io/badge/C%2B%2B-20-blue.svg" alt="C++20"&gt;
  &lt;img src="https://img.shields.io/badge/License-GPLv3-blue.svg" alt="GPL v3"&gt;
  &lt;img src="https://img.shields.io/badge/Platform-Linux%20%7C%20macOS%20%7C%20Windows-lightgrey.svg" alt="Platforms"&gt;
  &lt;img src="https://img.shields.io/badge/ImGui-Docking%20Branch-green.svg" alt="ImGui Docking"&gt;
&lt;/p&gt;

&lt;h1 align="center"&gt;PinOLS&lt;/h1&gt;
&lt;p align="center"&gt;&lt;strong&gt;Professional ECU Map Editor & Binary Analysis Tool&lt;/strong&gt;&lt;/p&gt;
&lt;p align="center"&gt;
  A modern, high-performance replacement for discontinued tuning software.&lt;br&gt;
  Single-file C++20. GPU-accelerated. Cross-platform. Extensible.
&lt;/p&gt;

---

## 🚀 Features

| Category | Capabilities |
|----------|-------------|
| **Core Editing** | 16-bit binary editing, inline cell editing, undo/redo (100 levels), copy/paste with tab-separated values |
| **Visualization** | 2D line plots with ImPlot, real-time 3D mesh renderer with orbit camera, synchronized hex editor |
| **Map Detection** | Automatic ECU map detection (2D/3D scalars, axes, tables), map browser panel with metadata |
| **Search** | Find by value, hex bytes, byte sequences, or absolute address — with next/previous navigation |
| **Analysis** | File statistics, histograms, difference highlighting (red/blue), split-screen compare mode |
| **Smoothing** | Linear interpolation, moving average, Gaussian blur, Catmull-Rom spline |
| **Engineering** | Real-time factor/offset/unit conversion with preview |
| **Projects** | Save/load complete sessions including all maps, bookmarks, notes, and edit history |
| **ECU Support** | Auto-detection for Bosch, Siemens, Delphi, Magneti Marelli, Continental, Denso |
| **Checksums** | Automatic checksum correction framework with plugin architecture |
| **Extensibility** | Plugin system for checksum modules, ECU definitions, import/export formats |
| **Standards** | A2L/DAMOS map definition file support (parser included) |
| **Interface** | Dockable ImGui layout with customizable panels, WinOLS-style shortcuts |

---

## 📦 Dependencies

### System Packages

| Distro | Command |
|--------|---------|
| **Arch Linux** | `sudo pacman -S gcc glfw-x11 mesa nlohmann-json` |
| **Ubuntu/Debian** | `sudo apt install build-essential libglfw3-dev libgl1-mesa-dev nlohmann-json3-dev` |
| **Fedora** | `sudo dnf install gcc-c++ glfw-devel mesa-libGL-devel json-devel` |
| **macOS** | `brew install glfw nlohmann-json` |
| **Windows** | Use vcpkg: `vcpkg install glfw3 nlohmann-json opengl` |

### Bundled Source Libraries (auto-cloned)

These are compiled directly into PinOLS — no system installation needed:

- **[Dear ImGui](https://github.com/ocornut/imgui)** — Immediate-mode GUI
- **[ImPlot](https://github.com/epezent/implot)** — GPU-accelerated plotting

---

## 🔧 Building from Source

```bash
# 1. Clone or create your project directory
mkdir -p ~/pinols && cd ~/pinols

# 2. Get ImGui and ImPlot (one-time setup)
mkdir -p deps
git clone --depth 1 https://github.com/ocornut/imgui.git deps/imgui
git clone --depth 1 https://github.com/epezent/implot.git deps/implot

# 3. Build
make

# 4. Run
./build/pinols

Makefile Targets:

| Command          | Description                                       |
| ---------------- | ------------------------------------------------- |
| `make`           | Compile PinOLS                                    |
| `make run`       | Compile and launch                                |
| `make clean`     | Remove build artifacts                            |
| `make distclean` | Remove build + dependencies (re-clone next build) |

🎮 Keyboard Shortcuts:

| Shortcut   | Action               |
| ---------- | -------------------- |
| `Ctrl + N` | New document         |
| `Ctrl + O` | Open file            |
| `Ctrl + S` | Save binary          |
| `Ctrl + W` | Close current tab    |
| `Ctrl + Z` | Undo                 |
| `Ctrl + Y` | Redo                 |
| `Ctrl + F` | Find by value        |
| `Ctrl + H` | Find by hex          |
| `E`        | Edit selected cell   |
| `%`        | Value changer dialog |

🗂️ Project Structure:

pinols/
├── pinols.cpp          # Single-file application (~3000 lines)
├── Makefile            # Build configuration
├── README.md           # This file
├── LICENSE             # GNU GPL v3
└── deps/
    ├── imgui/          # Dear ImGui source
    └── implot/         # ImPlot source
    
🖥️ User Interface:

┌─────────────────────────────────────────────────────────────┐
│  File  Edit  View  Options                    [Tab1][Tab2]  │
├──────────┬──────────┬───────────────────────────────────────┤
│          │          │                                       │
│  Map     │  Text    │           2D Graph                    │
│  Browser │  Grid    │                                       │
│          │          │                                       │
├──────────┤          ├───────────────────────────────────────┤
│  Hex     │          │           3D Viewer                   │
│  Editor  │          │         (OpenGL mesh)                 │
│          │          │                                       │
├──────────┴──────────┴───────────────────────────────────────┤
│  Status: Ready | Maps: 12 | Diffs: 47 | Checksum: Valid     │
└─────────────────────────────────────────────────────────────┘
All panels are dockable and resizable. Drag any window title to rearrange.

🔌 Plugin Development

Plugins are C++ functors registered at runtime:

// Example: Custom checksum plugin
Plugin my_checksum;
my_checksum.name = "My ECU Checksum";
my_checksum.type = "checksum";
my_checksum.checksum_fn = [](std::vector<uint8_t>& data) -> bool {
    // Your algorithm here
    return true;
};
plugin_mgr.plugins.push_back(my_checksum);

📜 License:
PinOLS is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License v3.0 as published by the Free Software Foundation.
See LICENSE for the full text.

🤝 Contributing
Pull requests welcome. Areas of active development:
[ ] FBO-based 3D viewport for proper ImGui integration
[ ] Additional ECU profiles (Hitachi, JECS, Keihin)
[ ] CAN bus live tuning interface
[ ] Python scripting API
[ ] Windows installer / macOS .app bundle

🙏 Acknowledgments
Omar Cornut for Dear ImGui
Evan Pezent for ImPlot
Niels Lohmann for JSON library
The open-source tuning community
<p align="center">
  <sub>Built with hate for discontinued software and love for open standards.</sub>
</p>
```
To save it on your Arch machine, run:

cat > ~/pinols/README.md << 'EOF'
[paste the entire content above here]
EOF

Or open nano ~/pinols/README.md, paste, and save with Ctrl+O, Enter, Ctrl+X.
