# IntelPowerMonitor 0.2.0 - no external build dependencies (Xcode CLT only)
CXX      ?= clang++
AR       ?= ar
SDK      := $(shell xcrun --show-sdk-path 2>/dev/null)
ROOT     := $(CURDIR)
MINVER   := -mmacosx-version-min=12.0
CXXFLAGS := -std=c++17 -O2 -Wall -Wextra -Wno-unused-parameter $(MINVER) \
            -I$(ROOT)/include -I$(ROOT)/src -isysroot $(SDK)
LDFLAGS  := $(MINVER) -framework IOKit -framework CoreFoundation
BUILD    := $(ROOT)/build
OBJDIR   := $(BUILD)/obj
LIBDIR   := $(BUILD)/lib
BINDIR   := $(BUILD)/bin

CORE_SRC := src/backend.cpp src/backend_kext.cpp src/backend_demo.cpp \
            src/backend_pcm.cpp src/cpu_db.cpp src/sampler.cpp \
            src/ipm_api.cpp src/selftest.cpp
CORE_OBJ := $(patsubst %.cpp,$(OBJDIR)/%.o,$(CORE_SRC))
CORE_LIB := $(LIBDIR)/libipmcore.a
CLI_BIN  := $(BINDIR)/ipm-cli

.PHONY: all core cli app kext icon test clean help

all: cli app kext

core: $(CORE_LIB)

$(OBJDIR)/%.o: %.cpp
	@mkdir -p $(dir $@)
	$(CXX) $(CXXFLAGS) -c $< -o $@

$(CORE_LIB): $(CORE_OBJ)
	@mkdir -p $(LIBDIR)
	$(AR) rcs $@ $(CORE_OBJ)
	@echo "  built $@"

$(CLI_BIN): src/cli_main.cpp $(CORE_LIB)
	@mkdir -p $(BINDIR)
	$(CXX) $(CXXFLAGS) $< $(CORE_LIB) $(LDFLAGS) -o $@
	@echo "  built $@"

cli: $(CLI_BIN)

app: cli
	@bash scripts/build-app.sh

kext:
	@bash scripts/build-kext.sh

# Regenerate both AppIcon.icns variants from the vector source.
# (build-app.sh also does this automatically if no .icns exists yet.)
icon:
	@bash scripts/make-icon.sh

test: cli
	@$(CLI_BIN) --selftest

clean:
	rm -rf $(BUILD)

help:
	@echo "make          - core lib + CLI + macOS app + kext"
	@echo "make core     - libipmcore.a only"
	@echo "make cli      - ipm-cli only"
	@echo "make app      - IntelPowerMonitor.app (requires built core lib)"
	@echo "make kext     - IntelPowerMSR.kext (requires Kernel.framework headers)"
	@echo "make icon     - regenerate AppIcon.icns (brand + minimal variants)"
	@echo "make test     - run unit + pipeline self test"
	@echo "make clean    - remove build products"
