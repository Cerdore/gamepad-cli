# gamepad-cli

Command-line tool to control Claude Code with a Nintendo Switch Pro Controller.
Maps gamepad buttons to keyboard shortcuts.

## Quick Start

```bash
make && ./gamepad-cli
```

## Requirements

- macOS 14+ (Sonoma)
- Accessibility permission: System Settings → Privacy & Security → Accessibility → enable your terminal
- Nintendo Switch Pro Controller paired via Bluetooth

## Usage

```bash
./gamepad-cli              # English (default)
./gamepad-cli --lang zh    # 中文
./gamepad-cli --lang en    # English
./gamepad-cli --quiet      # Suppress button logs (connection/error logs remain)
./gamepad-cli -q           # Same as --quiet
```

Language is auto-detected from `LANG` environment variable:
```bash
LANG=zh_CN.UTF-8 ./gamepad-cli      # 中文
LANG=en_US.UTF-8 ./gamepad-cli      # English
```

Press `Ctrl+C` to quit.

## Mappings

### Base Layer

| Button | Action |
|--------|--------|
| A | Enter (confirm) |
| B | Escape (cancel) |
| X | Ctrl+C (interrupt) |
| Y | Cmd+V (paste) |
| D-pad ↑ | Up (history, with repeat) |
| D-pad ↓ | Down (history, with repeat) |
| D-pad ← | Cmd+Shift+[ (prev tab, with repeat) |
| D-pad → | Cmd+Shift+] (next tab, with repeat) |
| L2 (left trigger) | Option+Ctrl (voice input toggle) |
| R2 (right trigger) | Enter (submit) |
| L3 (left stick click) | Right click |
| R3 (right stick click) | Left click |
| + (Menu) | Type "/" (slash cmd) |
| - (Options) | Type "/clear" |

### L1 Layer (hold left shoulder)

| Combo | Action |
|-------|--------|
| L1 + Y | Cmd+C (copy) |
| L1 + B | Delete (with repeat) |
| L1 + D-pad ← | Cmd+Shift+Tab (prev app) |
| L1 + D-pad → | Cmd+Tab (next app) |
| L1 + D-pad ↑ | Cmd+W (close tab) |
| L1 + D-pad ↓ | Cmd+T (new tab) |
| L1 + L3 | Right click |
| L1 + R3 | Left click |

### R1 System Layer (hold right shoulder)

| Combo | Action | Key Combo |
|-------|--------|-----------|
| R1 + D-pad ↑ | Mission Control | Ctrl+↑ |
| R1 + D-pad ↓ | App Windows (Expose) | Ctrl+↓ |
| R1 + D-pad ← | Previous Desktop/Space | Ctrl+← |
| R1 + D-pad → | Next Desktop/Space | Ctrl+→ |
| R1 tap | Shift+Tab (mode switch) | — |

### Sticks

- Left stick → Arrow keys (with auto-repeat)
- Right stick → Scroll wheel
- L1 + Left stick ←/→ → App switcher (Cmd+Tab / Cmd+Shift+Tab)
- L1 + Right stick → Mouse cursor movement

### Voice Input (L2 Trigger)

Each press of the left trigger sends an Option+Ctrl pulse designed for WeChat's voice input:
- First press: Start voice recognition (speak into WeChat)
- Second press: Insert recognized text into the input field

If using a different input method, you may need to configure its voice shortcut to Option+Ctrl.

## Build

```bash
make          # compile (auto code-signs for stable permissions)
make run      # compile and run
make clean    # remove binary
```

## Troubleshooting

**Keyboard events not working:** Ensure your terminal has Accessibility permission.
Open System Settings → Privacy & Security → Accessibility, and add/enable your terminal app.

**Voice input not triggering:** Verify WeChat's voice input shortcut is set to Option+Ctrl.
The tool sends both modifiers simultaneously in a single event.

**Controller not detected:** Ensure Bluetooth is on and the controller is paired.
The tool auto-discovers wireless controllers on startup.
