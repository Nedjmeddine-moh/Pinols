// ==================================================================
//  Made by nedjmeddine ;)
//  PinOLS v1.0 — Professional ECU Map Editor
//  Single-file C++20 application using Dear ImGui, ImPlot, OpenGL
//  Feel free to contribute if you'd like
// ==================================================================
//
//  Build:  make
//  Run:    ./build/pinols
//
//  Dependencies (system): glfw, opengl, nlohmann-json
//  Dependencies (source): imgui, implot (in deps/)
//
// ==================================================================

// ------------------------------------------------------------------
//  Configuration & Version
// ------------------------------------------------------------------
#define LINOLS_VERSION "2.0.0"
#define LINOLS_MAX_UNDO 100
#define LINOLS_MAX_TABS 16

// ------------------------------------------------------------------
//  Standard Library Headers
// ------------------------------------------------------------------
#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <ctime>
#include <filesystem>
#include <fstream>
#include <functional>
#include <iomanip>
#include <iostream>
#include <map>
#include <memory>
#include <numeric>
#include <optional>
#include <queue>
#include <random>
#include <sstream>
#include <stack>
#include <string>
#include <thread>
#include <unordered_map>
#include <unordered_set>
#include <vector>

// ------------------------------------------------------------------
//  Third-Party Headers
// ------------------------------------------------------------------
#include "imgui.h"
#include "imgui_impl_glfw.h"
#include "imgui_impl_opengl3.h"
#include "implot.h"
#define GL_GLEXT_PROTOTYPES
#include <GLFW/glfw3.h>
#include <GL/gl.h>
#include <GL/glext.h>
#include <nlohmann/json.hpp>

namespace fs = std::filesystem;
namespace nl = nlohmann;

// ------------------------------------------------------------------
//  Forward Declarations
// ------------------------------------------------------------------
struct AppState;
struct Document;
struct MapRegion;
struct EcuProfile;
struct PluginManager;
struct Project;

// ------------------------------------------------------------------
//  Utility Functions
// ------------------------------------------------------------------
static void glfw_error_callback(int error, const char* desc) {
    std::fprintf(stderr, "GLFW Error %d: %s\n", error, desc);
}

static std::string config_dir() {
    const char* home = std::getenv("HOME");
    if (!home) home = ".";
    fs::path p = fs::path(home) / ".config" / "linols";
    fs::create_directories(p);
    return p.string();
}

static std::string config_file() {
    return config_dir() + "/linols.json";
}

// Base64 encoding/decoding for session persistence
static std::string to_base64(const std::vector<uint8_t>& data) {
    static const char* chars = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    std::string ret;
    int val = 0, valb = -6;
    for (uint8_t c : data) {
        val = (val << 8) + c;
        valb += 8;
        while (valb >= 0) {
            ret.push_back(chars[(val >> valb) & 0x3F]);
            valb -= 6;
        }
    }
    if (valb > -6) ret.push_back(chars[((val << 8) >> (valb + 8)) & 0x3F]);
    while (ret.size() % 4) ret.push_back('=');
    return ret;
}

static std::vector<uint8_t> from_base64(const std::string& encoded) {
    static const std::string chars = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    std::vector<uint8_t> ret;
    std::vector<int> T(256, -1);
    for (int i = 0; i < 64; i++) T[chars[i]] = i;
    int val = 0, valb = -8;
    for (unsigned char c : encoded) {
        if (T[c] == -1) break;
        val = (val << 6) + T[c];
        valb += 6;
        if (valb >= 0) {
            ret.push_back((val >> valb) & 0xFF);
            valb -= 8;
        }
    }
    return ret;
}

// CRC-32 for checksums
static uint32_t crc32_table[256];
static bool crc32_init = false;

static void init_crc32() {
    if (crc32_init) return;
    for (uint32_t i = 0; i < 256; i++) {
        uint32_t c = i;
        for (int j = 0; j < 8; j++)
            c = (c & 1) ? (0xEDB88320 ^ (c >> 1)) : (c >> 1);
        crc32_table[i] = c;
    }
    crc32_init = true;
}

static uint32_t compute_crc32(const std::vector<uint8_t>& data, size_t start = 0, size_t len = 0) {
    init_crc32();
    if (len == 0) len = data.size();
    uint32_t crc = 0xFFFFFFFF;
    for (size_t i = start; i < start + len && i < data.size(); i++)
        crc = crc32_table[(crc ^ data[i]) & 0xFF] ^ (crc >> 8);
    return crc ^ 0xFFFFFFFF;
}

// ------------------------------------------------------------------
//  Math Utilities
// ------------------------------------------------------------------
namespace Math {
    // Linear interpolation
    static float lerp(float a, float b, float t) { return a + (b - a) * t; }

    // Cubic spline interpolation (Catmull-Rom)
    static float catmull_rom(float p0, float p1, float p2, float p3, float t) {
        return 0.5f * ((2.0f * p1) +
                       (-p0 + p2) * t +
                       (2.0f * p0 - 5.0f * p1 + 4.0f * p2 - p3) * t * t +
                       (-p0 + 3.0f * p1 - 3.0f * p2 + p3) * t * t * t);
    }

    // Gaussian kernel
    static float gaussian(float x, float sigma) {
        return std::exp(-(x * x) / (2.0f * sigma * sigma));
    }

    // 1D Gaussian smoothing
    static std::vector<float> gaussian_smooth(const std::vector<float>& data, float sigma) {
        if (sigma <= 0 || data.size() < 3) return data;
        int radius = (int)(sigma * 3.0f);
        std::vector<float> kernel(radius * 2 + 1);
        float sum = 0;
        for (int i = -radius; i <= radius; i++) {
            kernel[i + radius] = gaussian((float)i, sigma);
            sum += kernel[i + radius];
        }
        for (auto& k : kernel) k /= sum;

        std::vector<float> result(data.size());
        for (size_t i = 0; i < data.size(); i++) {
            float val = 0;
            for (int j = -radius; j <= radius; j++) {
                int idx = std::clamp((int)i + j, 0, (int)data.size() - 1);
                val += data[idx] * kernel[j + radius];
            }
            result[i] = val;
        }
        return result;
    }

    // 2D bilinear interpolation
    static float bilinear(float q11, float q12, float q21, float q22, float x, float y) {
        return q11 * (1 - x) * (1 - y) + q21 * x * (1 - y) + q12 * (1 - x) * y + q22 * x * y;
    }
}

// ------------------------------------------------------------------
//  Map Region / ECU Map Detection
// ------------------------------------------------------------------
enum class MapType { Unknown, Scalar, Axis, Map2D, Map3D };

struct MapRegion {
    std::string name;
    MapType type = MapType::Unknown;
    size_t address = 0;
    size_t size = 0;
    int width = 0;      // columns for 2D/3D
    int height = 0;     // rows for 3D
    float factor = 1.0f;
    float offset = 0.0f;
    std::string unit;
    std::string comment;
    bool is_axis = false;
    int axis_for = -1;  // index of map this axis belongs to

    // For 3D maps: Z data, X axis, Y axis
    std::vector<float> axis_x;
    std::vector<float> axis_y;
    std::vector<std::vector<float>> data_z;

    // Engineering values
    float to_engineering(uint16_t raw) const { return raw * factor + offset; }
    uint16_t from_engineering(float eng) const {
        int val = (int)std::round((eng - offset) / factor);
        return (uint16_t)std::clamp(val, 0, 65535);
    }
};

// ------------------------------------------------------------------
//  ECU Profiles
// ------------------------------------------------------------------
enum class EcuManufacturer { Unknown, Bosch, Siemens, Delphi, Marelli, Continental, Denso, MagnetiMarelli };

struct EcuProfile {
    EcuManufacturer manufacturer = EcuManufacturer::Unknown;
    std::string name;
    std::string variant;
    size_t flash_size = 0;
    std::vector<std::pair<size_t, size_t>> checksum_regions;
    std::vector<std::pair<size_t, size_t>> map_regions_hint;

    // Detection heuristics
    static EcuProfile detect(const std::vector<uint8_t>& data);
};

EcuProfile EcuProfile::detect(const std::vector<uint8_t>& data) {
    EcuProfile p;
    p.flash_size = data.size();

    // Bosch ME7 / MED9 signature patterns
    if (data.size() > 0x10000) {
        // Check for Bosch CPU IDs
        if (data[0] == 0x48 && data[1] == 0xE7) {  // C167 family
            p.manufacturer = EcuManufacturer::Bosch;
            p.name = "Bosch ME7.x";
            p.checksum_regions = {{0x0000, 0x7FFF}, {0x8000, 0xFFFF}};
        }
    }

    // Siemens/Continental patterns
    for (size_t i = 0; i < data.size() - 4; i++) {
        if (data[i] == 'S' && data[i+1] == 'I' && data[i+2] == 'E' && data[i+3] == 'M') {
            p.manufacturer = EcuManufacturer::Siemens;
            p.name = "Siemens/Continental";
            break;
        }
    }

    // Delphi patterns
    for (size_t i = 0; i < data.size() - 4; i++) {
        if (data[i] == 'D' && data[i+1] == 'E' && data[i+2] == 'L' && data[i+3] == 'P') {
            p.manufacturer = EcuManufacturer::Delphi;
            p.name = "Delphi";
            break;
        }
    }

    // Marelli patterns
    if (p.manufacturer == EcuManufacturer::Unknown) {
        for (size_t i = 0; i < data.size() - 4; i++) {
            if (data[i] == 'M' && data[i+1] == 'A' && data[i+2] == 'R' && data[i+3] == 'E') {
                p.manufacturer = EcuManufacturer::Marelli;
                p.name = "Magneti Marelli";
                break;
            }
        }
    }

    return p;
}

// ------------------------------------------------------------------
//  Map Detection Engine
// ------------------------------------------------------------------
class MapDetector {
public:
    static std::vector<MapRegion> detect_maps(const std::vector<uint8_t>& data, bool low_high) {
        std::vector<MapRegion> maps;
        if (data.size() < 4) return maps;

        // Scan for potential 2D maps (sequential increasing values followed by data table)
        detect_2d_maps(data, low_high, maps);
        detect_3d_maps(data, low_high, maps);
        detect_axes(data, low_high, maps);

        // Name maps sequentially
        int map_idx = 0, axis_idx = 0;
        for (auto& m : maps) {
            if (m.is_axis) {
                m.name = "Axis_" + std::to_string(axis_idx++);
            } else {
                m.name = "Map_" + std::to_string(map_idx++);
            }
        }

        return maps;
    }

private:
    static void detect_2d_maps(const std::vector<uint8_t>& data, bool low_high, std::vector<MapRegion>& maps) {
        // Look for patterns: axis (8-32 values) followed by data table
        const int MIN_AXIS = 8, MAX_AXIS = 32;
        const int MIN_DATA = 16;

        for (size_t i = 0; i + MIN_AXIS * 2 + MIN_DATA * 2 < data.size(); i += 2) {
            // Check if next N values look like an axis (monotonic or near-monotonic)
            std::vector<uint16_t> candidate;
            for (int j = 0; j < MAX_AXIS * 2 && i + j + 1 < data.size(); j += 2) {
                uint16_t v = low_high ? (((uint16_t)data[i+j+1] << 8) | data[i+j])
                                      : (((uint16_t)data[i+j] << 8) | data[i+j+1]);
                candidate.push_back(v);
            }

            // Check monotonicity
            bool increasing = true, decreasing = true;
            for (size_t j = 1; j < candidate.size(); j++) {
                if (candidate[j] <= candidate[j-1]) increasing = false;
                if (candidate[j] >= candidate[j-1]) decreasing = false;
            }

            if (increasing || decreasing) {
                int axis_len = (int)candidate.size();
                // Check if following data forms a reasonable 2D map
                size_t data_start = i + axis_len * 2;
                if (data_start + MIN_DATA * 2 >= data.size()) continue;

                std::vector<uint16_t> data_vals;
                for (int j = 0; j < MIN_DATA && data_start + j * 2 + 1 < data.size(); j++) {
                    uint16_t v = low_high ? (((uint16_t)data[data_start+j*2+1] << 8) | data[data_start+j*2])
                                          : (((uint16_t)data[data_start+j*2] << 8) | data[data_start+j*2+1]);
                    data_vals.push_back(v);
                }

                // Check data variance (not all same, not all 0xFFFF)
                uint16_t min_v = *std::min_element(data_vals.begin(), data_vals.end());
                uint16_t max_v = *std::max_element(data_vals.begin(), data_vals.end());
                if (max_v - min_v > 10 && max_v < 0xFF00) {
                    MapRegion m;
                    m.type = MapType::Map2D;
                    m.address = i;
                    m.size = axis_len * 2 + axis_len * 2; // axis + data
                    m.width = axis_len;
                    m.height = 1;
                    maps.push_back(m);

                    // Add axis
                    MapRegion axis;
                    axis.type = MapType::Axis;
                    axis.address = i;
                    axis.size = axis_len * 2;
                    axis.width = axis_len;
                    axis.is_axis = true;
                    axis.axis_for = (int)maps.size() - 1;
                    maps.push_back(axis);

                    i += m.size - 2; // skip ahead
                }
            }
        }
    }

