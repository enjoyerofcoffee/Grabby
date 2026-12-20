#  <img src="Resources/AppIcon.png" width="44" align="absmiddle"> Grabby

A tiny macOS menu-bar app that lets you move and resize windows by dragging anywhere inside them while holding a modifier key, like window managers on Linux/X11.

https://github.com/user-attachments/assets/b3688323-a497-4527-8a59-fceb50e062d3

## Usage

<img width="603" height="257" alt="Screenshot 2026-12-20 at 13 13 57" src="https://github.com/user-attachments/assets/d9ec2621-7d98-4e70-a28f-26135ab362ed" />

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



## Install

Clone this repository

In terminal:
```
cd Grabby
./build.sh
open Grabby.app
```
If you want, you can clone and just double click on the `build.sh`, should execute the terminal for you

## Contributions

Feel free to use, make features etc,

### Requirements

- macOS 13 or later
- Xcode Command Line Tools (`xcode-select --install`)

On first launch, allow the app in **System Settings → Privacy & Security → Accessibility**. It starts working as soon as access is granted.

### Troubleshooting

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

