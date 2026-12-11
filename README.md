# Visualized Effects

**Weather, effects, materials and building tools for Roblox Studio. Free and open source (MIT).**

Visualized Effects is a Studio plugin with three tools, each in its own window:

| Tool | What it does |
|---|---|
| **Effects** | Snow (that builds up and melts), rain and storms with lightning, fog, falling leaves, water and waterfalls, particle emitters and a weather director. Edit them in an Explorer + Properties window, preview them live without pressing Play, and install the small runtime your game needs with one click. |
| **Materials** | Paint materials and MaterialService textures onto parts, whole models or single faces with a click. |
| **Building** | 58 shapes (spheres, arches, towers, trees, mountains, helixes, fractals, your own formula...), placed with a click and then moved, resized and turned before you lock them in. Region tools (fill, walls, replace, overlay, line), copy / paste / stack, gradients, terrain building and a command bar (`/sphere granite 24`). |

Every change is one Ctrl+Z step, and the plugin works in Team Create.

## Install

**From the Creator Store** (recommended): open the plugin's [Creator Store page](https://create.roblox.com/store/asset/82196746882379) and click **Get**, or search for *Visualized Effects* in Studio's Toolbox (Plugins) and click **Install**.

**From GitHub**: download `VisualizedEffects.rbxmx` from the [latest release](https://github.com/ZergsReplicator/visualized-effects/releases/latest) and put it in your local plugins folder:

- Windows: `%LOCALAPPDATA%\Roblox\Plugins`
- macOS: `~/Documents/Roblox/Plugins`

Then restart Studio (or reopen your place). The buttons appear in the **Plugins** tab: **Effects**, **Materials**, **Building** and **Help**.

## Quick start

- **Effects**: click **+ Add**, pick an effect, then **Preview**. The guide (info icon) walks you through everything on a practice map.
- **Materials**: pick a tile, click parts in the 3D view. Alt+click picks up a part's material.
- **Building**: pick a shape in the window's Explorer, click in the 3D view to place it, drag it or its handles to shape it, then click it to lock it in. Type `/help` in the command bar for every command.
- **Help**: the **Help** button opens the FAQ and links.

## Building from source

The plugin's source lives in [`plugin-src/`](plugin-src) as plain `.lua` files (one per script). [`build.ps1`](build.ps1) turns them into the plugin file:

```powershell
.\build.ps1             # builds dist\VisualizedEffects.rbxmx
.\build.ps1 -Install    # ...and copies it into Studio's plugins folder
```

The plugin checks its own files when it starts (a fingerprint per file, listed in `Manifest.lua`). The build regenerates those fingerprints, so **always rebuild after editing the source**. A copy edited by hand inside Studio will show the "can't run" screen. See [CONTRIBUTING.md](CONTRIBUTING.md) for details.

## Reporting bugs

Open an [issue](https://github.com/ZergsReplicator/visualized-effects/issues). Say what you clicked, what you expected and what happened, and paste any red text from Studio's **Output** window that mentions Visualized Effects.

## License

[MIT](LICENSE): free for any use, including commercial games. Credit is appreciated but not required.

Includes **Prisma** by spectralwiz (MIT), see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
