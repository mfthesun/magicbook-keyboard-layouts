#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

export HOME="$TMP/home"
export XDG_CONFIG_HOME="$HOME/.config"
export XDG_CACHE_HOME="$HOME/.cache"
export XDG_CURRENT_DESKTOP="ubuntu:GNOME"
mkdir -p "$HOME" "$XDG_CONFIG_HOME/xkb/rules" "$TMP/bin"

GS_FILE="$TMP/gsettings-sources"
echo "[('xkb', 'us'), ('xkb', 'ru+mac')]" > "$GS_FILE"

cat > "$TMP/bin/gsettings" <<EOF
#!/usr/bin/env bash
case "\$1 \$2 \$3" in
  "list-keys org.gnome.desktop.input-sources ") echo "sources" ;;
  "get org.gnome.desktop.input-sources sources") cat "$GS_FILE" ;;
  "set org.gnome.desktop.input-sources sources") echo "\$4" > "$GS_FILE" ;;
  *) exit 1 ;;
esac
EOF
chmod +x "$TMP/bin/gsettings"
export PATH="$TMP/bin:$PATH"

# Pre-populate custom evdev.xml and ~/.XCompose
cat > "$XDG_CONFIG_HOME/xkb/rules/evdev.xml" <<'XML'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE xkbConfigRegistry SYSTEM "xkb.dtd">
<xkbConfigRegistry version="1.1">
  <layoutList>
    <layout><configItem><name>custom_before</name></configItem></layout>
  </layoutList>
</xkbConfigRegistry>
XML
echo '# existing user rule' > "$HOME/.XCompose"

echo "== Test 1: install --xcompose -> user edits -> uninstall preserves all user changes =="
(cd "$SCRIPT_DIR" && bash ./install.sh --xcompose)

# Simulate user edits made AFTER installation
python3 - "$XDG_CONFIG_HOME/xkb/rules/evdev.xml" <<'PY'
import sys, xml.etree.ElementTree as ET
p = sys.argv[1]
t = ET.parse(p); root = t.getroot(); ll = root.find("layoutList")
lay = ET.SubElement(ll, "layout"); ci = ET.SubElement(lay, "configItem"); nm = ET.SubElement(ci, "name")
nm.text = "custom_after"
ET.indent(t)
open(p, "w").write('<?xml version="1.0" encoding="UTF-8"?>\n<!DOCTYPE xkbConfigRegistry SYSTEM "xkb.dtd">\n' + ET.tostring(root, encoding="unicode") + "\n")
PY
echo '# later user rule' >> "$HOME/.XCompose"
echo "[('xkb', 'us_magicbook'), ('xkb', 'ru_magicbook'), ('xkb', 'de')]" > "$GS_FILE"

(cd "$SCRIPT_DIR" && bash ./uninstall.sh)

# Assertions for Test 1
test ! -e "$XDG_CONFIG_HOME/xkb/symbols/ru_magicbook"
test ! -e "$XDG_CONFIG_HOME/xkb/symbols/us_magicbook"
grep -q "custom_before" "$XDG_CONFIG_HOME/xkb/rules/evdev.xml"
grep -q "custom_after" "$XDG_CONFIG_HOME/xkb/rules/evdev.xml"
! grep -q "ru_magicbook" "$XDG_CONFIG_HOME/xkb/rules/evdev.xml"
grep -q "# existing user rule" "$HOME/.XCompose"
grep -q "# later user rule" "$HOME/.XCompose"
! grep -q "magicbook-layouts" "$HOME/.XCompose"
GS_AFTER="$(cat "$GS_FILE")"
echo "gsettings after uninstall: $GS_AFTER"
echo "$GS_AFTER" | grep -q "'us'"
echo "$GS_AFTER" | grep -q "'ru+mac'"
echo "$GS_AFTER" | grep -q "'de'"
! echo "$GS_AFTER" | grep -q "magicbook"
echo "Test 1 PASSED"

echo "== Test 2: negative test — verify_xkb failure must fail install.sh =="
BAD_COPY="$TMP/linux-bad"
cp -a "$SCRIPT_DIR" "$BAD_COPY"
sed -i '0,/Cyrillic_io/{s/Cyrillic_io/Cyrillic_ya/}' "$BAD_COPY/xkb/symbols/ru_magicbook"
if (cd "$BAD_COPY" && bash ./install.sh --no-desktop >/dev/null 2>&1); then
  echo "ERROR: install.sh succeeded despite broken ru_magicbook!"
  exit 1
fi
echo "Test 2 PASSED"
