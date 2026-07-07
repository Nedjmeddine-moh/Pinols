# Compiler
CXX := g++

# Build mode (release by default)
BUILD ?= release

COMMON_FLAGS := -std=c++20 -Wall -MMD -MP
RELEASE_FLAGS := -O2
DEBUG_FLAGS := -O0 -g

ifeq ($(BUILD),debug)
    CXXFLAGS := $(COMMON_FLAGS) $(DEBUG_FLAGS)
else
    CXXFLAGS := $(COMMON_FLAGS) $(RELEASE_FLAGS)
endif

INCLUDES := \
    -Ideps/imgui \
    -Ideps/imgui/backends \
    -Ideps/implot

LIBS := -lglfw -lGL -ldl -lpthread

SRCS := \
    deps/imgui/imgui.cpp \
    deps/imgui/imgui_draw.cpp \
    deps/imgui/imgui_widgets.cpp \
    deps/imgui/imgui_tables.cpp \
    deps/imgui/imgui_demo.cpp \
    deps/imgui/backends/imgui_impl_glfw.cpp \
    deps/imgui/backends/imgui_impl_opengl3.cpp \
    deps/implot/implot.cpp \
    deps/implot/implot_items.cpp \
    pinols.cpp

OBJDIR := build/obj
TARGET := build/pinols

OBJS := $(SRCS:%.cpp=$(OBJDIR)/%.o)
DEPS := $(OBJS:.o=.d)

.PHONY: all clean run debug release

all: $(TARGET)

release:
	$(MAKE) BUILD=release

debug:
	$(MAKE) BUILD=debug

$(TARGET): $(OBJS)
	@mkdir -p $(dir $@)
	$(CXX) $(OBJS) -o $@ $(LIBS)
	@echo "Built: $@"

$(OBJDIR)/%.o: %.cpp
	@mkdir -p $(dir $@)
	$(CXX) $(CXXFLAGS) $(INCLUDES) -c $< -o $@

run: all
	./$(TARGET)

clean:
	rm -rf build

-include $(DEPS)