    static void detect_3d_maps(const std::vector<uint8_t>& data, bool low_high, std::vector<MapRegion>& maps) {
        // 3D maps: X-axis, Y-axis, then Z-data (width * height)
        // This is a simplified heuristic
    }

    static void detect_axes(const std::vector<uint8_t>& data, bool low_high, std::vector<MapRegion>& maps) {
        // Additional axis detection if needed
        (void)data; (void)low_high; (void)maps;
    }
};

// ------------------------------------------------------------------
//  Document (per-tab data)
// ------------------------------------------------------------------
struct Document {
    std::string file_path;
    std::string display_name;
    std::vector<uint8_t> raw_data;
    std::vector<uint16_t> original_data;
    std::vector<uint16_t> modified_data;

    // Display settings
    int columns = 20;
    int shift_count = 0;
    bool low_high = true;
    bool show_hex = false;

    // 2D/3D view
    int current_frame = 0;
    int red_line = -1;
    bool display_sel = false;
    int sel_start = 0;
    int sel_end = 0;
    int percentage_num = 0;

    // Selection (display indices)
    int selection_start = -1;
    int selection_end = -1;
    bool selecting = false;

    // Cell editing popup
    bool show_edit_popup = false;
    int edit_display_idx = -1;
    char edit_buf[32] = "";

    // Find
    std::vector<int> found_indices;
    int found_counter = 0;

    // Undo / Redo
    std::stack<std::vector<uint16_t>> undo_stack;
    std::stack<std::vector<uint16_t>> redo_stack;

    // Detected maps
    std::vector<MapRegion> maps;
    int selected_map = -1;

    // Bookmarks
    struct Bookmark { size_t address; std::string name; std::string comment; };
    std::vector<Bookmark> bookmarks;

    // Engineering values
    float eng_factor = 1.0f;
    float eng_offset = 0.0f;
    std::string eng_unit = "raw";

    // Hex view scroll
    int hex_scroll_row = 0;

    // 3D view
    float cam_dist = 5.0f;
    float cam_yaw = 45.0f;
    float cam_pitch = 30.0f;
    int selected_3d_cell_x = -1, selected_3d_cell_y = -1;

    // ------------------------------------------------------------------
    void push_undo() {
        undo_stack.push(modified_data);
        if (undo_stack.size() > LINOLS_MAX_UNDO) {
            std::stack<std::vector<uint16_t>> tmp;
            while (undo_stack.size() > 1) { tmp.push(undo_stack.top()); undo_stack.pop(); }
            undo_stack.pop();
            while (!tmp.empty()) { undo_stack.push(tmp.top()); tmp.pop(); }
        }
        redo_stack = std::stack<std::vector<uint16_t>>();
    }

    void undo() {
        if (undo_stack.empty()) return;
        redo_stack.push(modified_data);
        modified_data = undo_stack.top();
        undo_stack.pop();
    }

    void redo() {
        if (redo_stack.empty()) return;
        undo_stack.push(modified_data);
        modified_data = redo_stack.top();
        redo_stack.pop();
    }

    // ------------------------------------------------------------------
    uint16_t get_display_value(int display_idx) const {
        if (display_idx < shift_count) return 0;
        int abs_idx = display_idx - shift_count;
        if (abs_idx < 0 || abs_idx >= (int)modified_data.size()) return 0;
        return modified_data[abs_idx];
    }

    uint16_t get_original_value(int display_idx) const {
        if (display_idx < shift_count) return 0;
        int abs_idx = display_idx - shift_count;
        if (abs_idx < 0 || abs_idx >= (int)original_data.size()) return 0;
        return original_data[abs_idx];
    }

    void set_display_value(int display_idx, uint16_t val) {
        if (display_idx < shift_count) return;
        int abs_idx = display_idx - shift_count;
        if (abs_idx < 0 || abs_idx >= (int)modified_data.size()) return;
        modified_data[abs_idx] = val;
    }

    int display_count() const {
        return shift_count + (int)modified_data.size();
    }

    int total_rows() const {
        int n = display_count();
        return (n + columns - 1) / columns;
    }

    bool is_diff(int display_idx) const {
        if (display_idx < shift_count) return false;
        int abs_idx = display_idx - shift_count;
        if (abs_idx < 0 || abs_idx >= (int)original_data.size()) return false;
        return original_data[abs_idx] != modified_data[abs_idx];
    }

    bool is_found(int display_idx) const {
        for (int idx : found_indices) {
            if (idx + shift_count == display_idx) return true;
        }
        return false;
    }

    void clear_find() {
        found_indices.clear();
        found_counter = 0;
    }

    void find_all(uint16_t val) {
        clear_find();
        for (int i = 0; i < (int)modified_data.size(); i++) {
            if (modified_data[i] == val) found_indices.push_back(i);
        }
    }

    void find_hex(const std::vector<uint8_t>& pattern) {
        clear_find();
        if (pattern.empty() || raw_data.size() < pattern.size()) return;
        for (size_t i = 0; i <= raw_data.size() - pattern.size(); i++) {
            bool match = true;
            for (size_t j = 0; j < pattern.size(); j++) {
                if (raw_data[i + j] != pattern[j]) { match = false; break; }
            }
            if (match) found_indices.push_back((int)i / 2);
        }
    }

    // ------------------------------------------------------------------
    void load_binary(const std::string& path) {
        std::ifstream f(path, std::ios::binary | std::ios::ate);
        if (!f) return;
        auto size = f.tellg();
        f.seekg(0, std::ios::beg);
        raw_data.resize((size_t)size);
        f.read((char*)raw_data.data(), (std::streamsize)size);

        int num_values = (int)size / 2;
        original_data.resize(num_values);
        modified_data.resize(num_values);
        for (int i = 0; i < num_values; i++) {
            uint16_t v = low_high ? (((uint16_t)raw_data[i*2+1] << 8) | raw_data[i*2])
                                  : (((uint16_t)raw_data[i*2] << 8) | raw_data[i*2+1]);
            original_data[i] = v;
            modified_data[i] = v;
        }

        file_path = path;
        display_name = fs::path(path).filename().string();
        shift_count = 0;
        current_frame = 0;
        red_line = -1;
        display_sel = false;
        clear_find();
        undo_stack = {};
        redo_stack = {};

        // Detect maps
        maps = MapDetector::detect_maps(raw_data, low_high);
    }

    void save_binary(const std::string& path) {
        std::ofstream f(path, std::ios::binary);
        if (!f) return;
        for (uint16_t v : modified_data) {
            uint8_t lo = v & 0xFF;
            uint8_t hi = (v >> 8) & 0xFF;
            if (low_high) {
                f.write((char*)&lo, 1);
                f.write((char*)&hi, 1);
            } else {
                f.write((char*)&hi, 1);
                f.write((char*)&lo, 1);
            }
        }
    }

    void import_binary(const std::string& path) {
        std::ifstream f(path, std::ios::binary | std::ios::ate);
        if (!f) return;
        auto size = f.tellg();
        f.seekg(0, std::ios::beg);
        int num_values = (int)size / 2;
        int to_read = std::min(num_values, (int)original_data.size());
        for (int i = 0; i < to_read; i++) {
            uint8_t b[2];
            f.read((char*)b, 2);
            uint16_t v = low_high ? (((uint16_t)b[1] << 8) | b[0]) : (((uint16_t)b[0] << 8) | b[1]);
            modified_data[i] = v;
        }
        clear_find();
    }

    // ------------------------------------------------------------------
    // Smoothing / Interpolation
    // ------------------------------------------------------------------
    void apply_linear_smooth(int start, int end) {
        if (start < 0 || end >= (int)modified_data.size() || start >= end) return;
        push_undo();
        uint16_t v0 = modified_data[start];
        uint16_t v1 = modified_data[end];
        for (int i = start; i <= end; i++) {
            float t = (float)(i - start) / (float)(end - start);
            modified_data[i] = (uint16_t)Math::lerp(v0, v1, t);
        }
    }

    void apply_average_smooth(int start, int end, int window = 3) {
        if (start < 0 || end >= (int)modified_data.size()) return;
        push_undo();
        std::vector<uint16_t> temp = modified_data;
        for (int i = start; i <= end; i++) {
            int w0 = std::max(start, i - window);
            int w1 = std::min(end, i + window);
            float sum = 0;
            for (int j = w0; j <= w1; j++) sum += temp[j];
            modified_data[i] = (uint16_t)(sum / (w1 - w0 + 1));
        }
    }

    void apply_gaussian_smooth(int start, int end, float sigma = 2.0f) {
        if (start < 0 || end >= (int)modified_data.size()) return;
        push_undo();
        std::vector<float> slice;
        for (int i = start; i <= end; i++) slice.push_back((float)modified_data[i]);
        auto smoothed = Math::gaussian_smooth(slice, sigma);
        for (size_t i = 0; i < smoothed.size(); i++)
            modified_data[start + (int)i] = (uint16_t)std::clamp((int)std::round(smoothed[i]), 0, 65535);
    }

    void apply_spline_smooth(int start, int end) {
        if (start < 0 || end >= (int)modified_data.size() || end - start < 4) return;
        push_undo();
        // Simple Catmull-Rom spline interpolation
        for (int i = start + 1; i < end; i++) {
            int idx = i - start;
            float p0 = (idx > 0) ? modified_data[start + idx - 1] : modified_data[start];
            float p1 = modified_data[start + idx];
            float p2 = (idx < end - start) ? modified_data[start + idx + 1] : modified_data[end];
            float p3 = (idx < end - start - 1) ? modified_data[start + idx + 2] : p2;
            // Subsample for smoothness
            // (simplified: just replace with interpolated value)
            modified_data[i] = (uint16_t)Math::catmull_rom(p0, p1, p2, p3, 0.5f);
        }
    }

    // ------------------------------------------------------------------
    // Engineering conversion
    // ------------------------------------------------------------------
    float to_engineering(uint16_t raw) const { return raw * eng_factor + eng_offset; }
    uint16_t from_engineering(float eng) const {
        int val = (int)std::round((eng - eng_offset) / eng_factor);
        return (uint16_t)std::clamp(val, 0, 65535);
    }
};

// ------------------------------------------------------------------
//  Project System
// ------------------------------------------------------------------
struct Project {
    std::string name;
    std::string path;
    std::vector<std::shared_ptr<Document>> documents;
    int active_doc = 0;

    // Metadata
    std::string ecu_type;
    std::string vehicle_info;
    std::string tuner_notes;
    std::vector<std::string> history;

    // Checksums
    struct ChecksumInfo {
        std::string name;
        size_t start, end;
        size_t checksum_addr;
        uint32_t expected_crc;
        bool valid = false;
    };
    std::vector<ChecksumInfo> checksums;

    void add_document(std::shared_ptr<Document> doc) {
        documents.push_back(doc);
        active_doc = (int)documents.size() - 1;
    }

    void remove_document(int idx) {
        if (idx < 0 || idx >= (int)documents.size()) return;
        documents.erase(documents.begin() + idx);
        if (active_doc >= (int)documents.size()) active_doc = (int)documents.size() - 1;
        if (active_doc < 0 && !documents.empty()) active_doc = 0;
    }

    nl::json to_json() const;
    static std::optional<Project> from_json(const nl::json& j);
};

nl::json Project::to_json() const {
    nl::json j;
    j["name"] = name;
    j["ecu_type"] = ecu_type;
    j["vehicle_info"] = vehicle_info;
    j["tuner_notes"] = tuner_notes;
    j["active_doc"] = active_doc;

    nl::json docs = nl::json::array();
    for (const auto& doc : documents) {
        nl::json d;
        d["file_path"] = doc->file_path;
        d["display_name"] = doc->display_name;
        d["original"] = to_base64(std::vector<uint8_t>((uint8_t*)doc->original_data.data(),
            (uint8_t*)doc->original_data.data() + doc->original_data.size() * 2));
        d["modified"] = to_base64(std::vector<uint8_t>((uint8_t*)doc->modified_data.data(),
            (uint8_t*)doc->modified_data.data() + doc->modified_data.size() * 2));
        d["columns"] = doc->columns;
        d["low_high"] = doc->low_high;
        docs.push_back(d);
    }
    j["documents"] = docs;
    return j;
}

