# Better Finder agent notes

- The Swift package is in `Better Finder/` (not the repo root); run `swift` and `scripts/*` from there.
- Verify changes with `./scripts/quality_gate.sh` before packaging; see `Better Finder/TESTING.md`.
- Do not commit build logs, `.swiftpm/xcuserdata`, or `*_error.txt` files.
- Context for the engine and UI decisions is in `Better Finder/Project_Context.md`.
- Do not commit secrets or signing credentials; see `Better Finder/CODE_SIGNING.md`.
