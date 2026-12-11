# Publishing a release

How to put Visualized Effects on GitHub and the Roblox Creator Store, and how to ship updates. Do the steps in this order the first time.

## 1. Fill in the plugin's links

Open `plugin-src/VisualizedEffects/About.lua` and fill in what you have so far:

```lua
Author = "YourName",
GitHub = "https://github.com/YourName/visualized-effects",
CreatorStore = "", -- fill in after step 3, then rebuild and update
```

The Help & FAQ window shows these. A link left as `""` shows as "Not published yet". Also put your name in [`LICENSE`](../LICENSE) if you like ("Copyright (c) 2026 YourName").

## 2. Put the project on GitHub

You need a free GitHub account (github.com).

**Easiest: GitHub Desktop** (no command line)

1. Install GitHub Desktop from desktop.github.com and sign in.
2. **File > Add local repository...**, choose this project's folder. It offers to *create a repository* here: click that, keep the name `visualized-effects`, leave "Git ignore" as None (the project already has a `.gitignore`), and click **Create repository**.
3. Click **Publish repository**. **Untick "Keep this code private"** so it's open source, then **Publish**.
4. From then on: after changing files, write a short summary bottom-left, click **Commit to main**, then **Push origin**.

**Or with Git on the command line** (after installing Git from git-scm.com), from the project folder:

```powershell
git init
git add .
git commit -m "Visualized Effects 1.0.0"
git branch -M main
git remote add origin https://github.com/YourName/visualized-effects.git
git push -u origin main
```

(Create the empty repository on github.com first: **New repository**, Public, without a README.)

**Or by uploading in the browser**: on github.com click **New repository** (Public), then **uploading an existing file**, and drag in everything from this folder except `dist`. Simple, but every later update has to be re-uploaded by hand.

### Make a release on GitHub

1. Run `.\build.ps1` to make `dist\VisualizedEffects.rbxmx`.
2. On your repository's page: **Releases > Draft a new release**. Tag: `v1.0.0`, title: `Visualized Effects 1.0.0`, paste the notes from [`CHANGELOG.md`](../CHANGELOG.md).
3. Attach `dist\VisualizedEffects.rbxmx` and click **Publish release**.

## 3. Publish the plugin on Roblox

1. Run `.\build.ps1` (if you haven't) so `dist\VisualizedEffects.rbxmx` is up to date.
2. Open any place in Studio. In the Explorer, right-click **ServerStorage** > **Insert from File...** and pick `dist\VisualizedEffects.rbxmx`. A Script called **VisualizedEffects** appears.
3. Select that Script, then in Studio's **Plugins** menu choose **Publish as Plugin**.
4. In the Asset Configuration window: click the puzzle-piece picture to upload a 512×512 icon (optional), fill in **Name** (Visualized Effects) and **Description**, choose yourself or your group as **Creator**, and click **Submit**.

   **Roblox filters descriptions.** Mentioning other websites (like GitHub), usernames with slashes, brackets or lots of numbers can get the whole description replaced with `####`. Keep it plain; this one is safe:

   > A free plugin with three tools for building better places. Effects: snow, rain, storms with lightning, fog, falling leaves, water and particles, with a live preview. Materials: paint materials and textures onto parts with a click. Building: lots of shapes you can place, move, resize and turn before building them, plus tools to fill, copy, paste and stack parts, gradients and terrain building. Every change can be undone. Click the Help button inside the plugin for a guide and answers to common questions.

   The GitHub link lives in the plugin's Help window instead (text inside plugins isn't filtered).
5. Delete the Script from ServerStorage afterwards (it was only there to publish it).
6. Make it public: on the Creator Hub (create.roblox.com) go to **Creations > Development Items > Plugins**, open the plugin, and in **Distribution** turn on **Distribute on Creator Store**. Leave the price as **Free**. Click **Save Changes**.
7. Copy the plugin's Creator Store link into `About.lua` (`CreatorStore`) and the README, rebuild, and publish the update (section 5).

Roblox limits how many plugins you can distribute: 2 per 30 days on an unverified account, 10 on a verified one (age check or government ID). That's plenty for one plugin and its updates.

## 4. Make sure the icons and sounds load for everyone

The plugin loads these images and sounds by ID. If you uploaded any of them yourself and they're **Restricted** (Roblox's asset privacy setting), they show up for you but appear blank or silent for everyone else. That's the kind of bug that only other people see.

For each ID below that **you** uploaded, open it on the Creator Hub (**Creations > Development Items**, or `https://create.roblox.com/dashboard/creations/store/<id>/configure`) and set its permissions to **Open Use**. IDs uploaded by someone else are already public if they load for you without being yours.

| Where | IDs |
|---|---|
| Toolbar and window icons (`Icons.lua`) | 125884111771213, 11330204834, 134732592111406, 131794353088107, 4987600247, 17514296880, 6523858394, 13571270194, 1114393432, 6724857700, 6723921202, 2804603863, 11768918600, 302250236, 11488028230, 76311199408449, 11745872910, 9692125126, 92997438169789 |
| UI sounds (`Sounds.lua`) | 139719503904449, 88442833509532 |
| In-game effect textures (`Bundled/.../Common.lua`, `Settings.lua`) | 7901148353, 9113169432, 9112856553, 9112853287, 9116496316 |

The in-game textures matter most: they're used by every game that installs the effects code.

To check: install the published plugin from a second Roblox account (or ask a friend) and look for blank icons or missing snow / rain textures.

## 5. Shipping an update

1. Make your changes in `plugin-src/`, and bump the version: `.\build.ps1 -Version 1.0.1` (or change the default at the top of `build.ps1`).
2. Test it: `.\build.ps1 -Version 1.0.1 -Install`, reopen your place, try what you changed.
3. Add the changes to `CHANGELOG.md`, commit and push to GitHub, and make a new GitHub release with the `.rbxmx`.
4. On Roblox: insert the new `dist\VisualizedEffects.rbxmx` into a place, select the Script, and choose **Plugins > Publish as Plugin** again. This time pick **Overwrite an existing asset** and choose your plugin, so everyone who installed it gets the update.