std::optional<Project> Project::from_json(const nl::json& j) {
    Project p;
    p.name = j.value("name", "Untitled");
    p.ecu_type = j.value("ecu_type", "");
    p.vehicle_info = j.value("vehicle_info", "");
    p.tuner_notes = j.value("tuner_notes", "");
    p.active_doc = j.value("active_doc", 0);

    for (const auto& jd : j.value("documents", nl::json::array())) {
        auto doc = std::make_shared<Document>();
        doc->file_path = jd.value("file_path", "");
        doc->display_name = jd.value("display_name", "Untitled");
        doc->columns = jd.value("columns", 20);
        doc->low_high = jd.value("low_high", true);

        auto orig_bytes = from_base64(jd.value("original", ""));
        auto mod_bytes = from_base64(jd.value("modified", ""));
        int n = (int)orig_bytes.size() / 2;
        doc->original_data.resize(n);
        doc->modified_data.resize(n);
        for (int i = 0; i < n; i++) {
            doc->original_data[i] = (((uint16_t)orig_bytes[i*2+1] << 8) | orig_bytes[i*2]);
            doc->modified_data[i] = (((uint16_t)mod_bytes[i*2+1] << 8) | mod_bytes[i*2]);
        }
        p.documents.push_back(doc);
    }
    return p;
}

// ------------------------------------------------------------------
//  Plugin Architecture
// ------------------------------------------------------------------
class PluginManager {
public:
    struct Plugin {
        std::string name;
        std::string version;
        std::string type; // "checksum", "ecu_def", "import", "export"
        std::function<bool(std::vector<uint8_t>&)> checksum_fn;
        std::function<std::vector<MapRegion>(const std::vector<uint8_t>&)> ecu_def_fn;
    };

    std::vector<Plugin> plugins;

    void register_builtin_plugins() {
        // Built-in Bosch ME7 checksum
        Plugin bosch_me7;
        bosch_me7.name = "Bosch ME7 Checksum";
        bosch_me7.version = "1.0";
        bosch_me7.type = "checksum";
        bosch_me7.checksum_fn = [](std::vector<uint8_t>& data) -> bool {
            if (data.size() < 0x10000) return false;
            // Simple checksum over first two banks
            uint32_t crc = compute_crc32(data, 0, 0x8000);
            // Store at known location (simplified)
            data[0x7FFC] = (crc >> 24) & 0xFF;
            data[0x7FFD] = (crc >> 16) & 0xFF;
            data[0x7FFE] = (crc >> 8) & 0xFF;
            data[0x7FFF] = crc & 0xFF;
            return true;
        };
        plugins.push_back(bosch_me7);
    }

    bool apply_checksum(const std::string& name, std::vector<uint8_t>& data) {
        for (auto& p : plugins) {
            if (p.name == name && p.checksum_fn) return p.checksum_fn(data);
        }
        return false;
    }
};

// ------------------------------------------------------------------
//  A2L/DAMOS Parser (Simplified)
// ------------------------------------------------------------------
class A2LParser {
public:
    static std::vector<MapRegion> parse(const std::string& path) {
        std::vector<MapRegion> maps;
        std::ifstream f(path);
        if (!f) return maps;

        std::string line;
        MapRegion current;
        bool in_characteristic = false;

        while (std::getline(f, line)) {
            // Very simplified parser - real A2L is much more complex
            if (line.find("CHARACTERISTIC") != std::string::npos) {
                in_characteristic = true;
                current = MapRegion();
            }
            if (in_characteristic) {
                size_t name_pos = line.find("Name");
                if (name_pos != std::string::npos) {
                    // Extract name
                }
                size_t addr_pos = line.find("0x");
                if (addr_pos != std::string::npos) {
                    current.address = std::stoul(line.substr(addr_pos), nullptr, 16);
                }
                if (line.find("END CHARACTERISTIC") != std::string::npos) {
                    in_characteristic = false;
                    maps.push_back(current);
                }
            }
        }
        return maps;
    }
};

// ------------------------------------------------------------------
//  Split-Screen Compare
// ------------------------------------------------------------------
struct CompareView {
    std::shared_ptr<Document> doc_a;
    std::shared_ptr<Document> doc_b;
    bool active = false;
    bool sync_scroll = true;

    void render() {
        if (!doc_a || !doc_b) return;
        // Render side-by-side comparison
        // (implementation in main UI)
    }
};

// ------------------------------------------------------------------
//  Global Application State
// ------------------------------------------------------------------
struct AppState {
    // Window
    int win_w = 1500, win_h = 900;
    bool maximized = false;

    // Documents / Tabs
    std::vector<std::shared_ptr<Document>> documents;
    int active_doc_idx = -1;
    bool show_new_tab = false;

    // Project
    std::optional<Project> project;
    bool show_project_panel = false;

    // Dialogs
    bool show_find = false;
    bool show_find_hex = false;
    bool show_diff = false;
    bool show_value = false;
    bool show_save = false;
    bool show_file_browser = false;
    bool show_address_jump = false;
    bool show_bookmarks = false;
    bool show_stats = false;
    bool show_smooth = false;
    bool show_eng_conv = false;
    bool show_map_browser = false;
    bool show_3d_view = false;
    bool show_hex_view = false;
    bool show_compare = false;
    bool show_plugins = false;
    bool show_ecu_profile = false;
    std::string fb_target;
    char fb_path_buf[1024] = "";

    // Save metadata
    char manufacturer[64] = "";
    char model[64] = "";
    char modification[64] = "";

    // Find state
    char find_buf[32] = "";
    char find_hex_buf[128] = "";
    int find_by_value = 1;
    int find_by_hex = 0;
    int find_by_sequence = 0;
    int find_by_address = 0;

    // Address jump
    char address_buf[16] = "0x0";

    // Smoothing
    int smooth_type = 0; // 0=linear, 1=average, 2=gaussian, 3=spline
    float smooth_sigma = 2.0f;
    int smooth_window = 3;

    // Engineering
    float eng_factor = 1.0f;
    float eng_offset = 0.0f;
    char eng_unit[32] = "raw";

    // Compare
    CompareView compare;

    // Plugins
    PluginManager plugin_mgr;

    // Last directory
    std::string last_dir;

    // 3D view camera
    float cam_dist = 5.0f, cam_yaw = 45.0f, cam_pitch = 30.0f;
    bool cam_drag = false;
    ImVec2 cam_last_mouse;

    // Docking
    bool docking_initialized = false;

    // ------------------------------------------------------------------
    AppState() { plugin_mgr.register_builtin_plugins(); }

    // ------------------------------------------------------------------
    void load_config() {
        try {
            std::ifstream f(config_file());
            if (!f) return;
            nl::json j; f >> j;
            win_w = j.value("win_w", 1500);
            win_h = j.value("win_h", 900);
            last_dir = j.value("last_dir", "");
        } catch (...) {}
    }

    void save_config() {
        try {
            nl::json j;
            j["win_w"] = win_w;
            j["win_h"] = win_h;
            j["last_dir"] = last_dir;
            std::ofstream f(config_file());
            f << j.dump(4);
        } catch (...) {}
    }

    // ------------------------------------------------------------------
    std::shared_ptr<Document> active_doc() {
        if (active_doc_idx < 0 || active_doc_idx >= (int)documents.size()) return nullptr;
        return documents[active_doc_idx];
    }

    void add_document(std::shared_ptr<Document> doc) {
        if ((int)documents.size() >= LINOLS_MAX_TABS) {
            documents.erase(documents.begin()); // remove oldest
        }
        documents.push_back(doc);
        active_doc_idx = (int)documents.size() - 1;
    }

    void close_document(int idx) {
        if (idx < 0 || idx >= (int)documents.size()) return;
        documents.erase(documents.begin() + idx);
        if (active_doc_idx >= (int)documents.size())
            active_doc_idx = (int)documents.size() - 1;
        if (active_doc_idx < 0 && !documents.empty()) active_doc_idx = 0;
    }

    // ------------------------------------------------------------------
    void new_file() {
        auto doc = std::make_shared<Document>();
        doc->display_name = "New " + std::to_string(documents.size() + 1);
        doc->original_data.resize(1024, 0);
        doc->modified_data.resize(1024, 0);
        add_document(doc);
    }

    void open_file(const std::string& path) {
        auto doc = std::make_shared<Document>();
        doc->load_binary(path);
        if (!doc->original_data.empty()) {
            last_dir = fs::path(path).parent_path().string();
            add_document(doc);
        }
    }

    void save_project(const std::string& path) {
        if (!project) project = Project();
        project->name = "LinOLS Project";
        project->documents = documents;
        project->active_doc = active_doc_idx;

        nl::json j = project->to_json();
        std::ofstream f(path);
        f << j.dump(4);
    }

    void load_project(const std::string& path) {
        try {
            std::ifstream f(path);
            if (!f) return;
            nl::json j; f >> j;
            auto p = Project::from_json(j);
            if (p) {
                project = *p;
                documents = project->documents;
                active_doc_idx = project->active_doc;
            }
        } catch (...) {}
    }
};

// ------------------------------------------------------------------
//  3D OpenGL Mesh Renderer
// ------------------------------------------------------------------
class Map3DRenderer {
    GLuint vao = 0, vbo = 0, ebo = 0;
    GLuint shader = 0;
    int mesh_w = 0, mesh_h = 0;

    static const char* vertex_shader;
    static const char* fragment_shader;

public:
    void init() {
        // Compile shaders
        GLuint vs = glCreateShader(GL_VERTEX_SHADER);
        glShaderSource(vs, 1, &vertex_shader, nullptr);
        glCompileShader(vs);

        GLuint fs = glCreateShader(GL_FRAGMENT_SHADER);
        glShaderSource(fs, 1, &fragment_shader, nullptr);
        glCompileShader(fs);

        shader = glCreateProgram();
        glAttachShader(shader, vs);
        glAttachShader(shader, fs);
        glLinkProgram(shader);

        glDeleteShader(vs);
        glDeleteShader(fs);

        glGenVertexArrays(1, &vao);
        glGenBuffers(1, &vbo);
        glGenBuffers(1, &ebo);
    }

    void update_mesh(const MapRegion& map, const std::vector<uint16_t>& data) {
        if (map.width < 2 || map.height < 2) return;
        mesh_w = map.width;
        mesh_h = map.height;

        std::vector<float> vertices;
        std::vector<uint32_t> indices;

        float min_z = 1e9f, max_z = -1e9f;
        for (int y = 0; y < map.height; y++) {
            for (int x = 0; x < map.width; x++) {
                int idx = y * map.width + x;
                float z = (idx < (int)data.size()) ? (float)data[idx] : 0.0f;
                if (z < min_z) min_z = z;
                if (z > max_z) max_z = z;
            }
        }
        float range = max_z - min_z;
        if (range < 1.0f) range = 1.0f;

        for (int y = 0; y < map.height; y++) {
            for (int x = 0; x < map.width; x++) {
                int idx = y * map.width + x;
                float z = (idx < (int)data.size()) ? (float)data[idx] : 0.0f;
                float norm_z = (z - min_z) / range;

                vertices.push_back((float)x / (map.width - 1) - 0.5f);  // x
                vertices.push_back(norm_z);                              // y (height)
                vertices.push_back((float)y / (map.height - 1) - 0.5f); // z
                vertices.push_back(norm_z);                             // color r
                vertices.push_back(0.3f);                              // color g
                vertices.push_back(1.0f - norm_z);                       // color b
            }
        }

        for (int y = 0; y < map.height - 1; y++) {
            for (int x = 0; x < map.width - 1; x++) {
                uint32_t i0 = y * map.width + x;
                uint32_t i1 = i0 + 1;
                uint32_t i2 = (y + 1) * map.width + x;
                uint32_t i3 = i2 + 1;
                indices.push_back(i0); indices.push_back(i2); indices.push_back(i1);
                indices.push_back(i1); indices.push_back(i2); indices.push_back(i3);
            }
        }

        glBindVertexArray(vao);

        glBindBuffer(GL_ARRAY_BUFFER, vbo);
        glBufferData(GL_ARRAY_BUFFER, vertices.size() * sizeof(float), vertices.data(), GL_DYNAMIC_DRAW);

        glBindBuffer(GL_ELEMENT_ARRAY_BUFFER, ebo);
        glBufferData(GL_ELEMENT_ARRAY_BUFFER, indices.size() * sizeof(uint32_t), indices.data(), GL_DYNAMIC_DRAW);

        glVertexAttribPointer(0, 3, GL_FLOAT, GL_FALSE, 6 * sizeof(float), (void*)0);
        glEnableVertexAttribArray(0);
        glVertexAttribPointer(1, 3, GL_FLOAT, GL_FALSE, 6 * sizeof(float), (void*)(3 * sizeof(float)));
        glEnableVertexAttribArray(1);

        glBindVertexArray(0);
    }

