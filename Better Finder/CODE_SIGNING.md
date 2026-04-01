# Code Signing and Notarization

This document explains how to set up code signing and notarization for Better Finder distribution.

## Required Certificates

### 1. Developer ID Application Certificate

Required for signing apps distributed outside the Mac App Store (direct distribution).

1. Request certificate from Apple Developer Portal
2. Certificate type: **Developer ID Application**
3. Export as `.p12` file:
   ```bash
   security export -k login.keychain -t certs -f pkcs12 -o developer-id.p12
   ```

### 2. Apple ID Credentials

- **Apple ID**: Your Apple Developer account email
- **App-Specific Password**: Generate at appleid.apple.com → Sign In → Security → App-Specific Passwords

## GitHub Secrets Setup

Add these secrets to your GitHub repository:

| Secret Name | Description |
|-------------|-------------|
| `DEVELOPER_ID_CERT` | Base64-encoded Developer ID certificate (`.p12`) |
| `APPLE_ID_PASSWORD` | App-specific password for notarization |
| `APPLE_ID` | Apple Developer account email |
| `APPLE_TEAM_ID` | Team ID from Apple Developer portal |
| `KEYCHAIN_PASSWORD` | Password to unlock login keychain |

### Encoding Certificate for GitHub

```bash
# Encode certificate
base64 -i developer-id.p12 -o cert-base64.txt

# Add to GitHub secrets (copy contents of cert-base64.txt)
```

### Importing Certificate in GitHub Actions

```yaml
- name: Import Certificate
  run: |
    echo "$DEVELOPER_ID_CERT" | base64 -d > cert.p12
    security import cert.p12 -t certs -f pkcs12 -k login.keychain -P "" -T /usr/bin/codesign -T /usr/bin/stapler
    security set-key-partition-list -S apple-tool:,apple: -k "" login.keychain
```

## Manual Notarization

If you need to manually notarize:

```bash
# 1. Sign the app
codesign --force --deep --sign "Developer ID Application: Your Name (TEAMID)" "Better Finder.app"

# 2. Submit for notarization
xcrun notarytool submit "Better Finder.app" \
    --apple-id "your@email.com" \
    --password "xxxx-xxxx-xxxx-xxxx" \
    --team-id "TEAMID" \
    --wait

# 3. Staple the notarization ticket
xcrun stapler staple "Better Finder.app"

# 4. Verify
xcrun stapler validate "Better Finder.app"
```

## Troubleshooting

### Common Issues

1. **"No identity found"**: Certificate not installed or wrong name
   ```bash
   security find-identity -v -p codesigning
   ```

2. **"Entity not trusted"**: Certificate chain issue
   ```bash
   security verify-cert -certs /path/to/certificate
   ```

3. **Notarization failed**: Check email for Apple rejection notice

### DMG Signing

After notarizing the `.app`, the DMG should be re-signed:

```bash
hdiutil attach BetterFinder_Installer.dmg -mountpoint /Volumes/BetterFinder
codesign --force --sign "Developer ID Application: Your Name (TEAMID)" /Volumes/BetterFinder/BetterFinder.app
hdiutil detach /Volumes/BetterFinder
```
