# shapr3d-glb-downloader

Download either the GLB model behind a public Shapr3D Webviewer link, convert that public mesh to STL, or, with an authenticated token, download the native `.shapr` project file.

The script is intentionally dependency-light and targets out-of-the-box macOS. It uses `zsh`, `curl`, and standard command line tools. If a required command is missing, it can install missing dependencies through Homebrew at runtime.

## Usage

```zsh
./shapr3d-download-glb.sh 'https://app.shapr3d.com/p/PROJECT_ID/v/VIEW_LINK_ID?...'
```

With an explicit output path:

```zsh
./shapr3d-download-glb.sh -o model.glb 'https://app.shapr3d.com/p/PROJECT_ID/v/VIEW_LINK_ID?...'
```

Download and convert the public mesh to STL:

```zsh
./shapr3d-download-glb.sh --stl -o model.stl 'https://app.shapr3d.com/p/PROJECT_ID/v/VIEW_LINK_ID?...'
```

Download the native Shapr3D project file:

```zsh
SHAPR3D_BEARER_TOKEN='...' ./shapr3d-download-glb.sh --shapr -o UntitledProject.shapr 'https://app.shapr3d.com/p/PROJECT_ID/v/VIEW_LINK_ID?...'
```

or:

```zsh
./shapr3d-download-glb.sh --shapr --token '...' -o UntitledProject.shapr 'https://app.shapr3d.com/p/PROJECT_ID/v/VIEW_LINK_ID?...'
```

Experimental Parasolid extraction from a downloaded `.shapr`:

```zsh
./shapr3d-extract-parasolid.sh -o extracted_xt UntitledProject.shapr
```

Extract sketches from a downloaded `.shapr`:

```zsh
./shapr3d-extract-sketches.py -o extracted_sketches UntitledProject.shapr
```

For GLB and STL modes, the link must include `/v/VIEW_LINK_ID`. A bare `/p/PROJECT_ID` link is enough only for `--shapr`.

If no output path is provided, the file is saved as:

```text
shapr3d_<project-id>_rev<revision-id>.glb
```

For STL mode without `-o`, the file is saved as:

```text
shapr3d_<view-link-id>.stl
```

## What It Downloads

### GLB Mode

Shapr3D Webviewer serves a binary glTF file (`.glb`) through a short-lived signed download URL. This script:

1. extracts the `viewLinkId` from `/v/<viewLinkId>`,
2. calls Shapr3D's web export endpoint,
3. extracts the signed model download URL,
4. downloads and verifies the GLB magic header.

This is the Webviewer mesh export, not a native `.shapr`, STEP, Parasolid, or history-based CAD model.

### STL Mode

When `--stl` is used, the script downloads the same public Webviewer `.glb` to a temporary file and converts it with `assimp export`.

On macOS, if `assimp` is missing, the script installs it with Homebrew. If the GLB uses Draco mesh compression, the script decodes it first with `gltf-transform copy`; when `gltf-transform` is not installed, it runs the official CLI through `npx -y @gltf-transform/cli`.

### SHAPR Mode

When `--shapr` is used, the script calls:

```text
https://sync.api.shapr3d.com/web/projects/{projectId}
```

and extracts:

```text
latestRevision.fileDownload.url
```

That endpoint requires an authenticated `Authorization: Bearer ...` token from the Shapr3D web app, for example one captured from a HAR file for an account that is allowed to access the project.

### Experimental Parasolid Extraction

`.shapr` files are ZIP containers with a `workspace` SQLite database. In tested files, Shapr3D stores Parasolid transmit records in `HistoryImportedBodies.BodyData`, `HistoryImportedPrototypes.BodyData`, and `BodyRevisionPartitions.Block` / `Deltas`, depending on workspace schema version.

`shapr3d-extract-parasolid.sh` extracts those raw blobs as `.x_t` candidates and writes table/count summaries. This is not an official Shapr3D export, and downstream CAD tools may reject partition or delta records.

### Experimental Sketch Extraction

`shapr3d-extract-sketches.py` reads `SketchControllers`, `SketchCurves`, and `Constraints` from the inner workspace SQLite database. It writes one JSON, SVG preview, and minimal DXF per sketch.

In tested files, curve type `0` is a line, `1` is an arc, `2` is a circle, and `3` is a spline/Bezier. The DXF/SVG exports use local sketch coordinates and scale Shapr's meter-like values to millimeters.

## Notes

- Only use this for Shapr3D links you are allowed to access.
- Signed download URLs expire quickly, so the script fetches a fresh one every run.
- The HTTP requests include normal browser-like headers for compatibility with the Webviewer flow.
- Do not commit or share Bearer tokens. Prefer `SHAPR3D_BEARER_TOKEN` over `--token` if shell history is a concern.

## License

MIT