    void render(const AppState& state, int fb_width, int fb_height) {
        if (mesh_w < 2 || mesh_h < 2) return;

        glUseProgram(shader);

        // MVP matrix
        float aspect = (float)fb_width / (float)fb_height;
        float near = 0.1f, far = 100.0f;
        float fov = 45.0f * 3.14159f / 180.0f;

        // Simple perspective projection
        float proj[16] = {0};
        float f = 1.0f / std::tan(fov / 2.0f);
        proj[0] = f / aspect; proj[5] = f; proj[10] = (far + near) / (near - far);
        proj[11] = -1.0f; proj[14] = (2.0f * far * near) / (near - far);

        // View matrix (orbit camera)
        float cy = std::cos(state.cam_yaw * 3.14159f / 180.0f);
        float sy = std::sin(state.cam_yaw * 3.14159f / 180.0f);
        float cp = std::cos(state.cam_pitch * 3.14159f / 180.0f);
        float sp = std::sin(state.cam_pitch * 3.14159f / 180.0f);

        float cam_x = state.cam_dist * cy * cp;
        float cam_y = state.cam_dist * sp;
        float cam_z = state.cam_dist * sy * cp;

        float view[16] = {
            cy, -sp * sy, -cp * sy, 0,
            0, cp, -sp, 0,
            sy, sp * cy, cp * cy, 0,
            -(cam_x * cy + cam_z * sy), -(cam_x * -sp * sy + cam_y * cp + cam_z * sp * cy), -(cam_x * -cp * sy + cam_y * -sp + cam_z * cp * cy), 1
        };

        GLint proj_loc = glGetUniformLocation(shader, "proj");
        GLint view_loc = glGetUniformLocation(shader, "view");
        GLint model_loc = glGetUniformLocation(shader, "model");

        glUniformMatrix4fv(proj_loc, 1, GL_FALSE, proj);
        glUniformMatrix4fv(view_loc, 1, GL_FALSE, view);

        float model[16] = {
            1,0,0,0, 0,1,0,0, 0,0,1,0, 0,0,0,1
        };
        glUniformMatrix4fv(model_loc, 1, GL_FALSE, model);

        glBindVertexArray(vao);
        glDrawElements(GL_TRIANGLES, (mesh_w - 1) * (mesh_h - 1) * 6, GL_UNSIGNED_INT, 0);
        glBindVertexArray(0);
    }

    void cleanup() {
        if (vao) glDeleteVertexArrays(1, &vao);
        if (vbo) glDeleteBuffers(1, &vbo);
        if (ebo) glDeleteBuffers(1, &ebo);
        if (shader) glDeleteProgram(shader);
    }
};

const char* Map3DRenderer::vertex_shader = R"(
#version 130
in vec3 aPos;
in vec3 aColor;
out vec3 vColor;
uniform mat4 proj;
uniform mat4 view;
uniform mat4 model;
void main() {
    vColor = aColor;
    gl_Position = proj * view * model * vec4(aPos, 1.0);
}
)";

const char* Map3DRenderer::fragment_shader = R"(
#version 130
in vec3 vColor;
out vec4 FragColor;
void main() {
    FragColor = vec4(vColor, 1.0);
}
)";

// ------------------------------------------------------------------
//  UI Components
// ------------------------------------------------------------------
static void ShowFileBrowser(AppState& s) {
    if (!s.show_file_browser) return;
    static std::string current_dir;
    if (current_dir.empty()) current_dir = s.last_dir.empty() ? fs::current_path().string() : s.last_dir;

    ImVec2 center = ImGui::GetMainViewport()->GetCenter();
    ImGui::SetNextWindowPos(center, ImGuiCond_Appearing, ImVec2(0.5f, 0.5f));
    ImGui::SetNextWindowSize(ImVec2(600, 450), ImGuiCond_Appearing);
    if (!ImGui::Begin("File Browser", &s.show_file_browser, ImGuiWindowFlags_NoCollapse)) {
        ImGui::End();
        return;
    }

    ImGui::Text("Directory: %s", current_dir.c_str());
    if (ImGui::Button("Up")) {
        auto p = fs::path(current_dir).parent_path();
        if (!p.empty()) current_dir = p.string();
    }
    ImGui::SameLine();
    if (ImGui::Button("Home")) {
        const char* home = std::getenv("HOME");
        if (home) current_dir = home;
    }
    ImGui::SameLine();
    if (ImGui::Button("Refresh")) {}

    ImGui::Separator();
    ImGui::BeginChild("Files", ImVec2(0, -ImGui::GetFrameHeightWithSpacing() * 3));

    // Quick filter
    static char filter[64] = "";
    ImGui::InputText("Filter", filter, sizeof(filter));

    try {
        for (auto& entry : fs::directory_iterator(current_dir)) {
            std::string name = entry.path().filename().string();
            if (filter[0] != '\0' && name.find(filter) == std::string::npos) continue;

            if (entry.is_directory()) {
                ImGui::PushStyleColor(ImGuiCol_Text, IM_COL32(100, 180, 255, 255));
                if (ImGui::Selectable(("[D] " + name).c_str(), false, ImGuiSelectableFlags_AllowDoubleClick)) {
                    if (ImGui::IsMouseDoubleClicked(0)) current_dir = entry.path().string();
                }
                ImGui::PopStyleColor();
            } else {
                bool is_bin = name.ends_with(".bin") || name.ends_with(".BIN");
                bool is_json = name.ends_with(".json") || name.ends_with(".JSON");
                bool is_a2l = name.ends_with(".a2l") || name.ends_with(".A2L");

                ImVec4 color(0.8f, 0.8f, 0.8f, 1.0f);
                if (is_bin) color = ImVec4(0.4f, 1.0f, 0.4f, 1.0f);
                if (is_json) color = ImVec4(1.0f, 0.8f, 0.2f, 1.0f);
                if (is_a2l) color = ImVec4(0.6f, 0.8f, 1.0f, 1.0f);

                ImGui::PushStyleColor(ImGuiCol_Text, color);
                if (ImGui::Selectable(("[F] " + name).c_str())) {
                    std::string full = entry.path().string();
                    strncpy(s.fb_path_buf, full.c_str(), sizeof(s.fb_path_buf) - 1);
                }
                ImGui::PopStyleColor();
            }
        }
    } catch (...) {
        ImGui::TextColored(ImVec4(1,0.3f,0.3f,1), "Cannot read directory.");
    }
    ImGui::EndChild();

    ImGui::Separator();
    ImGui::InputText("Selected", s.fb_path_buf, sizeof(s.fb_path_buf));

    if (ImGui::Button("OK", ImVec2(120, 0))) {
        s.last_dir = current_dir;
        s.show_file_browser = false;
    }
    ImGui::SameLine();
    if (ImGui::Button("Cancel", ImVec2(120, 0))) {
        s.fb_path_buf[0] = '\0';
        s.show_file_browser = false;
    }
    ImGui::End();
}

static void ShowMapBrowser(AppState& s) {
    if (!s.show_map_browser) return;
    auto doc = s.active_doc();
    if (!doc) return;

    ImGui::SetNextWindowSize(ImVec2(350, 500), ImGuiCond_FirstUseEver);
    if (!ImGui::Begin("Map Browser", &s.show_map_browser)) {
        ImGui::End();
        return;
    }

    ImGui::Text("Detected Maps: %zu", doc->maps.size());
    ImGui::Separator();

    for (size_t i = 0; i < doc->maps.size(); i++) {
        auto& m = doc->maps[i];
        const char* type_str = "Unknown";
        switch (m.type) {
            case MapType::Scalar: type_str = "Scalar"; break;
            case MapType::Axis: type_str = "Axis"; break;
            case MapType::Map2D: type_str = "2D Map"; break;
            case MapType::Map3D: type_str = "3D Map"; break;
            default: break;
        }

        ImVec4 color(0.7f, 0.7f, 0.7f, 1.0f);
        if (m.type == MapType::Map2D) color = ImVec4(0.3f, 0.9f, 0.3f, 1.0f);
        if (m.type == MapType::Map3D) color = ImVec4(0.3f, 0.6f, 1.0f, 1.0f);

        ImGui::PushStyleColor(ImGuiCol_Text, color);
        bool selected = (doc->selected_map == (int)i);
        if (ImGui::Selectable((m.name + " [" + type_str + "] @ 0x" +
            std::to_string(m.address)).c_str(), selected)) {
            doc->selected_map = (int)i;
        }
        ImGui::PopStyleColor();

        if (ImGui::IsItemHovered()) {
            ImGui::SetTooltip("%s\nSize: %zu bytes\nComment: %s",
                m.name.c_str(), m.size, m.comment.c_str());
        }

        if (selected) {
            ImGui::Indent();
            ImGui::Text("Factor: %.4f", m.factor);
            ImGui::Text("Offset: %.4f", m.offset);
            ImGui::Text("Unit: %s", m.unit.c_str());
            if (ImGui::Button("Jump to Map")) {
                doc->current_frame = (int)(m.address / 2);
                doc->red_line = 0;
            }
            if (m.type == MapType::Map3D && ImGui::Button("Open 3D View")) {
                s.show_3d_view = true;
            }
            ImGui::Unindent();
        }
    }

    if (doc->maps.empty()) {
        ImGui::TextColored(ImVec4(0.5f,0.5f,0.5f,1), "No maps detected.");
        if (ImGui::Button("Auto-Detect")) {
            doc->maps = MapDetector::detect_maps(doc->raw_data, doc->low_high);
        }
    }

    ImGui::End();
}

static void ShowHexView(AppState& s) {
    if (!s.show_hex_view) return;
    auto doc = s.active_doc();
    if (!doc) return;

    ImGui::SetNextWindowSize(ImVec2(700, 500), ImGuiCond_FirstUseEver);
    if (!ImGui::Begin("Hex Editor", &s.show_hex_view)) {
        ImGui::End();
        return;
    }

    const int bytes_per_row = 16;
    size_t total_bytes = doc->raw_data.size();
    int total_rows = (int)((total_bytes + bytes_per_row - 1) / bytes_per_row);

    // Address jump
    ImGui::InputText("Address", s.address_buf, sizeof(s.address_buf),
        ImGuiInputTextFlags_CharsHexadecimal);
    ImGui::SameLine();
    if (ImGui::Button("Jump")) {
        try {
            size_t addr = std::stoul(s.address_buf, nullptr, 16);
            doc->hex_scroll_row = (int)(addr / bytes_per_row);
        } catch (...) {}
    }
    ImGui::SameLine();
    if (ImGui::Button("Sync to Decimal")) {
        // Sync decimal view to this address
        int display_idx = (int)(std::stoul(s.address_buf, nullptr, 16) / 2) + doc->shift_count;
        doc->selection_start = display_idx;
        doc->selection_end = display_idx;
    }

    ImGui::Separator();

    // Hex display
    ImGui::BeginChild("HexScroll", ImVec2(0, 0), true);
    if (doc->hex_scroll_row >= 0) {
        float row_h = ImGui::GetTextLineHeightWithSpacing();
        ImGui::SetScrollY(doc->hex_scroll_row * row_h);
        doc->hex_scroll_row = -1;
    }

    ImGuiListClipper clipper;
    clipper.Begin(total_rows);
    while (clipper.Step()) {
        for (int row = clipper.DisplayStart; row < clipper.DisplayEnd; row++) {
            size_t row_addr = (size_t)row * bytes_per_row;
            ImGui::Text("%08zX |", row_addr);
            ImGui::SameLine();

            // Hex bytes
            for (int col = 0; col < bytes_per_row; col++) {
                size_t addr = row_addr + col;
                if (addr >= total_bytes) {
                    ImGui::Text("   ");
                } else {
                    bool is_modified = (addr / 2 < doc->modified_data.size() &&
                        doc->original_data[addr/2] != doc->modified_data[addr/2]);
                    if (is_modified) ImGui::PushStyleColor(ImGuiCol_Text, ImVec4(1,0.5f,0.5f,1));
                    ImGui::Text("%02X ", doc->raw_data[addr]);
                    if (is_modified) ImGui::PopStyleColor();
                }
                if (col < bytes_per_row - 1) ImGui::SameLine();
            }

            ImGui::SameLine();
            ImGui::Text("| ");
            ImGui::SameLine();

            // ASCII
            for (int col = 0; col < bytes_per_row; col++) {
                size_t addr = row_addr + col;
                if (addr >= total_bytes) break;
                char c = doc->raw_data[addr];
                if (c >= 32 && c < 127) ImGui::Text("%c", c);
                else ImGui::Text(".");
                if (col < bytes_per_row - 1) ImGui::SameLine();
            }
        }
    }
    clipper.End();
    ImGui::EndChild();
    ImGui::End();
}

