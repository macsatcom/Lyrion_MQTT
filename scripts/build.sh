#!/usr/bin/env bash
# Build the plugin zip and repo.xml into dist/.
# Usage: scripts/build.sh [owner/repo]   (default: $GITHUB_REPOSITORY or macsatcom/Lyrion_MQTT)
set -euo pipefail

cd "$(dirname "$0")/.."
REPO="${1:-${GITHUB_REPOSITORY:-macsatcom/Lyrion_MQTT}}"
VERSION=$(sed -n 's:.*<version>\(.*\)</version>.*:\1:p' LyrionMQTT/install.xml | head -1)
[ -n "$VERSION" ] || { echo "no <version> in install.xml" >&2; exit 1; }

ZIP="LyrionMQTT-$VERSION.zip"
rm -rf dist && mkdir -p dist

# Files must be at the zip root (no LyrionMQTT/ folder), or LMS will not load it.
(cd LyrionMQTT && zip -qrX "../dist/$ZIP" . -x '*.DS_Store' -x '*~')

SHA=$(sha1sum "dist/$ZIP" | cut -d' ' -f1)

cat > dist/repo.xml <<EOF
<?xml version='1.0' standalone='yes'?>
<extensions>
  <plugins>
    <plugin name="LyrionMQTT" version="$VERSION" minTarget="9.0" maxTarget="*">
      <title lang="EN">Lyrion MQTT</title>
      <desc lang="EN">Publishes player state and now-playing info to MQTT, with Home Assistant discovery.</desc>
      <url>https://github.com/$REPO/releases/download/v$VERSION/$ZIP</url>
      <sha>$SHA</sha>
      <creator>macsatcom</creator>
      <category>tools</category>
      <link>https://github.com/$REPO</link>
    </plugin>
  </plugins>
</extensions>
EOF

echo "Built dist/$ZIP (sha1 $SHA) and dist/repo.xml for v$VERSION"
