# HelloPhotogrammetry (v2.5.1)

An expanded command-line photogrammetry tool for macOS built on Apple's RealityKit `PhotogrammetrySession` API (originally based on Apple's WWDC21 sample code).

In addition to standard `.usdz` and unpacked `.obj`/`.usda`/PBR texture generation, **v2.5.1** exposes newer RealityKit Object Capture capabilities—including object-mask toggling, quad mesh generation, custom polygon/texture budgets, self-contained COLMAP dataset export (`sparse/0`, upright 95% `.jpg`/`.png` `images/`, and Apple Vision foreground `masks/`) for 3D Gaussian Splatting, persistent config defaults, embedded model metadata, and end-of-run process summaries.

---

## Requirements
* **macOS 12.0+** *(macOS 14.0+ for `--export-masks`; macOS 15.0 Sequoia or newer for `--quads`, custom detail budgets, and `--checkpoint-dir`)*
* **Hardware:** Apple Silicon Mac (M1 or newer) **or** an Intel Mac with an AMD GPU with at least **4 GB VRAM**

---

## Quick Start (Prebuilt Binary)
1. Download `HelloPhotogrammetry-v2.5.1-macOS-universal.zip` from the [Releases](https://github.com) page and unzip it.
2. Because the universal binary (`arm64` + `x86_64`) is ad-hoc signed, remove the macOS quarantine flag once before running:
   ```bash
   xattr -d com.apple.quarantine ./HelloPhotogrammetry
   ```
3. Run your first reconstruction:
   ```bash
   ./HelloPhotogrammetry /path/to/images /path/to/output.usdz -d full -f high
   ```

---

## Usage & CLI Options (`--help`)

```text
OVERVIEW: Reconstructs 3D USDZ model from a folder of images.

USAGE: hello-photogrammetry [<options>] <input-folder> [<output-filename>]

ARGUMENTS:
  <input-folder>          The local input file folder of images.
  <output-filename>       Full path to the USDZ output file (optional when --poses-only is used).

OPTIONS:
  -d, --detail <detail>   detail {preview, reduced, medium, full, raw}  Detail of output model in terms of mesh size and texture size. (default: nil)
  -o, --sample-ordering <sample-ordering>
                          sampleOrdering {unordered, sequential}  Setting to sequential may speed up computation if images are captured in a spatially sequential pattern.
  -f, --feature-sensitivity <feature-sensitivity>
                          featureSensitivity {normal, high}  Set to high if the scanned object does not contain a lot of discernible structures, edges or textures.
  --disable-object-masking
                          Disable automatic foreground object masking (useful for full scenes and room scans).
  --quads                 Quad-based mesh instead of triangles (macOS 14+)
  --max-polygons <max-polygons>
                          Max polygons for custom detail mode, auto-selects custom detail mode (e.g. 500000).
  --texture-size <texture-size>
                          Max texture size in custom detail mode {1k, 2k, 4k, 8k, 16k}.
  --texture-format <texture-format>
                          Texture image format for custom detail mode {png, jpeg}.
  --colmap-dir <colmap-dir>
                          Folder to export COLMAP sparse files to
  --image-format <image-format>
                          Image format for bundled COLMAP images {jpg, png} (default: jpg at 95% quality).
  --export-masks          Export foreground subject masks into <colmap-dir>/../masks/ for 3DGS trainers (macOS 14+).
  --poses-only            Export only camera poses and sparse point cloud (requires --colmap-dir).
  --temp-dir <temp-dir>   Folder to dump temp files in, overrides TMPDIR env var
  --checkpoint-dir <checkpoint-dir>
                          Folder for intermediary cache reconstruction data
  --config <config>       Path to cfg file of key=value defaults, default ~/.HelloPhotogrammetry.cfg
  --author <author>       Author name for model metadata
  --copyright <copyright> Copyright for model metadata
  --version               Show the version.
  -h, --help              Show help information.
```

---

## Common Workflow Examples

### 1. Custom Polygon Budget & Quad Topology (for Blender / 3D Printing)
```bash
./HelloPhotogrammetry ./my_photos ./model_quads.usdz \
  --max-polygons 250000 \
  --texture-size 4k \
  --texture-format jpeg \
  --quads
```

### 2. Full Room / Environment Scan (Object Masking Disabled)
```bash
./HelloPhotogrammetry ./room_photos ./room_scan.usdz \
  -d full \
  -f high \
  --disable-object-masking
```

### 3. Export Unpacked OBJ, MTL, USDA & PBR Textures
Pass an existing folder path (without a `.usdz` extension) as `<output-filename>`:
```bash
mkdir -p ./unpacked_model
./HelloPhotogrammetry ./my_photos ./unpacked_model -d full --quads
```

### 4. Export Self-Contained COLMAP Bundle for Full-Scene 3D Gaussian Splatting (Brush / Postshot / gsplat)
Skips mesh baking, disables foreground object masking so background points are preserved in `points3D.txt`, and converts aligned photos (including `.HEIC` and `.TIFF`) into upright 95% `.jpg` files in `./splat_dataset/images/`:
```bash
./HelloPhotogrammetry ./scene_photos \
  --poses-only \
  --disable-object-masking \
  -f high \
  --colmap-dir ./splat_dataset/sparse/0
```
*(Tip: Add `-o sequential` if your photos or extracted video frames were captured in strict spatial order to speed up matching.)*

### 5. Turntable / Object Splat with Foreground Subject Masks (`--export-masks`)
Keeps RealityKit's foreground object focus enabled and generates matching black-and-white masks via Apple's `Vision` framework into `./splat_dataset/masks/` (or pass `--image-format png` for lossless PNGs and masks) so Brush or Postshot isolates the object cleanly:
```bash
./HelloPhotogrammetry ./object_photos \
  --poses-only \
  -f high \
  --export-masks \
  --colmap-dir ./splat_dataset/sparse/0
```

---

## Persistent Defaults (`~/.HelloPhotogrammetry.cfg`)
Create `~/.HelloPhotogrammetry.cfg` (or pass `--config <path>`) to set default `key=value` options. Any flag passed explicitly on the command line overrides the config file:

```ini
# ~/.HelloPhotogrammetry.cfg
detail=full
feature-sensitivity=high
author=Your Name
copyright=© 2026 Your Name
```

---

## Building & Testing from Source
Requires Xcode 16+ on macOS:
```bash
xcodebuild -project HelloPhotogrammetry.xcodeproj \
  -scheme HelloPhotogrammetry \
  -configuration Release \
  -derivedDataPath ./build \
  ARCHS="arm64 x86_64" \
  ONLY_ACTIVE_ARCH=NO \
  CODE_SIGN_IDENTITY="-" \
  CODE_SIGNING_REQUIRED=NO
```

### Regression Verification Suite (`verify_all.sh`)
If you modify the source and want to verify all 8 core workflows (USDZ metadata stamping, quad/unmasked meshes, custom detail budgets, unpacked folder exports, config overrides, custom temp/checkpoint paths, and COLMAP JPG/PNG + mask exports), copy your built binary to `../dist/HelloPhotogrammetry`, place a test photo set at `../test_runs/Rock36Images`, and run:
```bash
./verify_all.sh
```
Results and per-test logs are saved automatically into a timestamped directory under `../verification_runs/`.

---

## License
Based on Apple's `HelloPhotogrammetry` sample code. See [LICENSE.txt](LICENSE.txt) and [ACKNOWLEDGEMENTS.txt](ACKNOWLEDGEMENTS.txt) for details.