static void ShowStatsPanel(AppState& s) {
    if (!s.show_stats) return;
    auto doc = s.active_doc();
    if (!doc) return;

    ImGui::SetNextWindowSize(ImVec2(300, 400), ImGuiCond_FirstUseEver);
    if (!ImGui::Begin("File Statistics", &s.show_stats)) {
        ImGui::End();
        return;
    }

    size_t total = doc->modified_data.size();
    if (total == 0) {
        ImGui::Text("No data loaded.");
        ImGui::End();
        return;
    }

    // Basic stats
    uint16_t min_v = *std::min_element(doc->modified_data.begin(), doc->modified_data.end());
    uint16_t max_v = *std::max_element(doc->modified_data.begin(), doc->modified_data.end());
    double avg = std::accumulate(doc->modified_data.begin(), doc->modified_data.end(), 0.0) / total;

    ImGui::Text("File: %s", doc->display_name.c_str());
    ImGui::Text("Size: %zu bytes (%zu values)", total * 2, total);
    ImGui::Separator();
    ImGui::Text("Min: %d (0x%04X)", min_v, min_v);
    ImGui::Text("Max: %d (0x%04X)", max_v, max_v);
    ImGui::Text("Average: %.2f", avg);
    ImGui::Text("Range: %d", max_v - min_v);

    // Differences count
    int diffs = 0;
    for (size_t i = 0; i < doc->original_data.size(); i++)
        if (doc->original_data[i] != doc->modified_data[i]) diffs++;
    ImGui::Text("Modified values: %d (%.2f%%)", diffs,
        100.0f * diffs / (float)total);

    // Histogram
    ImGui::Separator();
    ImGui::Text("Value Distribution");
    const int bins = 32;
    std::vector<float> hist(bins, 0.0f);
    for (auto v : doc->modified_data) {
        int bin = (int)((v / 65536.0f) * bins);
        if (bin >= bins) bin = bins - 1;
        hist[bin]++;
    }
    ImGui::PlotHistogram("##hist", hist.data(), bins, 0, nullptr, 0, *std::max_element(hist.begin(), hist.end()),
        ImVec2(0, 100));

    ImGui::End();
}

static void ShowSmoothDialog(AppState& s) {
    if (!s.show_smooth) return;
    auto doc = s.active_doc();
    if (!doc) return;

    ImVec2 center = ImGui::GetMainViewport()->GetCenter();
    ImGui::SetNextWindowPos(center, ImGuiCond_Appearing, ImVec2(0.5f, 0.5f));
    if (!ImGui::Begin("Smoothing / Interpolation", &s.show_smooth,
        ImGuiWindowFlags_AlwaysAutoResize | ImGuiWindowFlags_NoCollapse)) {
        ImGui::End();
        return;
    }

    const char* types[] = {"Linear", "Average", "Gaussian", "Spline (Catmull-Rom)"};
    ImGui::Combo("Type", &s.smooth_type, types, IM_ARRAYSIZE(types));

    if (s.smooth_type == 1) {
        ImGui::SliderInt("Window", &s.smooth_window, 1, 20);
    }
    if (s.smooth_type == 2) {
        ImGui::SliderFloat("Sigma", &s.smooth_sigma, 0.1f, 10.0f);
    }

    int sel_start = std::min(doc->selection_start, doc->selection_end);
    int sel_end = std::max(doc->selection_start, doc->selection_end);
    if (sel_start < 0) sel_start = 0;
    if (sel_end < 0 || sel_end >= (int)doc->modified_data.size()) sel_end = (int)doc->modified_data.size() - 1;

    ImGui::Text("Selection: %d - %d (%d values)", sel_start, sel_end, sel_end - sel_start + 1);

    if (ImGui::Button("Apply", ImVec2(120, 0))) {
        switch (s.smooth_type) {
            case 0: doc->apply_linear_smooth(sel_start, sel_end); break;
            case 1: doc->apply_average_smooth(sel_start, sel_end, s.smooth_window); break;
            case 2: doc->apply_gaussian_smooth(sel_start, sel_end, s.smooth_sigma); break;
            case 3: doc->apply_spline_smooth(sel_start, sel_end); break;
        }
    }
    ImGui::SameLine();
    if (ImGui::Button("Cancel", ImVec2(120, 0))) s.show_smooth = false;

    ImGui::End();
}

static void ShowEngConvDialog(AppState& s) {
    if (!s.show_eng_conv) return;
    auto doc = s.active_doc();
    if (!doc) return;

    ImVec2 center = ImGui::GetMainViewport()->GetCenter();
    ImGui::SetNextWindowPos(center, ImGuiCond_Appearing, ImVec2(0.5f, 0.5f));
    if (!ImGui::Begin("Engineering Conversion", &s.show_eng_conv,
        ImGuiWindowFlags_AlwaysAutoResize | ImGuiWindowFlags_NoCollapse)) {
        ImGui::End();
        return;
    }

    ImGui::InputFloat("Factor", &doc->eng_factor, 0.001f, 0.1f, "%.6f");
    ImGui::InputFloat("Offset", &doc->eng_offset, 0.1f, 1.0f, "%.6f");
    ImGui::InputText("Unit", s.eng_unit, sizeof(s.eng_unit));

    ImGui::Separator();
    if (doc->selection_start >= 0) {
        uint16_t raw = doc->get_display_value(doc->selection_start);
        float eng = doc->to_engineering(raw);
        ImGui::Text("Example: raw=%d -> %.3f %s", raw, eng, s.eng_unit);
    }

    if (ImGui::Button("Apply to Selection", ImVec2(160, 0))) {
        int start = std::min(doc->selection_start, doc->selection_end);
        int end = std::max(doc->selection_start, doc->selection_end);
        if (start >= 0 && end < (int)doc->modified_data.size()) {
            doc->push_undo();
            for (int i = start; i <= end; i++) {
                float eng = doc->to_engineering(doc->modified_data[i]);
                doc->modified_data[i] = doc->from_engineering(eng); // re-apply with new factor
            }
        }
    }
    ImGui::SameLine();
    if (ImGui::Button("Cancel", ImVec2(120, 0))) s.show_eng_conv = false;

    ImGui::End();
}

static void ShowBookmarks(AppState& s) {
    if (!s.show_bookmarks) return;
    auto doc = s.active_doc();
    if (!doc) return;

    ImGui::SetNextWindowSize(ImVec2(350, 300), ImGuiCond_FirstUseEver);
    if (!ImGui::Begin("Bookmarks", &s.show_bookmarks)) {
        ImGui::End();
        return;
    }

    static char name_buf[64] = "";
    static char comment_buf[256] = "";
    static size_t bm_addr = 0;

    ImGui::InputText("Name", name_buf, sizeof(name_buf));
    ImGui::InputText("Comment", comment_buf, sizeof(comment_buf));
    if (doc->selection_start >= 0) bm_addr = (size_t)(doc->selection_start - doc->shift_count) * 2;
    ImGui::Text("Address: 0x%zX", bm_addr);

    if (ImGui::Button("Add Bookmark")) {
        Document::Bookmark bm;
        bm.address = bm_addr;
        bm.name = name_buf;
        bm.comment = comment_buf;
        doc->bookmarks.push_back(bm);
    }

    ImGui::Separator();
    ImGui::Text("Bookmarks: %zu", doc->bookmarks.size());

    for (size_t i = 0; i < doc->bookmarks.size(); i++) {
        auto& bm = doc->bookmarks[i];
        if (ImGui::Selectable((bm.name + " @ 0x" + std::to_string(bm.address)).c_str())) {
            doc->current_frame = (int)(bm.address / 2);
            doc->red_line = 0;
        }
        if (ImGui::IsItemHovered()) ImGui::SetTooltip("%s", bm.comment.c_str());
        ImGui::SameLine();
        if (ImGui::SmallButton(("X##" + std::to_string(i)).c_str())) {
            doc->bookmarks.erase(doc->bookmarks.begin() + i);
            i--;
        }
    }

    ImGui::End();
}

static void ShowFindDialog(AppState& s) {
    if (!s.show_find) return;
    auto doc = s.active_doc();
    if (!doc) return;

    ImVec2 center = ImGui::GetMainViewport()->GetCenter();
    ImGui::SetNextWindowPos(center, ImGuiCond_Appearing, ImVec2(0.5f, 0.5f));
    if (!ImGui::Begin("Find", &s.show_find,
        ImGuiWindowFlags_AlwaysAutoResize | ImGuiWindowFlags_NoCollapse)) {
        ImGui::End();
        return;
    }

    ImGui::RadioButton("By Value", &s.find_by_value, 1); ImGui::SameLine();
    ImGui::RadioButton("By Hex", &s.find_by_hex, 1); ImGui::SameLine();
    ImGui::RadioButton("By Sequence", &s.find_by_sequence, 1); ImGui::SameLine();
    ImGui::RadioButton("By Address", &s.find_by_address, 1);

    if (s.find_by_value) {
        ImGui::InputText("Value", s.find_buf, sizeof(s.find_buf));
    } else if (s.find_by_hex) {
        ImGui::InputText("Hex (space separated)", s.find_hex_buf, sizeof(s.find_hex_buf));
    }

    if (ImGui::Button("Find", ImVec2(80, 0))) {
        if (s.find_by_value) {
            try {
                int v = std::stoi(s.find_buf);
                if (v >= 0 && v <= 65535) {
                    doc->find_all((uint16_t)v);
                    if (!doc->found_indices.empty()) {
                        doc->found_counter = 0;
                        int abs_idx = doc->found_indices[0];
                        int page_size = 55 * doc->columns;
                        doc->current_frame = (abs_idx / page_size) * page_size;
                        doc->red_line = abs_idx - doc->current_frame;
                    }
                }
            } catch (...) {}
        } else if (s.find_by_hex) {
            std::vector<uint8_t> pattern;
            std::stringstream ss(s.find_hex_buf);
            std::string token;
            while (ss >> token) {
                try { pattern.push_back((uint8_t)std::stoul(token, nullptr, 16)); }
                catch (...) {}
            }
            doc->find_hex(pattern);
        }
    }
    ImGui::SameLine();
    if (ImGui::Button("Previous", ImVec2(80, 0))) {
        if (!doc->found_indices.empty() && doc->found_counter > 0) {
            doc->found_counter--;
            int abs_idx = doc->found_indices[doc->found_counter];
            int page_size = 55 * doc->columns;
            doc->current_frame = (abs_idx / page_size) * page_size;
            doc->red_line = abs_idx - doc->current_frame;
        }
    }
    ImGui::SameLine();
    if (ImGui::Button("Next", ImVec2(80, 0))) {
        if (!doc->found_indices.empty() && doc->found_counter < (int)doc->found_indices.size() - 1) {
            doc->found_counter++;
            int abs_idx = doc->found_indices[doc->found_counter];
            int page_size = 55 * doc->columns;
            doc->current_frame = (abs_idx / page_size) * page_size;
            doc->red_line = abs_idx - doc->current_frame;
        }
    }
    ImGui::Text("Found: %zu", doc->found_indices.size());
    ImGui::End();
}

