# Grabby

A tiny macOS menu-bar app that lets you move and resize windows by dragging anywhere inside them while holding a modifier key, like window managers on Linux/X11.

## Usage

| Action | Result |
| --- | --- |
| Modifier + left-drag | Move the window |
| Modifier + right-drag | Resize the window (from the nearest corner) |
| Drag to a screen edge or corner | Snap, with a preview overlay |

The default modifier is Command. The window is raised and focused when you start dragging, and the click is not passed to the app underneath.

### Snapping

While moving a window, drop it at:

- **Left or right edge**: that half of the screen
- **Top edge**: maximize
- **Corners**: that quarter of the screen

Snapping works per screen and respects the menu bar and Dock.

When you move a snapped window again, it returns to its previous size, and the cursor stays at the same relative spot in the window.

### Menu-bar options

- **Enabled**: turn the app on or off
- **Snap to screen edges**: toggle snapping
- **Modifier key**: Command, Option or Control. The modifier must be held on its own, so combinations like Command+Shift are ignored.
- **Launch at login**

## Requirements

- macOS 13 or later
- Xcode Command Line Tools (`xcode-select --install`)

## Build and run

```
cd Grabby
./build.sh
open Grabby.app
```

On first launch, allow the app in **System Settings → Privacy & Security → Accessibility**. It starts working as soon as access is granted.

## Troubleshooting

**Windows don't move after a rebuild.** Each rebuild is ad-hoc signed, so macOS may keep the old Accessibility entry but no longer trust the new build. Reset it and relaunch:

```
pkill Grabby
tccutil reset Accessibility local.grabby
open Grabby.app
```

If the first item in the menu-bar menu says "Grant Accessibility access…", the permission is still missing.

**Command-click stops working in other apps.** The app swallows Command+click while enabled, which affects things like multi-select in Finder. Switch to Option or Control from the menu.

**Some windows won't move.** Full-screen windows and some system windows can't be moved through the Accessibility API.

**Rectangle (or similar) doesn't snap these drags.** Other snapping apps watch real title-bar drags, which Grabby hides, so it has its own snapping built in. Other apps still work as normal for title-bar drags and keyboard shortcuts.

## Files

- `Sources/main.swift`: the whole app
- `build.sh`: compiles and bundles `Grabby.app`
