CC ?= clang
CFLAGS ?= -std=c17 -Wall -Wextra -Wpedantic -O2
OBJCFLAGS ?= -Wall -Wextra -Wpedantic -O2
FRAMEWORKS := -framework CoreFoundation -framework IOKit

LABEL := com.user.chargeSoundAndGif
BUILD_DIR := build
SRC := src/poke_charge_monitor.c
BIN := $(BUILD_DIR)/poke-charge-monitor
PLAYER := $(BUILD_DIR)/poke-charge-play
MODE := overlay
PLIST := com.user.chargeSoundAndGif.plist
AGENT_CONFIG := $(BUILD_DIR)/$(LABEL)-$(MODE).plist
LAUNCH_AGENT := $(HOME)/Library/LaunchAgents/$(LABEL).plist
LOG_PATH := $(HOME)/Library/Logs/poke_charge.log
USER_ID := $(shell id -u)

.PHONY: all check clean agent-config install uninstall

all: $(BIN) $(PLAYER)

$(BIN): $(SRC) | $(BUILD_DIR)
	$(CC) $(CFLAGS) $< $(FRAMEWORKS) -o $@

$(PLAYER): src/poke_charge_play.m | $(BUILD_DIR)
	$(CC) $(OBJCFLAGS) -fobjc-arc $< -framework AppKit -framework CoreAudio -framework QuickLookUI -o $@

$(BUILD_DIR):
	mkdir -p $@

check: all agent-config
	/bin/bash -n play_gif_and_sound.sh
	$(BIN) --once

agent-config: | $(BUILD_DIR)
	@case "$(MODE)" in \
		overlay|quicklook) ;; \
		*) echo "MODE must be overlay or quicklook" >&2; exit 64 ;; \
	esac
	@set -e; \
	candidate=$$(mktemp "$(AGENT_CONFIG).XXXXXX"); \
	trap 'test ! -f "$$candidate" || unlink "$$candidate"' EXIT; \
	cp "$(PLIST)" "$$candidate"; \
	plutil -replace Label -string "$(LABEL)" "$$candidate"; \
	plutil -replace ProgramArguments -array "$$candidate"; \
	plutil -insert ProgramArguments.0 -string "$(abspath $(BIN))" "$$candidate"; \
	plutil -insert ProgramArguments.1 -string "--action" "$$candidate"; \
	plutil -insert ProgramArguments.2 -string "$(abspath $(PLAYER))" "$$candidate"; \
	plutil -replace WorkingDirectory -string "$(CURDIR)" "$$candidate"; \
	plutil -replace EnvironmentVariables.POKE_CHARGE_MODE -string "$(MODE)" "$$candidate"; \
	plutil -replace StandardOutPath -string "$(LOG_PATH)" "$$candidate"; \
	plutil -replace StandardErrorPath -string "$(LOG_PATH)" "$$candidate"; \
	plutil -lint "$$candidate"; \
	test "$$(plutil -extract ProgramArguments raw -expect array -o - "$$candidate")" = 3; \
	test "$$(plutil -extract EnvironmentVariables.POKE_CHARGE_MODE raw -o - "$$candidate")" = "$(MODE)"; \
	mv "$$candidate" "$(AGENT_CONFIG)"

install: all agent-config
	@mkdir -p "$(HOME)/Library/LaunchAgents" "$(HOME)/Library/Logs"
	@install -m 644 "$(AGENT_CONFIG)" "$(LAUNCH_AGENT)"
	@launchctl bootout "gui/$(USER_ID)/$(LABEL)" >/dev/null 2>&1 || true
	@launchctl bootstrap "gui/$(USER_ID)" "$(LAUNCH_AGENT)"
	@echo "Installed and started $(LABEL) ($(MODE))"

uninstall:
	@launchctl bootout "gui/$(USER_ID)/$(LABEL)" >/dev/null 2>&1 || true
	@rm -f "$(LAUNCH_AGENT)"
	@echo "Uninstalled $(LABEL)"

clean:
	rm -rf "$(BUILD_DIR)"