static void ShowDiffDialog(AppState& s) {
    if (!s.show_diff) return;
    auto doc = s.active_doc();
    if (!doc) return;

    ImVec2 center = ImGui::GetMainViewport()->GetCenter();
    ImGui::SetNextWindowPos(center, ImGuiCond_Appearing, ImVec2(0.5f, 0.5f));
    ImGui::SetNextWindowSize(ImVec2(500, 500), ImGuiCond_Appearing);
    if (!ImGui::Begin("Differences", &s.show_diff, ImGuiWindowFlags_NoCollapse)) {
        ImGui::End();
        return;
    }

    struct DiffItem { int idx; uint16_t ori; uint16_t mod; bool increased; };
    static std::vector<DiffItem> diffs;
    diffs.clear();
    for (int i = 0; i < (int)doc->original_data.size(); i++) {
        if (doc->original_data[i] != doc->modified_data[i]) {
            diffs.push_back({i, doc->original_data[i], doc->modified_data[i],
                             doc->modified_data[i] > doc->original_data[i]});
        }
    }

    ImGui::Text("Differences: %zu", diffs.size());
    ImGui::BeginChild("DiffLists", ImVec2(0, -30));
    if (ImGui::BeginTable("DiffTable", 3, ImGuiTableFlags_RowBg | ImGuiTableFlags_BordersInnerV | ImGuiTableFlags_ScrollY)) {
        ImGui::TableSetupColumn("Address");
        ImGui::TableSetupColumn("New Value");
        ImGui::TableSetupColumn("Original");
        ImGui::TableHeadersRow();

        ImGuiListClipper clipper;
        clipper.Begin((int)diffs.size());
        while (clipper.Step()) {
            for (int i = clipper.DisplayStart; i < clipper.DisplayEnd; i++) {
                ImGui::TableNextRow();
                ImGui::TableSetColumnIndex(0);
                ImGui::Text("0x%06X", diffs[i].idx * 2);

                ImGui::TableSetColumnIndex(1);
                ImVec4 color = diffs[i].increased
                    ? ImVec4(0.93f, 0.49f, 0.50f, 1.0f)
                    : ImVec4(0.40f, 0.63f, 0.90f, 1.0f);
                ImGui::PushStyleColor(ImGuiCol_Text, color);
                if (ImGui::Selectable(std::to_string(diffs[i].mod).c_str(), false,
                                      ImGuiSelectableFlags_AllowDoubleClick)) {
                    if (ImGui::IsMouseDoubleClicked(0)) {
                        int abs_idx = diffs[i].idx;
                        int page_size = 55 * doc->columns;
                        doc->current_frame = (abs_idx / page_size) * page_size;
                        doc->red_line = abs_idx - doc->current_frame;
                        doc->selection_start = abs_idx + doc->shift_count;
                        doc->selection_end = doc->selection_start;
                    }
                }
                ImGui::PopStyleColor();

                ImGui::TableSetColumnIndex(2);
                ImGui::Text("%d", diffs[i].ori);
            }
        }
        clipper.End();
        ImGui::EndTable();
    }
    ImGui::EndChild();

    if (ImGui::Button("Close", ImVec2(120, 0))) s.show_diff = false;
    ImGui::End();
}

static void ShowValueDialog(AppState& s) {
    if (!s.show_value) return;
    auto doc = s.active_doc();
    if (!doc) return;

    ImVec2 center = ImGui::GetMainViewport()->GetCenter();
    ImGui::SetNextWindowPos(center, ImGuiCond_Appearing, ImVec2(0.5f, 0.5f));
    if (!ImGui::Begin("Value Changer", &s.show_value,
        ImGuiWindowFlags_AlwaysAutoResize | ImGuiWindowFlags_NoCollapse)) {
        ImGui::End();
        return;
    }

    if (doc->selection_start < 0 || doc->selection_end < 0) {
        ImGui::Text("Select cells in the text view first.");
    } else {
        static char val_buf[32] = "";
        ImGui::InputText("Value", val_buf, sizeof(val_buf));

        const char* ops[] = {"Set (=)", "Add (+)", "Subtract (-)", "Percent (%)", "Multiply (*)"};
        static int op = 0;
        ImGui::Combo("Operation", &op, ops, IM_ARRAYSIZE(ops));

        if (ImGui::Button("OK", ImVec2(120, 0))) {
            try {
                float input_val = std::stof(val_buf);
                int start = std::min(doc->selection_start, doc->selection_end);
                int end = std::max(doc->selection_start, doc->selection_end);
                doc->push_undo();
                for (int didx = start; didx <= end; didx++) {
                    uint16_t cur = doc->get_display_value(didx);
                    float new_val = 0;
                    switch (op) {
                        case 0: new_val = input_val; break;
                        case 1: new_val = cur + input_val; break;
                        case 2: new_val = cur - input_val; break;
                        case 3: new_val = cur + cur * (input_val / 100.0f); break;
                        case 4: new_val = cur * input_val; break;
                    }
                    int iv = (int)std::round(new_val);
                    if (iv < 0) iv = 0;
                    if (iv > 65535) iv = 65535;
                    doc->set_display_value(didx, (uint16_t)iv);
                }
                s.show_value = false;
            } catch (...) {}
        }
        ImGui::SameLine();
        if (ImGui::Button("Cancel", ImVec2(120, 0))) s.show_value = false;
    }
    ImGui::End();
}

static void ShowSaveDialog(AppState& s) {
    if (!s.show_save) return;

    ImVec2 center = ImGui::GetMainViewport()->GetCenter();
    ImGui::SetNextWindowPos(center, ImGuiCond_Appearing, ImVec2(0.5f, 0.5f));
    if (!ImGui::Begin("Save Binary", &s.show_save,
        ImGuiWindowFlags_AlwaysAutoResize | ImGuiWindowFlags_NoCollapse)) {
        ImGui::End();
        return;
    }

    ImGui::InputText("Manufacturer", s.manufacturer, sizeof(s.manufacturer));
    ImGui::InputText("Model", s.model, sizeof(s.model));
    ImGui::InputText("Modification", s.modification, sizeof(s.modification));

    ImGui::Separator();
    if (ImGui::Button("OK", ImVec2(120, 0))) {
        std::string name = std::string("LinOLS_") + s.manufacturer + "_" +
                          s.model + "_" + s.modification + ".bin";
        s.fb_target = "save";
        strncpy(s.fb_path_buf, (s.last_dir + "/" + name).c_str(),
                sizeof(s.fb_path_buf) - 1);
        s.show_file_browser = true;
        s.show_save = false;
    }
    ImGui::SameLine();
    if (ImGui::Button("Cancel", ImVec2(120, 0))) s.show_save = false;
    ImGui::End();
}

static void ShowEcuProfile(AppState& s) {
    if (!s.show_ecu_profile) return;
    auto doc = s.active_doc();
    if (!doc) return;

    ImGui::SetNextWindowSize(ImVec2(400, 300), ImGuiCond_FirstUseEver);
    if (!ImGui::Begin("ECU Profile", &s.show_ecu_profile)) {
        ImGui::End();
        return;
    }

    auto profile = EcuProfile::detect(doc->raw_data);

    const char* mfr = "Unknown";
    switch (profile.manufacturer) {
        case EcuManufacturer::Bosch: mfr = "Bosch"; break;
        case EcuManufacturer::Siemens: mfr = "Siemens/Continental"; break;
        case EcuManufacturer::Delphi: mfr = "Delphi"; break;
        case EcuManufacturer::Marelli: mfr = "Magneti Marelli"; break;
        case EcuManufacturer::Continental: mfr = "Continental"; break;
        case EcuManufacturer::Denso: mfr = "Denso"; break;
        default: break;
    }

    ImGui::Text("Manufacturer: %s", mfr);
    ImGui::Text("Profile: %s", profile.name.c_str());
    ImGui::Text("Flash Size: %zu bytes", profile.flash_size);
    ImGui::Separator();
    ImGui::Text("Checksum Regions: %zu", profile.checksum_regions.size());
    for (auto& r : profile.checksum_regions) {
        ImGui::Text("  0x%06zX - 0x%06zX", r.first, r.second);
    }

    if (ImGui::Button("Auto-Correct Checksums")) {
        s.plugin_mgr.apply_checksum("Bosch ME7 Checksum", doc->raw_data);
        // Re-sync modified data
        for (size_t i = 0; i < doc->modified_data.size() && i * 2 < doc->raw_data.size(); i++) {
            uint16_t v = doc->low_high
                ? (((uint16_t)doc->raw_data[i*2+1] << 8) | doc->raw_data[i*2])
                : (((uint16_t)doc->raw_data[i*2] << 8) | doc->raw_data[i*2+1]);
            doc->modified_data[i] = v;
        }
    }

    ImGui::End();
}

static void ShowPlugins(AppState& s) {
    if (!s.show_plugins) return;

    ImGui::SetNextWindowSize(ImVec2(400, 300), ImGuiCond_FirstUseEver);
    if (!ImGui::Begin("Plugins", &s.show_plugins)) {
        ImGui::End();
        return;
    }

    ImGui::Text("Loaded Plugins: %zu", s.plugin_mgr.plugins.size());
    ImGui::Separator();

    for (auto& p : s.plugin_mgr.plugins) {
        ImGui::Text("%s v%s [%s]", p.name.c_str(), p.version.c_str(), p.type.c_str());
    }

    ImGui::End();
}

// ------------------------------------------------------------------
//  3D View Window
// ------------------------------------------------------------------
static void Show3DView(AppState& s, Map3DRenderer& renderer) {
    if (!s.show_3d_view) return;
    auto doc = s.active_doc();
    if (!doc || doc->selected_map < 0 || doc->selected_map >= (int)doc->maps.size()) return;

    auto& map = doc->maps[doc->selected_map];
    if (map.type != MapType::Map3D) {
        ImGui::Text("Selected map is not 3D");
        return;
    }

    ImGui::SetNextWindowSize(ImVec2(800, 600), ImGuiCond_FirstUseEver);
    if (!ImGui::Begin("3D Map Viewer", &s.show_3d_view)) {
        ImGui::End();
        return;
    }

    // Camera controls
    ImGui::Text("Camera: Drag=Rotate, Shift+Drag=Pan, Scroll=Zoom");
    if (ImGui::IsWindowHovered()) {
        ImVec2 mouse = ImGui::GetIO().MousePos;
        if (ImGui::IsMouseDown(0) && !ImGui::GetIO().KeyShift) {
            if (s.cam_drag) {
                s.cam_yaw += (mouse.x - s.cam_last_mouse.x) * 0.5f;
                s.cam_pitch += (mouse.y - s.cam_last_mouse.y) * 0.5f;
                s.cam_pitch = std::clamp(s.cam_pitch, -89.0f, 89.0f);
            }
            s.cam_drag = true;
        } else if (ImGui::IsMouseDown(0) && ImGui::GetIO().KeyShift) {
            // Pan
        } else {
            s.cam_drag = false;
        }
        s.cam_last_mouse = mouse;

        float wheel = ImGui::GetIO().MouseWheel;
        if (wheel != 0) {
            s.cam_dist *= (1.0f - wheel * 0.1f);
            s.cam_dist = std::clamp(s.cam_dist, 1.0f, 50.0f);
        }
    }

    // Update mesh if needed
    renderer.update_mesh(map, doc->modified_data);

    // Render to framebuffer
    ImVec2 avail = ImGui::GetContentRegionAvail();
    int fb_w = (int)avail.x, fb_h = (int)avail.y;
    (void)fb_w; (void)fb_h;

    // Simple OpenGL render in the window
    ImGui::Image((ImTextureID)(intptr_t)0, avail); // Placeholder - real rendering needs framebuffer

    // Cell selection info
    if (doc->selected_3d_cell_x >= 0) {
        ImGui::Text("Selected: X=%d, Y=%d", doc->selected_3d_cell_x, doc->selected_3d_cell_y);
    }

    ImGui::End();
}

// ------------------------------------------------------------------
//  Compare View
// ------------------------------------------------------------------
static void ShowCompareView(AppState& s) {
    if (!s.show_compare) return;

    ImGui::SetNextWindowSize(ImVec2(1000, 600), ImGuiCond_FirstUseEver);
    if (!ImGui::Begin("Compare", &s.show_compare)) {
        ImGui::End();
        return;
    }

    static int doc_a = 0, doc_b = 1;
    ImGui::Text("Document A:"); ImGui::SameLine();
    if (ImGui::BeginCombo("##doca", doc_a < (int)s.documents.size() ? s.documents[doc_a]->display_name.c_str() : "None")) {
        for (int i = 0; i < (int)s.documents.size(); i++) {
            if (ImGui::Selectable(s.documents[i]->display_name.c_str(), doc_a == i))
                doc_a = i;
        }
        ImGui::EndCombo();
    }

    ImGui::SameLine();
    ImGui::Text("Document B:"); ImGui::SameLine();
    if (ImGui::BeginCombo("##docb",
    doc_b < (int)s.documents.size()
        ? s.documents[doc_b]->display_name.c_str()
        : "None")) {

    for (int i = 0; i < (int)s.documents.size(); i++) {
        if (ImGui::Selectable(s.documents[i]->display_name.c_str(), doc_b == i))
            doc_b = i;
    }

    ImGui::EndCombo();
}

    ImGui::Checkbox("Sync Scroll", &s.compare.sync_scroll);

    if (doc_a >= 0 && doc_b >= 0 && doc_a < (int)s.documents.size() && doc_b < (int)s.documents.size()) {
        auto& da = s.documents[doc_a];
        auto& db = s.documents[doc_b];

        ImGui::Columns(2, "compare_cols");
        ImGui::Text("%s", da->display_name.c_str());
        ImGui::NextColumn();
        ImGui::Text("%s", db->display_name.c_str());
        ImGui::NextColumn();
        ImGui::Separator();

        size_t max_size = std::max(da->modified_data.size(), db->modified_data.size());
        ImGuiListClipper clipper;
        clipper.Begin((int)max_size);
        while (clipper.Step()) {
            for (int i = clipper.DisplayStart; i < clipper.DisplayEnd; i++) {
                uint16_t va = (i < (int)da->modified_data.size()) ? da->modified_data[i] : 0;
                uint16_t vb = (i < (int)db->modified_data.size()) ? db->modified_data[i] : 0;

                bool diff = va != vb;
                if (diff) ImGui::PushStyleColor(ImGuiCol_Text, ImVec4(1, 0.3f, 0.3f, 1));

                ImGui::Text("%05d", va);
                ImGui::NextColumn();
                ImGui::Text("%05d", vb);
                ImGui::NextColumn();

                if (diff) ImGui::PopStyleColor();
            }
        }
        clipper.End();
        ImGui::Columns(1);
    }

    ImGui::End();
}

