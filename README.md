# shapr3d-glb-downloader

Download either the GLB model behind a public Shapr3D Webviewer link or, with an authenticated token, the native `.shapr` project file.

The script is intentionally dependency-light and targets out-of-the-box macOS. It uses `zsh`, `curl`, and standard command line tools. If a required command is missing, it can install missing dependencies through Homebrew at runtime.

## Usage

```zsh
./shapr3d-download-glb.sh 'https://app.shapr3d.com/p/PROJECT_ID/v/VIEW_LINK_ID?...'
```

With an explicit output path:

```zsh
./shapr3d-download-glb.sh -o model.glb 'https://app.shapr3d.com/p/PROJECT_ID/v/VIEW_LINK_ID?...'
```

Download the native Shapr3D project file:

```zsh
SHAPR3D_BEARER_TOKEN='...' ./shapr3d-download-glb.sh --shapr -o UntitledProject.shapr 'https://app.shapr3d.com/p/PROJECT_ID/v/VIEW_LINK_ID?...'
```

or:

```zsh
./shapr3d-download-glb.sh --shapr --token '...' -o UntitledProject.shapr 'https://app.shapr3d.com/p/PROJECT_ID/v/VIEW_LINK_ID?...'
```

If no output path is provided, the file is saved as:

```text
shapr3d_<project-id>_rev<revision-id>.glb
```

## What It Downloads

### GLB Mode

Shapr3D Webviewer serves a binary glTF file (`.glb`) through a short-lived signed download URL. This script:

1. extracts the `viewLinkId` from `/v/<viewLinkId>`,
2. calls Shapr3D's web export endpoint,
3. extracts the signed model download URL,
4. downloads and verifies the GLB magic header.

This is the Webviewer mesh export, not a native `.shapr`, STEP, Parasolid, or history-based CAD model.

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

## Notes

- Only use this for Shapr3D links you are allowed to access.
- Signed download URLs expire quickly, so the script fetches a fresh one every run.
- The HTTP requests include normal browser-like headers for compatibility with the Webviewer flow.
- Do not commit or share Bearer tokens. Prefer `SHAPR3D_BEARER_TOKEN` over `--token` if shell history is a concern.

## License

MIT
