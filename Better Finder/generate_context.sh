#!/bin/bash
OUTPUT="Project_Context.md"

cat > "$OUTPUT" <<EOF
# Better Finder Project Context

## Mission
To build the fastest, most premium file manager for macOS, superior to Finder.
- **Engine**: C++ Indexing + SQLite + WAL Mode.
- **Rendering**: Metal-accelerated UI (120fps).
- **UX**: Instant navigation, indeterminate progress feedback, polished onboarding.

## Recent Changes (Feb 2026)
1. **Storage Optimization**: Implemented WAL Checkpointing (\`maybeCheckpointWal\`) to prevent DB bloat (50GB+ -> Optimized).
2. **Stability**: Fixed Layout Loop in \`ModernFileListView\` (epsilon check) and Zombie Indexer processes (\`stopDaemon\` on generic termination).
3. **UI Polish**: 
    - Updated Onboarding with SF Symbols and "Metal/Speed" branding.
    - Added "Enable Animations" toggle in Settings.
    - Added Dock Menu ("Open New Window").
4. **Build System**:
    - Created \`create_dmg.sh\` for one-click release building.
    - Fixed build errors in \`OnboardingWindowController\` and \`MetadataIndex\`.

## Usage
- **Build Release**: Run \`./create_dmg.sh\`. Artifact is in \`~/Downloads\`.
- **Restart Context**: Use this file to ground future agents.

# Source Code
EOF

find . -type f \( -name "*.swift" -o -name "*.cpp" -o -name "*.h" -o -name "*.sh" -o -name "*.md" \) \
    -not -path "./.build/*" \
    -not -path "./.swiftpm/*" \
    -not -name "Project_Context.md" \
    -not -name "full_source_code.md" \
    -print0 | sort -z | while IFS= read -r -d '' file; do
    
    echo "Processing: $file"
    echo "" >> "$OUTPUT"
    echo "<file path=\"${file#./}\">" >> "$OUTPUT"
    cat "$file" >> "$OUTPUT"
    echo "" >> "$OUTPUT"
    echo "</file>" >> "$OUTPUT"
done

echo "✅ Generated $OUTPUT"