// ------------------------------------------------------------------
//  Main Text View
// ------------------------------------------------------------------
static void ShowTextView(AppState& s) {
    auto doc = s.active_doc();
    if (!doc) {
        ImGui::Text("No document open. Use File -> Open or File -> New.");
        return;
    }

    // Toolbar
    ImGui::BeginChild("TextToolbar", ImVec2(0, 50), false);

    ImGui::PushItemWidth(60);
    ImGui::InputInt("Col", &doc->columns);
    doc->columns = std::clamp(doc->columns, 1, 60);
    ImGui::SameLine();

    ImGui::InputInt("Shift", &doc->shift_count);
    doc->shift_count = std::clamp(doc->shift_count, 0, 60);
    ImGui::SameLine();

    if (ImGui::Button("Apply")) {}
    ImGui::SameLine();

    if (ImGui::Button(doc->low_high ? "16-bit Lo-Hi" : "16-bit Hi-Lo")) {
        doc->low_high = !doc->low_high;
        if (!doc->file_path.empty()) doc->load_binary(doc->file_path);
    }
    ImGui::SameLine();

    int sel_count = 0;
    if (doc->selection_start >= 0 && doc->selection_end >= doc->selection_start)
        sel_count = doc->selection_end - doc->selection_start + 1;
    ImGui::Text("Selected: %d", sel_count);
    ImGui::SameLine();

    if (ImGui::Button("Copy")) {
        if (doc->selection_start >= 0 && doc->selection_end >= doc->selection_start) {
            std::string clip;
            int start = std::min(doc->selection_start, doc->selection_end);
            int end = std::max(doc->selection_start, doc->selection_end);
            int start_row = start / doc->columns;
            int end_row = end / doc->columns;
            for (int r = start_row; r <= end_row; r++) {
                int c0 = (r == start_row) ? (start % doc->columns) : 0;
                int c1 = (r == end_row) ? (end % doc->columns) : (doc->columns - 1);
                for (int c = c0; c <= c1; c++) {
                    int didx = r * doc->columns + c;
                    clip += std::to_string(doc->get_display_value(didx));
                    if (c < c1) clip += "\t";
                }
                if (r < end_row) clip += "\n";
            }
            ImGui::SetClipboardText(clip.c_str());
        }
    }
    ImGui::SameLine();

    if (ImGui::Button("Paste")) {
        const char* clip = ImGui::GetClipboardText();
        if (clip && doc->selection_start >= 0) {
            doc->push_undo();
            std::stringstream ss(clip);
            std::vector<uint16_t> vals;
            std::string token;
            while (ss >> token) {
                try {
                    int v = std::stoi(token);
                    v = std::clamp(v, 0, 65535);
                    vals.push_back((uint16_t)v);
                } catch (...) {}
            }
            int idx = doc->selection_start;
            for (uint16_t v : vals) {
                if (idx >= doc->display_count()) break;
                doc->set_display_value(idx, v);
                idx++;
            }
            doc->selection_end = idx - 1;
        }
    }
    ImGui::SameLine();

    if (ImGui::Button("Undo")) doc->undo();
    ImGui::SameLine();
    if (ImGui::Button("Redo")) doc->redo();
    ImGui::SameLine();

    if (ImGui::Button("Text to 2D")) {
        if (doc->selection_start >= 0) {
            int page_size = 55 * doc->columns;
            int abs_idx = doc->selection_start - doc->shift_count;
            if (abs_idx < 0) abs_idx = 0;
            doc->current_frame = (abs_idx / page_size) * page_size;
            doc->red_line = abs_idx - doc->current_frame;
            if (doc->selection_end > doc->selection_start) {
                int abs_end = doc->selection_end - doc->shift_count;
                doc->display_sel = true;
                doc->sel_start = abs_idx - doc->current_frame;
                doc->sel_end = abs_end - doc->current_frame;
            } else {
                doc->display_sel = false;
            }
        }
    }

    ImGui::PopItemWidth();
    ImGui::EndChild();

    // Grid
    ImGui::BeginChild("TextGrid", ImVec2(0, 0), true, ImGuiWindowFlags_HorizontalScrollbar);

    int total_rows = doc->total_rows();
    if (total_rows == 0) {
        ImGui::Text("No data loaded.");
        ImGui::EndChild();
        return;
    }

    ImGuiStyle& style = ImGui::GetStyle();
    float cell_width = ImGui::CalcTextSize("65535").x + style.FramePadding.x * 2 + 4;

    ImGuiTableFlags flags = ImGuiTableFlags_ScrollY | ImGuiTableFlags_RowBg | ImGuiTableFlags_BordersInnerV;
    if (ImGui::BeginTable("Grid", doc->columns + 1, flags)) {
        ImGui::TableSetupColumn("Idx", ImGuiTableColumnFlags_WidthFixed, 70);
        for (int c = 0; c < doc->columns; c++)
            ImGui::TableSetupColumn("", ImGuiTableColumnFlags_WidthFixed, cell_width);
        ImGui::TableSetupScrollFreeze(1, 0);
        ImGui::TableHeadersRow();

        if (doc->hex_scroll_row >= 0) {
            float row_h = ImGui::GetTextLineHeightWithSpacing();
            ImGui::SetScrollY(doc->hex_scroll_row * row_h);
            doc->hex_scroll_row = -1;
        }

        ImGuiListClipper clipper;
        clipper.Begin(total_rows);
        while (clipper.Step()) {
            for (int row = clipper.DisplayStart; row < clipper.DisplayEnd; row++) {
                ImGui::TableNextRow();
                ImGui::TableSetColumnIndex(0);
                ImGui::Text("%06X", (row * doc->columns - doc->shift_count) * 2);

                for (int col = 0; col < doc->columns; col++) {
                    int didx = row * doc->columns + col;
                    if (didx >= doc->display_count()) break;
                    ImGui::TableSetColumnIndex(col + 1);

                    uint16_t val = doc->get_display_value(didx);
                    ImVec4 color(1, 1, 1, 1);
                    if (doc->is_diff(didx)) {
                        color = (val > doc->get_original_value(didx))
                            ? ImVec4(0.93f, 0.49f, 0.50f, 1.0f)
                            : ImVec4(0.40f, 0.63f, 0.90f, 1.0f);
                    }
                    if (doc->is_found(didx)) color = ImVec4(1.0f, 0.84f, 0.0f, 1.0f);

                    bool selected = (doc->selection_start >= 0 && doc->selection_end >= 0 &&
                                     didx >= std::min(doc->selection_start, doc->selection_end) &&
                                     didx <= std::max(doc->selection_start, doc->selection_end));

                    char label[32];
                    if (doc->show_hex)
                        snprintf(label, sizeof(label), "%04X", val);
                    else
                        snprintf(label, sizeof(label), "%05d", val);

                    ImGui::PushStyleColor(ImGuiCol_Text, color);
                    if (selected) {
                        ImGui::PushStyleColor(ImGuiCol_Header, IM_COL32(144, 121, 0, 255));
                        ImGui::PushStyleColor(ImGuiCol_HeaderHovered, IM_COL32(144, 121, 0, 255));
                        ImGui::PushStyleColor(ImGuiCol_HeaderActive, IM_COL32(144, 121, 0, 255));
                    }

                    ImGui::PushID(didx);
                    if (ImGui::Selectable(label, selected, ImGuiSelectableFlags_AllowDoubleClick, ImVec2(cell_width, 0))) {
                        if (ImGui::IsMouseDoubleClicked(0)) {
                            doc->edit_display_idx = didx;
                            snprintf(doc->edit_buf, sizeof(doc->edit_buf), "%d", val);
                            doc->show_edit_popup = true;
                        } else {
                            if (!ImGui::GetIO().KeyShift) {
                                doc->selection_start = didx;
                                doc->selection_end = didx;
                                doc->selecting = true;
                            } else {
                                doc->selection_end = didx;
                            }
                        }
                    }
                    if (ImGui::IsItemHovered() && doc->selecting && ImGui::IsMouseDown(0)) {
                        doc->selection_end = didx;
                    }
                    ImGui::PopID();

                    if (selected) ImGui::PopStyleColor(3);
                    ImGui::PopStyleColor();
                }
            }
        }
        clipper.End();
        ImGui::EndTable();
    }

    if (!ImGui::IsMouseDown(0)) doc->selecting = false;
    ImGui::EndChild();
}

// ------------------------------------------------------------------
//  2D View
// ------------------------------------------------------------------
static void Show2DView(AppState& s) {
    auto doc = s.active_doc();
    if (!doc) {
        ImGui::Text("No document open.");
        return;
    }

    int page_size = 55 * doc->columns;
    if (page_size < 1) page_size = 1;

    ImGui::BeginChild("PlotArea", ImVec2(0, -50));
    if (ImPlot::BeginPlot("2D View", ImVec2(-1, -1))) {
        ImPlot::SetupAxes(nullptr, nullptr, ImPlotAxisFlags_NoTickLabels, ImPlotAxisFlags_NoTickLabels);
        int data_size = (int)doc->modified_data.size();
        int start = doc->current_frame;
        int end = std::min(start + page_size, data_size);
        int count = end - start;
        if (count < 1) count = 1;

        ImPlot::SetupAxisLimits(ImAxis_X1, 0, count, ImGuiCond_Always);
        ImPlot::SetupAxisLimits(ImAxis_Y1, 0, 65535, ImGuiCond_Always);

        if (count > 0 && start < data_size) {
            static std::vector<double> xs, ys;
            xs.resize(count);
            ys.resize(count);
            for (int i = 0; i < count; i++) {
                xs[i] = i;
                ys[i] = doc->modified_data[start + i];
            }
            ImPlot::PlotLine("Data", xs.data(), ys.data(), count);
        }

        // Red line
        if (doc->red_line >= 0 && doc->red_line < count) {
            double line = doc->red_line;
            ImPlot::PlotInfLines("Cursor", &line, 1);
        }

        // Selection span
        if (doc->display_sel && doc->sel_start >= 0 && doc->sel_end >= doc->sel_start) {
            int ss = doc->sel_start;
            int se = doc->sel_end;
            if (ss < count && se >= 0) {
                ss = std::max(ss, 0);
                se = std::min(se, count - 1);
                ImPlotRect limits = ImPlot::GetPlotLimits();
                ImVec2 p1 = ImPlot::PlotToPixels((double)ss, limits.Y.Min);
                ImVec2 p2 = ImPlot::PlotToPixels((double)se, limits.Y.Max);
                ImPlot::PushPlotClipRect();
                ImPlot::GetPlotDrawList()->AddRectFilled(p1, p2, IM_COL32(128, 128, 128, 60));
                ImPlot::PopPlotClipRect();
            }
        }

        // Click
        if (ImPlot::IsPlotHovered() && ImGui::IsMouseClicked(0)) {
            ImPlotPoint pt = ImPlot::GetPlotMousePos();
            int x = (int)std::round(pt.x);
            if (x >= 0 && x < count) {
                doc->red_line = x;
                int abs_idx = doc->current_frame + x;
                doc->selection_start = abs_idx + doc->shift_count;
                doc->selection_end = doc->selection_start;
            }
        }

        ImPlot::EndPlot();
    }
    ImGui::EndChild();

    // Controls
    ImGui::BeginChild("2DControls", ImVec2(0, 45));

    if (ImGui::Button("<")) {
        doc->current_frame -= page_size;
        if (doc->current_frame < 0) doc->current_frame = 0;
    }
    ImGui::SameLine();
    if (ImGui::Button("<<")) {
        doc->current_frame -= 200;
        if (doc->current_frame < 0) doc->current_frame = 0;
    }
    ImGui::SameLine();

    if (ImGui::Button("Update")) {}
    ImGui::SameLine();

    uint16_t cur_val = 0;
    if (doc->red_line >= 0 && doc->current_frame + doc->red_line < (int)doc->modified_data.size())
        cur_val = doc->modified_data[doc->current_frame + doc->red_line];
    ImGui::Text("Value: %05d", cur_val);
    ImGui::SameLine();

    if (ImGui::Button(">>")) {
        doc->current_frame += 200;
        if (doc->current_frame >= (int)doc->modified_data.size())
            doc->current_frame = (int)doc->modified_data.size() - 1;
        if (doc->current_frame < 0) doc->current_frame = 0;
    }
    ImGui::SameLine();
    if (ImGui::Button(">")) {
        doc->current_frame += page_size;
        if (doc->current_frame >= (int)doc->modified_data.size())
            doc->current_frame = (int)doc->modified_data.size() - 1;
        if (doc->current_frame < 0) doc->current_frame = 0;
    }
    ImGui::SameLine();

    ImGui::PushItemWidth(50);
    int pct = doc->percentage_num;
    if (ImGui::InputInt("%", &pct)) {
        pct = std::clamp(pct, 0, 100);
        doc->percentage_num = pct;
        int max_frame = std::max(0, (int)doc->modified_data.size() - page_size);
        doc->current_frame = (int)(max_frame * (pct / 100.0));
    }
    ImGui::PopItemWidth();
    ImGui::SameLine();
    if (ImGui::Button("-")) {
        if (doc->percentage_num > 0) {
            doc->percentage_num--;
            int max_frame = std::max(0, (int)doc->modified_data.size() - page_size);
            doc->current_frame = (int)(max_frame * (doc->percentage_num / 100.0));
        }
    }
    ImGui::SameLine();
    if (ImGui::Button("+")) {
        if (doc->percentage_num < 100) {
            doc->percentage_num++;
            int max_frame = std::max(0, (int)doc->modified_data.size() - page_size);
            doc->current_frame = (int)(max_frame * (doc->percentage_num / 100.0));
        }
    }

    ImGui::EndChild();
}

