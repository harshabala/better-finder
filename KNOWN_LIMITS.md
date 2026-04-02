# KNOWN_LIMITS.md

## v1.0 Limitations

### Performance
- Folders >100k files may slow scrolling (index still ingests)
- First launch takes 2-5min depending on disk size
- Thumbnails cached in-memory (restart to clear)

### Not Yet Supported
- Network shares (NFS, SMB) - readonly only
- Symlinks inside indexed folders
- Very long paths (>260 chars)
- iCloud Drive on-demand files

### Known Workarounds
- For slow folders: use filters (docs/media/code tabs)
- For stale results: cmd+R to force rescan
- For memory usage: restart app if >500MB
