# HelloPhotogrammetry (v2.0.0)

An expanded command-line photogrammetry tool for macOS built on Apple's RealityKit `PhotogrammetrySession` API (originally based on Apple's WWDC21 sample code).

In addition to standard `.usdz` and unpacked `.obj`/`.usda`/PBR texture generation, **v2.0.0** exposes newer RealityKit Object Capture capabilities—including object-mask toggling, quad mesh generation, custom polygon/texture budgets, COLMAP sparse data export (`cameras.txt`, `images.txt`, `points3D.txt`) for 3D Gaussian Splatting, persistent config defaults, and embedded model metadata.

---

## Requirements
* **macOS 12.0+** *(macOS 15.0 Sequoia or newer required for `--quads`, custom detail budgets, and `--checkpoint-dir`)*
* **Hardware:** Apple Silicon Mac (M1 or newer) **or** an Intel Mac with an AMD GPU with at least **4 GB VRAM**

---

## Quick Start (Prebuilt Binary)
1. Download `HelloPhotogrammetry-v2.0.0-macOS-universal.zip` from the [Releases](https://github.com) page and unzip it.
2. Because the universal binary (`arm64` + `x86_64`) is ad-hoc signed, remove the macOS quarantine flag once before running:
   ```bash
   xattr -d com.apple.quarantine ./HelloPhotogrammetry
   ```
3. Run your first reconstruction:
   ```bash
   ./HelloPhotogrammetry /path/to/images /path/to/output.usdz -d full -o sequential -f high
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
  --quads                 Quad-based mesh instead of triangles (macOS 15+)
  --max-polygons <max-polygons>
                          Max polygons for custom detail mode, auto-selects custom detail mode (e.g. 500000).
  --texture-size <texture-size>
                          Max texture size in custom detail mode {1k, 2k, 4k, 8k, 16k}.
  --texture-format <texture-format>
                          Texture image format for custom detail mode {png, jpeg}.
  --colmap-dir <colmap-dir>
                          Folder to export COLMAP sparse files to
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
  -o sequential \
  -f high \
  --disable-object-masking
```

### 3. Export Unpacked OBJ, MTL, USDA & PBR Textures
Pass an existing folder path (without a `.usdz` extension) as `<output-filename>`:
```bash
mkdir -p ./unpacked_model
./HelloPhotogrammetry ./my_photos ./unpacked_model -d full --quads
```

### 4. Export COLMAP Sparse Data for 3D Gaussian Splatting (Brush / Postshot / gsplat)
Skips mesh baking and exports `cameras.txt` (with EXIF 35mm-equivalent focal length), `images.txt`, and `points3D.txt`:
```bash
./HelloPhotogrammetry ./my_photos \
  --poses-only \
  -o sequential \
  -f high \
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

## Building from Source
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

---

## License
Based on Apple's `HelloPhotogrammetry` sample code. See [LICENSE.txt](LICENSE.txt) and [ACKNOWLEDGEMENTS.txt](ACKNOWLEDGEMENTS.txt) for details.