// ------------------------------------------------------------------
//  Main Application
// ------------------------------------------------------------------
int main(int, char**) {
    glfwSetErrorCallback(glfw_error_callback);
    if (!glfwInit()) return 1;

    AppState s;
    s.load_config();

    GLFWwindow* window = glfwCreateWindow(s.win_w, s.win_h, "LinOLS v2.0", nullptr, nullptr);
    if (!window) { glfwTerminate(); return 1; }
    glfwMakeContextCurrent(window);
    glfwSwapInterval(1);

    // Enable docking
    IMGUI_CHECKVERSION();
    ImGui::CreateContext();
    ImPlot::CreateContext();
    ImGuiIO& io = ImGui::GetIO(); (void)io;
    io.ConfigFlags |= ImGuiConfigFlags_NavEnableKeyboard;
    // io.ConfigFlags |= ImGuiConfigFlags_DockingEnable; // requires docking branch

    ImGui::StyleColorsDark();
    ImGuiStyle& style = ImGui::GetStyle();
    style.Colors[ImGuiCol_WindowBg] = ImVec4(0.15f, 0.15f, 0.15f, 1.0f);
    style.Colors[ImGuiCol_FrameBg] = ImVec4(0.25f, 0.25f, 0.25f, 1.0f);
    style.Colors[ImGuiCol_TitleBgActive] = ImVec4(0.2f, 0.4f, 0.6f, 1.0f);

    ImGui_ImplGlfw_InitForOpenGL(window, true);
    ImGui_ImplOpenGL3_Init("#version 130");

    Map3DRenderer renderer3d;
    renderer3d.init();

    while (!glfwWindowShouldClose(window)) {
        glfwPollEvents();

        ImGui_ImplOpenGL3_NewFrame();
        ImGui_ImplGlfw_NewFrame();
        ImGui::NewFrame();

        // Docking space (requires docking branch)
        // ImGui::DockSpaceOverViewport(ImGui::GetMainViewport());

        // Main menu bar
        if (ImGui::BeginMainMenuBar()) {
            if (ImGui::BeginMenu("File")) {
                if (ImGui::MenuItem("New", "Ctrl+N")) s.new_file();
                if (ImGui::MenuItem("Open", "Ctrl+O")) {
                    s.fb_target = "open";
                    s.show_file_browser = true;
                }
                if (ImGui::MenuItem("Save", "Ctrl+S")) {
                    s.show_save = true;
                }
                if (ImGui::MenuItem("Save Project")) {
                    s.fb_target = "save_project";
                    s.show_file_browser = true;
                }
                if (ImGui::MenuItem("Load Project")) {
                    s.fb_target = "load_project";
                    s.show_file_browser = true;
                }
                ImGui::Separator();
                if (ImGui::MenuItem("Close Tab", "Ctrl+W")) {
                    s.close_document(s.active_doc_idx);
                }
                if (ImGui::MenuItem("Exit", "Alt+F4")) {
                    glfwSetWindowShouldClose(window, 1);
                }
                ImGui::EndMenu();
            }

            if (ImGui::BeginMenu("Edit")) {
                if (ImGui::MenuItem("Undo", "Ctrl+Z")) {
                    auto doc = s.active_doc();
                    if (doc) doc->undo();
                }
                if (ImGui::MenuItem("Redo", "Ctrl+Y")) {
                    auto doc = s.active_doc();
                    if (doc) doc->redo();
                }
                ImGui::Separator();
                if (ImGui::MenuItem("Find", "Ctrl+F")) s.show_find = true;
                if (ImGui::MenuItem("Find Hex", "Ctrl+H")) s.show_find_hex = true;
                if (ImGui::MenuItem("Value Changer", "%")) s.show_value = true;
                ImGui::Separator();
                if (ImGui::MenuItem("Smooth/Interpolate")) s.show_smooth = true;
                if (ImGui::MenuItem("Engineering Conversion")) s.show_eng_conv = true;
                ImGui::EndMenu();
            }

            if (ImGui::BeginMenu("View")) {
                if (ImGui::MenuItem("Map Browser")) s.show_map_browser = true;
                if (ImGui::MenuItem("Hex Editor")) s.show_hex_view = true;
                if (ImGui::MenuItem("3D Viewer")) s.show_3d_view = true;
                if (ImGui::MenuItem("Statistics")) s.show_stats = true;
                if (ImGui::MenuItem("Bookmarks")) s.show_bookmarks = true;
                if (ImGui::MenuItem("Compare Mode")) s.show_compare = true;
                ImGui::Separator();
                if (ImGui::MenuItem("ECU Profile")) s.show_ecu_profile = true;
                if (ImGui::MenuItem("Plugins")) s.show_plugins = true;
                ImGui::EndMenu();
            }

            if (ImGui::BeginMenu("Options")) {
                if (ImGui::MenuItem("Difference")) s.show_diff = true;
                if (ImGui::MenuItem("Import")) {
                    s.fb_target = "import";
                    s.show_file_browser = true;
                }
                ImGui::EndMenu();
            }

            // Tab bar in menu bar
            ImGui::SameLine(ImGui::GetWindowWidth() - 400);
            for (int i = 0; i < (int)s.documents.size(); i++) {
                bool active = (i == s.active_doc_idx);
                ImGui::PushStyleColor(ImGuiCol_Button, active ? ImVec4(0.3f, 0.5f, 0.7f, 1) : ImVec4(0.2f, 0.2f, 0.2f, 1));
                if (ImGui::Button((s.documents[i]->display_name + "##tab" + std::to_string(i)).c_str())) {
                    s.active_doc_idx = i;
                }
                ImGui::PopStyleColor();
                ImGui::SameLine();
            }

            ImGui::EndMainMenuBar();
        }

        // Tab content
        auto doc = s.active_doc();
        if (doc) {
			ImGui::Begin("Text View");
			ShowTextView(s);
			ImGui::End();

			ImGui::Begin("2D Graph");
			Show2DView(s);
			ImGui::End();
        } else {
            ImGui::Begin("Welcome");
            ImGui::Text("LinOLS v2.0 — Professional ECU Map Editor");
            ImGui::Separator();
            ImGui::Text("No document open.");
            ImGui::BulletText("File -> Open to load a BIN file");
            ImGui::BulletText("File -> New to create empty document");
            ImGui::BulletText("View -> Map Browser to see detected maps");
            ImGui::End();
        }

        // All dialogs and panels
        ShowFileBrowser(s);
        ShowMapBrowser(s);
        ShowHexView(s);
        ShowStatsPanel(s);
        ShowSmoothDialog(s);
        ShowEngConvDialog(s);
        ShowBookmarks(s);
        ShowFindDialog(s);
        ShowDiffDialog(s);
        ShowValueDialog(s);
        ShowSaveDialog(s);
        ShowEcuProfile(s);
        ShowPlugins(s);
        Show3DView(s, renderer3d);
        ShowCompareView(s);

        // Handle file browser completion
        if (!s.show_file_browser && s.fb_path_buf[0] != '\0') {
            std::string path(s.fb_path_buf);
            if (!path.empty()) {
                if (s.fb_target == "open") s.open_file(path);
                else if (s.fb_target == "import") {
                    auto doc = s.active_doc();
                    if (doc) doc->import_binary(path);
                }
                else if (s.fb_target == "save") {
                    auto doc = s.active_doc();
                    if (doc) doc->save_binary(path);
                }
                else if (s.fb_target == "save_project") s.save_project(path);
                else if (s.fb_target == "load_project") s.load_project(path);
            }
            s.fb_path_buf[0] = '\0';
            s.fb_target = "";
        }

        // Keyboard shortcuts
        if (io.KeyCtrl && ImGui::IsKeyPressed(ImGuiKey_N)) s.new_file();
        if (io.KeyCtrl && ImGui::IsKeyPressed(ImGuiKey_O)) {
            s.fb_target = "open";
            s.show_file_browser = true;
        }
        if (io.KeyCtrl && ImGui::IsKeyPressed(ImGuiKey_S)) s.show_save = true;
        if (io.KeyCtrl && ImGui::IsKeyPressed(ImGuiKey_Z)) {
            auto doc = s.active_doc();
            if (doc) doc->undo();
        }
        if (io.KeyCtrl && ImGui::IsKeyPressed(ImGuiKey_Y)) {
            auto doc = s.active_doc();
            if (doc) doc->redo();
        }
        if (io.KeyCtrl && ImGui::IsKeyPressed(ImGuiKey_W)) {
            s.close_document(s.active_doc_idx);
        }
        if (io.KeyCtrl && ImGui::IsKeyPressed(ImGuiKey_F)) s.show_find = true;
        if (ImGui::IsKeyPressed(ImGuiKey_E) && !io.WantTextInput) {
            auto doc = s.active_doc();
            if (doc && doc->selection_start >= 0) {
                doc->edit_display_idx = doc->selection_start;
                snprintf(doc->edit_buf, sizeof(doc->edit_buf), "%d",
                    doc->get_display_value(doc->selection_start));
                doc->show_edit_popup = true;
            }
        }

        // Edit popup
        if (doc && doc->show_edit_popup) {
            ImVec2 center = ImGui::GetMainViewport()->GetCenter();
            ImGui::SetNextWindowPos(center, ImGuiCond_Appearing, ImVec2(0.5f, 0.5f));
            if (ImGui::Begin("Edit Cell", &doc->show_edit_popup,
                ImGuiWindowFlags_AlwaysAutoResize | ImGuiWindowFlags_NoCollapse)) {
                ImGui::InputText("Value", doc->edit_buf, sizeof(doc->edit_buf));
                if (ImGui::Button("OK", ImVec2(120, 0))) {
                    try {
                        int v = std::stoi(doc->edit_buf);
                        v = std::clamp(v, 0, 65535);
                        doc->push_undo();
                        doc->set_display_value(doc->edit_display_idx, (uint16_t)v);
                    } catch (...) {}
                    doc->show_edit_popup = false;
                }
                ImGui::SameLine();
                if (ImGui::Button("Cancel", ImVec2(120, 0))) doc->show_edit_popup = false;
                ImGui::End();
            }
        }

        // Render
        ImGui::Render();
        int display_w, display_h;
        glfwGetFramebufferSize(window, &display_w, &display_h);
        glViewport(0, 0, display_w, display_h);
        glClearColor(0.1f, 0.1f, 0.1f, 1.0f);
        glClear(GL_COLOR_BUFFER_BIT);
        ImGui_ImplOpenGL3_RenderDrawData(ImGui::GetDrawData());

        glfwSwapBuffers(window);
    }

    // Cleanup
    renderer3d.cleanup();

    int w, h;
    glfwGetWindowSize(window, &w, &h);
    s.win_w = w; s.win_h = h;
    s.save_config();

    ImPlot::DestroyContext();
    ImGui_ImplOpenGL3_Shutdown();
    ImGui_ImplGlfw_Shutdown();
    ImGui::DestroyContext();
    glfwDestroyWindow(window);
    glfwTerminate();

    return 0;
}
